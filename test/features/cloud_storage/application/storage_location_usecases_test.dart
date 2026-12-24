import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/public_storage/filesystem_public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/features/cloud_storage/application/usecases/adopt_device_library.dart';
import 'package:doc_scanly/features/cloud_storage/application/usecases/ensure_document_downloaded.dart';
import 'package:doc_scanly/features/cloud_storage/application/usecases/import_existing_cloud_folder.dart';
import 'package:doc_scanly/features/cloud_storage/application/usecases/load_storage_location.dart';
import 'package:doc_scanly/features/cloud_storage/application/usecases/migrate_library_location.dart';
import 'package:doc_scanly/features/cloud_storage/domain/entities/cloud_availability.dart';
import 'package:doc_scanly/features/cloud_storage/domain/entities/storage_decision.dart';
import 'package:doc_scanly/features/cloud_storage/domain/entities/storage_location.dart';
import 'package:doc_scanly/features/cloud_storage/infrastructure/datasource/ios_icloud_channel.dart';
import 'package:doc_scanly/features/cloud_storage/infrastructure/datasource/scripted_icloud_platform.dart';
import 'package:doc_scanly/features/cloud_storage/infrastructure/datasource/storage_location_preferences.dart';
import 'package:doc_scanly/features/cloud_storage/infrastructure/repositories/platform_cloud_container_repository.dart';
import 'package:doc_scanly/features/cloud_storage/presentation/cubit/cloud_migration_gate_cubit.dart';
import 'package:doc_scanly/features/cloud_storage/presentation/cubit/cloud_migration_gate_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LoadStorageLocation', () {
    late Directory scratch;
    late FilesystemPublicFileStore localStore;

    setUp(() async {
      scratch = await Directory.systemTemp.createTemp('load_location');
      localStore = FilesystemPublicFileStore.atRoot(
        Directory('${scratch.path}/local'),
      );
    });

    tearDown(() => scratch.delete(recursive: true));

    LoadStorageLocation load(
      PreferenceStore store,
      ScriptedICloudPlatform platform,
    ) => LoadStorageLocation(
      locations: StorageLocationPreferences(store),
      cloud: PlatformCloudContainerRepository(platform),
      localStore: localStore,
    );

    test('fresh install with iCloud adopts it and writes the marker', () async {
      final store = InMemoryPreferenceStore();
      final platform = ScriptedICloudPlatform();

      final loaded = (await load(store, platform)()).valueOrNull!;

      expect(
        loaded.decision,
        const StorageDecision.useICloud(writeMarker: true),
      );
      expect(loaded.location, StorageLocation.iCloud);
      expect(store.values['settings.storage.location.v1'], 'icloud');
      expect(platform.marker, isNotNull);
      await platform.dispose();
    });

    test(
      'stored local with an empty device switches straight to iCloud',
      () async {
        final store = InMemoryPreferenceStore({
          'settings.storage.location.v1': 'local',
        });
        final platform = _establishedPlatform();

        final loaded = (await load(store, platform)()).valueOrNull!;

        expect(loaded.decision, const StorageDecision.useICloud());
        expect(store.values['settings.storage.location.v1'], 'icloud');
        await platform.dispose();
      },
    );

    test('stored local with documents needs the migration gate', () async {
      await localStore.initialise();
      await _write(localStore, scratch, 'Tax.pdf', 'tax');
      final store = InMemoryPreferenceStore({
        'settings.storage.location.v1': 'local',
      });
      final platform = _establishedPlatform();

      final loaded = (await load(store, platform)()).valueOrNull!;

      expect(loaded.decision, const StorageDecision.migrateToICloud());
      expect(loaded.location, StorageLocation.local);
      // Authority only moves at the migration's verified switch.
      expect(store.values['settings.storage.location.v1'], 'local');
      await platform.dispose();
    });

    test('an empty folder counts as device content', () async {
      await localStore.initialise();
      await localStore.createFolder(const ['Receipts']);
      final platform = ScriptedICloudPlatform();

      final loaded = (await load(
        InMemoryPreferenceStore(),
        platform,
      )()).valueOrNull!;

      expect(loaded.decision, const StorageDecision.migrateToICloud());
      await platform.dispose();
    });

    test('continuing locally keeps the device for the session only', () async {
      await localStore.initialise();
      await _write(localStore, scratch, 'Tax.pdf', 'tax');
      final store = InMemoryPreferenceStore({
        'settings.storage.location.v1': 'local',
      });
      final platform = ScriptedICloudPlatform();

      final loaded = (await load(store, platform)(
        continueLocalThisSession: true,
      )).valueOrNull!;

      expect(
        loaded.decision,
        const StorageDecision.useLocal(
          reason: CloudAvailabilityStatus.available,
        ),
      );
      expect(store.values['settings.storage.location.v1'], 'local');
      await platform.dispose();
    });

    test('a fresh install is not moved to iCloud while documents wait in '
        'the retired folder', () async {
      final store = InMemoryPreferenceStore();
      final platform = ScriptedICloudPlatform();

      final loaded = (await load(store, platform)(
        legacyPayloadsPending: true,
      )).valueOrNull!;

      expect(loaded.location, StorageLocation.local);
      // The device is recorded, so the start that finally moves them in
      // finds a device library and sends it through the migration gate.
      expect(store.values['settings.storage.location.v1'], 'local');
      expect(platform.marker, isNull);
      await platform.dispose();
    });

    test('signed-out fresh install falls back to the device', () async {
      final store = InMemoryPreferenceStore();
      final platform = ScriptedICloudPlatform(availabilityValue: 'signedOut');

      final loaded = (await load(store, platform)()).valueOrNull!;

      expect(
        loaded.decision,
        const StorageDecision.useLocal(
          reason: CloudAvailabilityStatus.signedOut,
        ),
      );
      expect(store.values['settings.storage.location.v1'], 'local');
      expect(platform.marker, isNull);
      await platform.dispose();
    });

    test('selected iCloud remains authoritative while signed out', () async {
      final platform = ScriptedICloudPlatform(availabilityValue: 'signedOut');

      final loaded = (await load(
        InMemoryPreferenceStore({'settings.storage.location.v1': 'icloud'}),
        platform,
      )()).valueOrNull!;

      expect(loaded.location, StorageLocation.iCloud);
      expect(
        loaded.decision,
        const StorageDecision.iCloudUnavailable(
          reason: CloudAvailabilityStatus.signedOut,
        ),
      );
      await platform.dispose();
    });

    test(
      'an unreadable newer marker is neither adopted nor overwritten',
      () async {
        final platform = ScriptedICloudPlatform(
          marker: const {
            'schemaVersion': 99,
            'libraryIdentifier': 'docscanly-library',
          },
        );
        final loaded = (await load(
          InMemoryPreferenceStore(),
          platform,
        )()).valueOrNull!;

        expect(
          loaded.decision,
          const StorageDecision.useLocal(
            reason: CloudAvailabilityStatus.unavailable,
          ),
        );
        expect(platform.marker!['schemaVersion'], 99);
        await platform.dispose();
      },
    );

    test('an interrupted move to iCloud is resumed', () async {
      await localStore.initialise();
      await _write(localStore, scratch, 'Tax.pdf', 'tax');
      final store = InMemoryPreferenceStore({
        'settings.storage.location.v1': 'local',
      });
      const checkpoint = StorageMigrationCheckpoint(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
        phase: StorageMigrationPhase.verifying,
        verifiedRelativePaths: ['Tax.pdf'],
      );
      await StorageLocationPreferences(store).writeCheckpoint(checkpoint);
      final platform = ScriptedICloudPlatform();

      final loaded = (await load(store, platform)()).valueOrNull!;

      expect(
        loaded.decision,
        const StorageDecision.migrateToICloud(resume: checkpoint),
      );
      await platform.dispose();
    });

    test('a legacy move to the device is discarded', () async {
      final store = InMemoryPreferenceStore({
        'settings.storage.location.v1': 'icloud',
      });
      final locations = StorageLocationPreferences(store);
      await locations.writeCheckpoint(
        const StorageMigrationCheckpoint(
          source: StorageLocation.iCloud,
          destination: StorageLocation.local,
          phase: StorageMigrationPhase.copying,
        ),
      );
      final platform = _establishedPlatform();

      final loaded = (await load(store, platform)()).valueOrNull!;

      expect(loaded.decision, const StorageDecision.useICloud());
      expect((await locations.readCheckpoint()).valueOrNull, isNull);
      await platform.dispose();
    });

    test('propagates a persisted-authority read failure', () async {
      final platform = ScriptedICloudPlatform();
      final result = await load(_FailingPreferenceStore(), platform)();

      expect(result.failureOrNull, isA<StorageFailure>());
      await platform.dispose();
    });

    test('propagates an availability failure', () async {
      final platform = _FailingICloudPlatform(failAvailability: true);
      final result = await load(InMemoryPreferenceStore(), platform)();

      expect(result.failureOrNull, isA<StorageFailure>());
      await platform.dispose();
    });

    test('an unanswerable check composes on a stored device library', () async {
      final platform = _FailingICloudPlatform(failAvailability: true);
      final result = await load(
        InMemoryPreferenceStore({'settings.storage.location.v1': 'local'}),
        platform,
      )();

      expect(result.valueOrNull?.location, StorageLocation.local);
      expect(
        result.valueOrNull?.cloudAvailability.status,
        CloudAvailabilityStatus.unavailable,
      );
      await platform.dispose();
    });

    test('an unanswerable check still fails a stored iCloud library', () async {
      final platform = _FailingICloudPlatform(failAvailability: true);
      final result = await load(
        InMemoryPreferenceStore({'settings.storage.location.v1': 'icloud'}),
        platform,
      )();

      expect(result.failureOrNull, isA<StorageFailure>());
      await platform.dispose();
    });

    test('propagates a device listing failure', () async {
      final platform = ScriptedICloudPlatform();
      final result = await LoadStorageLocation(
        locations: StorageLocationPreferences(InMemoryPreferenceStore()),
        cloud: PlatformCloudContainerRepository(platform),
        localStore: _FailingListStore(),
      )();

      expect(result.failureOrNull, isA<StorageFailure>());
      await platform.dispose();
    });

    test('propagates writes for adopted and local authority', () async {
      final localPrefs = InMemoryPreferenceStore()..failNextWrite = true;
      final localPlatform = ScriptedICloudPlatform(
        availabilityValue: 'disabled',
      );
      final local = await load(localPrefs, localPlatform)();
      expect(local.failureOrNull, isA<StorageFailure>());

      final cloudPrefs = InMemoryPreferenceStore()..failNextWrite = true;
      final cloudPlatform = _establishedPlatform();
      final adopted = await load(cloudPrefs, cloudPlatform)();
      expect(adopted.failureOrNull, isA<StorageFailure>());
      await localPlatform.dispose();
      await cloudPlatform.dispose();
    });
  });

  group('AdoptDeviceLibrary', () {
    test('selects the device and leaves iCloud untouched', () async {
      final scratch = await Directory.systemTemp.createTemp('adopt_device');
      addTearDown(() => scratch.delete(recursive: true));
      final cloudRoot = Directory('${scratch.path}/cloud')..createSync();
      File('${cloudRoot.path}/Kept.pdf').writeAsStringSync('cloud');
      final store = InMemoryPreferenceStore({
        'settings.storage.location.v1': 'icloud',
      });
      final locations = StorageLocationPreferences(store);
      await locations.writeCheckpoint(
        const StorageMigrationCheckpoint(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          phase: StorageMigrationPhase.cleaning,
        ),
      );
      final platform = ScriptedICloudPlatform(
        availabilityValue: 'signedOut',
        rootPath: cloudRoot.path,
        marker: const {
          'schemaVersion': 1,
          'libraryIdentifier': 'docscanly-library',
        },
      );

      final result = await AdoptDeviceLibrary(locations)();

      expect(result.isSuccess, isTrue);
      expect(store.values['settings.storage.location.v1'], 'local');
      expect(platform.marker, isNotNull);
      expect(File('${cloudRoot.path}/Kept.pdf').readAsStringSync(), 'cloud');
      final loaded = await LoadStorageLocation(
        locations: locations,
        cloud: PlatformCloudContainerRepository(platform),
        localStore: FilesystemPublicFileStore.atRoot(
          Directory('${scratch.path}/local'),
        ),
      )();
      expect(
        loaded.valueOrNull!.decision,
        const StorageDecision.useLocal(
          reason: CloudAvailabilityStatus.signedOut,
        ),
      );
      await platform.dispose();
    });

    test('propagates a failed authority write', () async {
      final store = InMemoryPreferenceStore({
        'settings.storage.location.v1': 'icloud',
      });
      final locations = StorageLocationPreferences(store);
      await locations.clearCheckpoint();
      store.failNextWrite = true;

      final result = await AdoptDeviceLibrary(locations)();

      expect(result.failureOrNull, isA<StorageFailure>());
      expect(store.values['settings.storage.location.v1'], 'icloud');
    });
  });

  group('EnsureDocumentDownloaded', () {
    test('already available content does not request a download', () async {
      final platform = ScriptedICloudPlatform(
        items: const [ScriptedICloudItem(relativePath: 'a.pdf')],
      );
      final progress = <double>[];

      final result = await EnsureDocumentDownloaded(
        PlatformCloudContainerRepository(platform),
      )('a.pdf', onProgress: progress.add);

      expect(result.isSuccess, isTrue);
      expect(progress, [1]);
      expect(platform.downloadRequests, isEmpty);
      await platform.dispose();
    });

    test('remote content requests download and reports progress', () async {
      final platform = ScriptedICloudPlatform(
        items: const [
          ScriptedICloudItem(relativePath: 'a.pdf', availability: 'remote'),
        ],
      );
      final progress = <double>[];

      final result = await EnsureDocumentDownloaded(
        PlatformCloudContainerRepository(platform),
      )('a.pdf', onProgress: progress.add);

      expect(result.isSuccess, isTrue);
      expect(platform.downloadRequests, ['a.pdf']);
      expect(progress, [0, 1]);
      await platform.dispose();
    });

    test('offline remote content remains indexed and is retryable', () async {
      final platform = ScriptedICloudPlatform(
        items: const [
          ScriptedICloudItem(relativePath: 'a.pdf', availability: 'remote'),
        ],
      )..nextDownloadFailure = PlatformException(code: 'offline');

      final result = await EnsureDocumentDownloaded(
        PlatformCloudContainerRepository(platform),
      )('a.pdf');

      expect(result.failureOrNull, isA<StorageFailure>());
      expect(
        (await platform.listItems()).single.values['relativePath'],
        'a.pdf',
      );
      await platform.dispose();
    });

    test('cancellation prevents a remote download', () async {
      final platform = ScriptedICloudPlatform(
        items: const [
          ScriptedICloudItem(relativePath: 'a.pdf', availability: 'remote'),
        ],
      );

      final result = await EnsureDocumentDownloaded(
        PlatformCloudContainerRepository(platform),
      )('a.pdf', shouldCancel: () => true);

      expect(result.failureOrNull?.isCancellation, isTrue);
      expect(platform.downloadRequests, isEmpty);
      await platform.dispose();
    });

    test('missing metadata fails before requesting bytes', () async {
      final platform = ScriptedICloudPlatform();

      final result = await EnsureDocumentDownloaded(
        PlatformCloudContainerRepository(platform),
      )('missing.pdf');

      expect(result.failureOrNull, isA<NotFoundFailure>());
      expect(platform.downloadRequests, isEmpty);
      await platform.dispose();
    });

    test('list failure and post-download cancellation remain typed', () async {
      final listing = _FailingICloudPlatform(failList: true);
      final failed = await EnsureDocumentDownloaded(
        PlatformCloudContainerRepository(listing),
      )('a.pdf');
      expect(failed.failureOrNull, isA<StorageFailure>());
      await listing.dispose();

      final downloading = ScriptedICloudPlatform(
        items: const [
          ScriptedICloudItem(relativePath: 'a.pdf', availability: 'remote'),
        ],
      );
      var checks = 0;
      final cancelled = await EnsureDocumentDownloaded(
        PlatformCloudContainerRepository(downloading),
      )('a.pdf', shouldCancel: () => checks++ > 0);
      expect(cancelled.failureOrNull?.isCancellation, isTrue);
      expect(downloading.downloadRequests, ['a.pdf']);
      await downloading.dispose();
    });

    test('remote validation runs after a successful download', () async {
      final platform = ScriptedICloudPlatform(
        items: const [
          ScriptedICloudItem(relativePath: 'a.pdf', availability: 'remote'),
        ],
      );
      final validated = <String>[];

      final result =
          await EnsureDocumentDownloaded(
            PlatformCloudContainerRepository(platform),
          )(
            'a.pdf',
            validateReadable: (path) async {
              validated.add(path);
              return const Result<void>.success(null);
            },
          );

      expect(result.isSuccess, isTrue);
      expect(validated, ['a.pdf']);
      await platform.dispose();
    });

    test(
      'corrupt downloaded payload is reported by the injected validator',
      () async {
        final platform = ScriptedICloudPlatform(
          items: const [ScriptedICloudItem(relativePath: 'a.pdf')],
        );

        final result =
            await EnsureDocumentDownloaded(
              PlatformCloudContainerRepository(platform),
            )(
              'a.pdf',
              validateReadable: (_) async => const Result<void>.failure(
                Failure.corruptFile(debugDetail: 'invalid pdf'),
              ),
            );

        expect(result.failureOrNull, isA<CorruptFileFailure>());
        await platform.dispose();
      },
    );

    test(
      'protected PDF without a device password remains an auth failure',
      () async {
        final platform = ScriptedICloudPlatform(
          items: const [ScriptedICloudItem(relativePath: 'protected.pdf')],
        );

        final result =
            await EnsureDocumentDownloaded(
              PlatformCloudContainerRepository(platform),
            )(
              'protected.pdf',
              validateReadable: (_) async => const Result<void>.failure(
                Failure.auth(debugDetail: 'password_required'),
              ),
            );

        expect(result.failureOrNull, isA<AuthFailure>());
        await platform.dispose();
      },
    );
  });

  test('explicit folder import always releases scoped access', () async {
    final platform = ScriptedICloudPlatform(
      pickedPaths: const ['/fixture/good', '/fixture/bad'],
    );
    final imported = <String>[];
    final result = await ImportExistingCloudFolder(
      cloud: PlatformCloudContainerRepository(platform),
      importPath: (path) async {
        imported.add(path);
        return path.endsWith('bad')
            ? const Result<void>.failure(Failure.import(unsupportedType: true))
            : const Result<void>.success(null);
      },
    )();

    expect(result.isFailure, isTrue);
    expect(imported, ['/fixture/good', '/fixture/bad']);
    expect(platform.releasedPaths, ['/fixture/good', '/fixture/bad']);
    await platform.dispose();
  });

  test('folder picker and scoped-release failures are propagated', () async {
    final picker = _FailingICloudPlatform(failPick: true);
    final pickResult = await ImportExistingCloudFolder(
      cloud: PlatformCloudContainerRepository(picker),
      importPath: (_) async => const Result<void>.success(null),
    )();
    expect(pickResult.failureOrNull, isA<StorageFailure>());
    await picker.dispose();

    final release = _FailingICloudPlatform(
      failRelease: true,
      pickedPaths: const ['/fixture/a.pdf'],
    );
    final releaseResult = await ImportExistingCloudFolder(
      cloud: PlatformCloudContainerRepository(release),
      importPath: (_) async => const Result<void>.success(null),
    )();
    expect(releaseResult.failureOrNull, isA<StorageFailure>());
    await release.dispose();
  });

  test(
    'same-named external folder is enumerated, never adopted as authority',
    () async {
      final parent = await Directory.systemTemp.createTemp(
        'docscanly_external_',
      );
      addTearDown(() => parent.delete(recursive: true));
      final external = Directory('${parent.path}/DocScanly')..createSync();
      File('${external.path}/A.pdf').writeAsStringSync('pdf');
      File('${external.path}/ignore.txt').writeAsStringSync('unsupported');
      final platform = ScriptedICloudPlatform(pickedPaths: [external.path]);
      final imported = <String>[];

      final result = await ImportExistingCloudFolder(
        cloud: PlatformCloudContainerRepository(platform),
        importPath: (path) async {
          imported.add(path);
          return const Result<void>.success(null);
        },
      )();

      expect(result.valueOrNull, 1);
      expect(imported, ['${external.path}/A.pdf']);
      expect(platform.releasedPaths, [external.path]);
      expect(platform.marker, isNull);
      await platform.dispose();
    },
  );

  group('MigrateLibraryLocation', () {
    late Directory localContainer;
    late Directory cloudRoot;
    late FilesystemPublicFileStore local;
    late FilesystemPublicFileStore cloudStore;
    late InMemoryPreferenceStore preferenceStore;
    late StorageLocationPreferences locations;
    late ScriptedICloudPlatform platform;
    late MigrateLibraryLocation migrate;

    setUp(() async {
      localContainer = await Directory.systemTemp.createTemp(
        'docscanly_local_',
      );
      cloudRoot = await Directory.systemTemp.createTemp('docscanly_cloud_');
      local = FilesystemPublicFileStore(localContainer);
      cloudStore = FilesystemPublicFileStore.atRoot(cloudRoot);
      await local.initialise();
      await cloudStore.initialise();
      preferenceStore = InMemoryPreferenceStore({
        'settings.storage.location.v1': 'local',
      });
      locations = StorageLocationPreferences(preferenceStore);
      platform = ScriptedICloudPlatform();
      migrate = MigrateLibraryLocation(
        locations: locations,
        stores: FixedLibraryStoreResolver(local: local, iCloud: cloudStore),
        cloud: PlatformCloudContainerRepository(platform),
      );
    });

    tearDown(() async {
      await platform.dispose();
      if (localContainer.existsSync()) {
        await localContainer.delete(recursive: true);
      }
      if (cloudRoot.existsSync()) await cloudRoot.delete(recursive: true);
    });

    test('copy-verifies active and Trash payloads before switching', () async {
      await _write(local, localContainer, 'Folder/a.pdf', 'active');
      await _write(
        local,
        localContainer,
        '$publicTrashFolderName/trash-1/a.pdf',
        'trash',
      );
      final progress = <StorageMigrationProgress>[];

      final result = await migrate(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
        onProgress: progress.add,
      );

      expect(result.isSuccess, isTrue);
      expect(
        (await locations.readLocation()).valueOrNull,
        StorageLocation.iCloud,
      );
      expect(
        File('${cloudRoot.path}/Folder/a.pdf').readAsStringSync(),
        'active',
      );
      expect(
        File(
          '${cloudRoot.path}/$publicTrashFolderName/trash-1/a.pdf',
        ).readAsStringSync(),
        'trash',
      );
      expect(
        File('${local.rootDirectory.path}/Folder/a.pdf').existsSync(),
        isFalse,
      );
      expect(platform.marker, isNotNull);
      expect(progress.last.phase, StorageMigrationPhase.completed);
      expect((await locations.readCheckpoint()).valueOrNull, isNull);
    });

    test(
      'same authority is a no-op and progress values compare by value',
      () async {
        final phase = StorageMigrationPhase.values.first;
        final progress = StorageMigrationProgress(
          phase: phase,
          completedFiles: int.parse('1'),
          totalFiles: int.parse('2'),
        );
        expect(
          progress,
          StorageMigrationProgress(
            phase: phase,
            completedFiles: int.parse('1'),
            totalFiles: int.parse('2'),
          ),
        );
        expect(progress.fraction, .5);

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.local,
        );
        expect(result.isSuccess, isTrue);
      },
    );

    test('availability transport failure stops before inventory', () async {
      final failing = _FailingICloudPlatform(failAvailability: true);
      final result = await MigrateLibraryLocation(
        locations: locations,
        stores: FixedLibraryStoreResolver(local: local, iCloud: cloudStore),
        cloud: PlatformCloudContainerRepository(failing),
      )(source: StorageLocation.local, destination: StorageLocation.iCloud);

      expect(result.failureOrNull, isA<StorageFailure>());
      await failing.dispose();
    });

    test(
      'empty library still writes marker and becomes discoverable',
      () async {
        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.isSuccess, isTrue);
        expect(platform.marker, isNotNull);
        expect(
          (await locations.readLocation()).valueOrNull,
          StorageLocation.iCloud,
        );
      },
    );

    test(
      'moves an iCloud library back to local and removes its marker',
      () async {
        await locations.writeLocation(StorageLocation.iCloud);
        await platform.writeMarker(const {
          'schemaVersion': 1,
          'libraryIdentifier': 'docscanly-library',
        });
        await _write(cloudStore, cloudRoot, 'Archive/a.pdf', 'cloud-bytes');

        final result = await migrate(
          source: StorageLocation.iCloud,
          destination: StorageLocation.local,
        );

        expect(result.isSuccess, isTrue);
        expect(
          File('${local.rootDirectory.path}/Archive/a.pdf').readAsStringSync(),
          'cloud-bytes',
        );
        expect(File('${cloudRoot.path}/Archive/a.pdf').existsSync(), isFalse);
        expect(platform.marker, isNull);
        expect(
          (await locations.readLocation()).valueOrNull,
          StorageLocation.local,
        );
      },
    );

    test(
      'insufficient destination space keeps the source authoritative',
      () async {
        await _write(local, localContainer, 'a.pdf', 'source');
        final destination = _FaultInjectingStore(cloudStore)
          ..nextWriteFailure = const Failure.storageFull();
        final useCase = MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: local, iCloud: destination),
          cloud: PlatformCloudContainerRepository(platform),
        );

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.failureOrNull, isA<StorageFullFailure>());
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isTrue);
        expect(File('${cloudRoot.path}/a.pdf').existsSync(), isFalse);
        expect(
          (await locations.readLocation()).valueOrNull,
          StorageLocation.local,
        );
      },
    );

    test(
      'identity loss before authority switch retains local authority',
      () async {
        await _write(local, localContainer, 'a.pdf', 'source');
        final destination = _FaultInjectingStore(cloudStore)
          ..afterSuccessfulWrite = () {
            platform.availabilityValue = 'signedOut';
          };
        final useCase = MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: local, iCloud: destination),
          cloud: PlatformCloudContainerRepository(platform),
        );

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.failureOrNull, isA<StorageFailure>());
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isTrue);
        expect(
          (await locations.readLocation()).valueOrNull,
          StorageLocation.local,
        );
        expect((await locations.readCheckpoint()).valueOrNull, isNotNull);
      },
    );

    test(
      'digest mismatch removes only the partial copy and retry succeeds',
      () async {
        await _write(local, localContainer, 'a.pdf', 'source');
        final destination = _FaultInjectingStore(cloudStore)
          ..corruptNextWrite = true;
        final useCase = MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: local, iCloud: destination),
          cloud: PlatformCloudContainerRepository(platform),
        );

        final first = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(first.failureOrNull, isA<CorruptFileFailure>());
        expect(File('${cloudRoot.path}/a.pdf').existsSync(), isFalse);
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isTrue);

        final retry = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(retry.isSuccess, isTrue);
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'source');
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isFalse);
      },
    );

    test(
      'post-switch cleanup failure resumes forward without rollback',
      () async {
        await _write(local, localContainer, 'a.pdf', 'source');
        final source = _FaultInjectingStore(local)
          ..nextDeleteFailure = const Failure.storage(
            debugDetail: 'interrupted cleanup',
          );
        final useCase = MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: source, iCloud: cloudStore),
          cloud: PlatformCloudContainerRepository(platform),
        );

        final first = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(first.isFailure, isTrue);
        expect(
          (await locations.readLocation()).valueOrNull,
          StorageLocation.iCloud,
        );
        expect(
          (await locations.readCheckpoint()).valueOrNull?.phase,
          StorageMigrationPhase.cleaning,
        );
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isTrue);

        final retry = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(retry.isSuccess, isTrue);
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isFalse);
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'source');
        expect((await locations.readCheckpoint()).valueOrNull, isNull);
      },
    );

    test('collision moving to the device still refuses to overwrite', () async {
      await locations.writeLocation(StorageLocation.iCloud);
      await _write(cloudStore, cloudRoot, 'a.pdf', 'cloud');
      await _write(local, localContainer, 'a.pdf', 'device');

      final result = await migrate(
        source: StorageLocation.iCloud,
        destination: StorageLocation.local,
      );

      expect(result.failureOrNull, isA<StorageFailure>());
      expect(
        File('${local.rootDirectory.path}/a.pdf').readAsStringSync(),
        'device',
      );
      expect(
        (await locations.readLocation()).valueOrNull,
        StorageLocation.iCloud,
      );
    });

    group('merging into an established iCloud library', () {
      setUp(() {
        platform.marker = const {
          'schemaVersion': 1,
          'libraryIdentifier': 'docscanly-library',
        };
      });

      test('identical payloads are verified without a copy', () async {
        await _write(local, localContainer, 'a.pdf', 'same');
        await _write(cloudStore, cloudRoot, 'a.pdf', 'same');

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.isSuccess, isTrue);
        expect(
          cloudRoot.listSync().whereType<File>().map(
            (f) => f.uri.pathSegments.last,
          ),
          isNot(contains('a (Conflict device).pdf')),
        );
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isFalse);
      });

      test('a differing payload is kept beside the original', () async {
        await _write(local, localContainer, 'Tax/a.pdf', 'device');
        await _write(cloudStore, cloudRoot, 'Tax/a.pdf', 'cloud');
        await _write(cloudStore, cloudRoot, 'Tax/a (Conflict device).pdf', 'x');

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.isSuccess, isTrue);
        expect(File('${cloudRoot.path}/Tax/a.pdf').readAsStringSync(), 'cloud');
        expect(
          File(
            '${cloudRoot.path}/Tax/a (Conflict device).pdf',
          ).readAsStringSync(),
          'x',
        );
        expect(
          File(
            '${cloudRoot.path}/Tax/a (Conflict device 2).pdf',
          ).readAsStringSync(),
          'device',
        );
        expect(
          (await locations.readLocation()).valueOrNull,
          StorageLocation.iCloud,
        );
      });

      test('a resumed merge accepts its earlier conflict copy', () async {
        await _write(local, localContainer, 'a.pdf', 'device');
        await _write(cloudStore, cloudRoot, 'a.pdf', 'cloud');
        // What an interrupted earlier run left behind before its checkpoint.
        await _write(
          cloudStore,
          cloudRoot,
          'a (Conflict device).pdf',
          'device',
        );

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.isSuccess, isTrue);
        expect(
          File('${cloudRoot.path}/a (Conflict device 2).pdf').existsSync(),
          isFalse,
        );
      });

      test('a reserved Trash collision is never renamed', () async {
        const trashPath = '$publicTrashFolderName/t-1/payload/a.pdf';
        await _write(local, localContainer, trashPath, 'device');
        await _write(cloudStore, cloudRoot, trashPath, 'cloud');

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.failureOrNull, isA<StorageFailure>());
        expect(
          File('${cloudRoot.path}/$trashPath').readAsStringSync(),
          'cloud',
        );
        expect(
          (await locations.readLocation()).valueOrNull,
          StorageLocation.local,
        );
      });

      test('the established marker is not rewritten', () async {
        final counting = _MarkerCountingPlatform();
        await _write(local, localContainer, 'a.pdf', 'a');

        final result = await MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: local, iCloud: cloudStore),
          cloud: PlatformCloudContainerRepository(counting),
        )(source: StorageLocation.local, destination: StorageLocation.iCloud);

        expect(result.isSuccess, isTrue);
        expect(counting.markerWrites, 0);
        await counting.dispose();
      });

      test('cancellation removes only what this run wrote', () async {
        await _write(cloudStore, cloudRoot, 'Shared/kept.pdf', 'other device');
        await _write(cloudStore, cloudRoot, 'same.pdf', 'same');
        await _write(local, localContainer, 'same.pdf', 'same');
        await _write(local, localContainer, 'Shared/new.pdf', 'new');
        await _write(local, localContainer, 'z.pdf', 'z');
        var checks = 0;

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          shouldCancel: () => checks++ > 1,
        );

        expect(result.failureOrNull, isA<CancelledFailure>());
        expect(File('${cloudRoot.path}/Shared/new.pdf').existsSync(), isFalse);
        expect(
          File('${cloudRoot.path}/Shared/kept.pdf').readAsStringSync(),
          'other device',
        );
        expect(File('${cloudRoot.path}/same.pdf').readAsStringSync(), 'same');
        expect(File('${local.rootDirectory.path}/z.pdf').existsSync(), isTrue);
      });
    });

    // PR #2 review: a resumed cleanup that failed before reporting progress
    // left the gate believing nothing had switched, so it offered "Continue on
    // this device" while iCloud was already the stored authority.
    test(
      'a resumed cleanup that fails still reports the switch to the gate',
      () async {
        await _write(local, localContainer, 'a.pdf', 'source');
        final source = _FaultInjectingStore(local)
          ..nextDeleteFailure = const Failure.storage(debugDetail: 'first');
        final useCase = MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: source, iCloud: cloudStore),
          cloud: PlatformCloudContainerRepository(platform),
        );
        await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );
        source.nextDeleteFailure = const Failure.storage(debugDetail: 'again');
        final phases = <StorageMigrationPhase>[];

        final cubit = CloudMigrationGateCubit(
          runMigration:
              ({
                required source,
                required destination,
                onProgress,
                shouldCancel,
              }) => useCase(
                source: source,
                destination: destination,
                shouldCancel: shouldCancel,
                onProgress: (progress) {
                  phases.add(progress.phase);
                  onProgress?.call(progress);
                },
              ),
        );
        await cubit.start();

        expect(phases.first, StorageMigrationPhase.cleaning);
        expect(cubit.state.status, CloudMigrationGateStatus.completed);
        expect(await cubit.continueOnDevice(), isFalse);
        expect(
          (await locations.readLocation()).valueOrNull,
          StorageLocation.iCloud,
        );
        await cubit.close();
      },
    );

    // PR #2 review: cancelling a move into an unmarked container used to treat
    // every verified path as its own and delete another device's original.
    test(
      'cancel into an unmarked container keeps files it did not create',
      () async {
        await _write(cloudStore, cloudRoot, 'Tax/a.pdf', 'other device');
        await _write(cloudStore, cloudRoot, 'Tax/kept.pdf', 'other device');
        await _write(cloudStore, cloudRoot, 'same.pdf', 'same');
        await _write(local, localContainer, 'Tax/a.pdf', 'device');
        await _write(local, localContainer, 'same.pdf', 'same');
        await _write(local, localContainer, 'z.pdf', 'z');
        var checks = 0;

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          // Two payloads copy (the conflict and the identical one); the third
          // is cancelled.
          shouldCancel: () => checks++ > 1,
        );

        expect(result.failureOrNull, isA<CancelledFailure>());
        expect(
          File('${cloudRoot.path}/Tax/a.pdf').readAsStringSync(),
          'other device',
        );
        expect(
          File('${cloudRoot.path}/Tax/kept.pdf').readAsStringSync(),
          'other device',
        );
        expect(File('${cloudRoot.path}/same.pdf').readAsStringSync(), 'same');
        // Only the keep-both copy this run created is removed.
        expect(
          File('${cloudRoot.path}/Tax/a (Conflict device).pdf').existsSync(),
          isFalse,
        );
        expect(
          File('${local.rootDirectory.path}/Tax/a.pdf').existsSync(),
          isTrue,
        );
        expect((await locations.readCheckpoint()).valueOrNull, isNull);
      },
    );

    test('ownership is recorded in the checkpoint with each write', () async {
      await _write(local, localContainer, 'a.pdf', 'a');
      await _write(local, localContainer, 'b.pdf', 'b');
      // Taken now: a successful migration cleans the source up afterwards.
      final aDigest = await contentDigest(
        File('${local.rootDirectory.path}/a.pdf'),
      );
      final observed = <List<MigrationWrittenFile>>[];

      final result = await migrate(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
        onProgress: (progress) async {
          if (progress.phase == StorageMigrationPhase.verifying) {
            observed.add(
              (await locations.readCheckpoint()).valueOrNull!.writtenFiles,
            );
          }
        },
      );

      expect(result.isSuccess, isTrue);
      final a = observed.first.singleWhere((f) => f.relativePath == 'a.pdf');
      // The digest of the bytes that were written, recorded with the path.
      expect(a.digest, aDigest);
    });

    // PR #13 review: the path used to be recorded before the file was
    // created. A create another device won then left the record to be
    // withdrawn, and a withdrawal that could not be saved left that device's
    // file listed as this move's own.
    test('no path is recorded before this move has created its file', () async {
      await _write(local, localContainer, 'a.pdf', 'a');
      final destination = _FaultInjectingStore(cloudStore);
      Object? recordedAtCreate = 'never asked';
      destination.beforeCreate = () {
        recordedAtCreate =
            preferenceStore.values[PreferenceKeys.migrationWrittenPaths];
      };

      final result = await MigrateLibraryLocation(
        locations: locations,
        stores: FixedLibraryStoreResolver(local: local, iCloud: destination),
        cloud: PlatformCloudContainerRepository(platform),
      )(source: StorageLocation.local, destination: StorageLocation.iCloud);

      expect(result.isSuccess, isTrue);
      expect(recordedAtCreate, anyOf(isNull, ''));
    });

    group('when the checkpoint cannot be saved', () {
      late _RefusingPreferenceStore refusing;
      late _FaultInjectingStore destination;
      late MigrateLibraryLocation useCase;

      setUp(() {
        refusing = _RefusingPreferenceStore({
          'settings.storage.location.v1': 'local',
        });
        destination = _FaultInjectingStore(cloudStore);
        useCase = MigrateLibraryLocation(
          locations: StorageLocationPreferences(refusing),
          stores: FixedLibraryStoreResolver(local: local, iCloud: destination),
          cloud: PlatformCloudContainerRepository(platform),
        );
      });

      // PR #13 review, step by step: another device creates the path first,
      // the checkpoint write that follows fails, and a cancelled retry must
      // not take that device's file for one this move wrote.
      test('a file another device created first is not deleted by a later '
          'cancel', () async {
        await _write(local, localContainer, 'a.pdf', 'same');
        destination.beforeCreate = () {
          File('${cloudRoot.path}/a.pdf').writeAsStringSync('same');
          refusing.refuse = true;
        };

        final first = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );
        expect(first.isFailure, isTrue);

        refusing.refuse = false;
        final cancelled = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          shouldCancel: () => true,
        );

        expect(cancelled.failureOrNull, isA<CancelledFailure>());
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'same');
      });

      test('a file whose ownership could not be recorded is taken back '
          'at once', () async {
        await _write(local, localContainer, 'a.pdf', 'mine');
        destination.afterSuccessfulWrite = () => refusing.refuse = true;

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.failureOrNull, isA<StorageFailure>());
        expect(
          File('${cloudRoot.path}/a.pdf').existsSync(),
          isFalse,
          reason: 'nothing lists it, so no cancel could remove it later',
        );
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isTrue);
        expect(refusing.values[PreferenceKeys.migrationWrittenPaths], '');
      });
    });

    // PR #2 review: a retry that recognised its earlier conflict copy did not
    // record it, so cancelling the retry left that copy in iCloud.
    test(
      'cancelling a resumed merge removes the earlier attempt\'s conflict copy',
      () async {
        platform.marker = const {
          'schemaVersion': 1,
          'libraryIdentifier': 'docscanly-library',
        };
        await _write(cloudStore, cloudRoot, 'a.pdf', 'cloud');
        await _write(local, localContainer, 'a.pdf', 'device');
        await _write(local, localContainer, 'b.pdf', 'b');
        // What the interrupted attempt left: its conflict copy, recorded in
        // the checkpoint before it was written.
        await _write(
          cloudStore,
          cloudRoot,
          'a (Conflict device).pdf',
          'device',
        );
        await locations.writeCheckpoint(
          StorageMigrationCheckpoint(
            source: StorageLocation.local,
            destination: StorageLocation.iCloud,
            phase: StorageMigrationPhase.copying,
            writtenFiles: [
              MigrationWrittenFile(
                relativePath: 'a (Conflict device).pdf',
                digest: await contentDigest(
                  File('${local.rootDirectory.path}/a.pdf'),
                ),
              ),
            ],
          ),
        );
        var checks = 0;

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          shouldCancel: () => checks++ > 0,
        );

        expect(result.failureOrNull, isA<CancelledFailure>());
        expect(
          File('${cloudRoot.path}/a (Conflict device).pdf').existsSync(),
          isFalse,
        );
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'cloud');
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isTrue);
        expect((await locations.readCheckpoint()).valueOrNull, isNull);
      },
    );

    // PR #2 review: after an interrupted merge, another device may edit a file
    // the earlier attempt wrote. Cancelling the retry must not delete that
    // edit, even though the path is recorded as this migration's.
    test(
      'a cancelled retry keeps an owned file another device has since edited',
      () async {
        platform.marker = const {
          'schemaVersion': 1,
          'libraryIdentifier': 'docscanly-library',
        };
        await _write(cloudStore, cloudRoot, 'a.pdf', 'cloud');
        await _write(local, localContainer, 'a.pdf', 'device');
        await _write(local, localContainer, 'b.pdf', 'b');
        final written = await contentDigest(
          File('${local.rootDirectory.path}/a.pdf'),
        );
        // The interrupted attempt wrote its conflict copy and recorded it…
        await locations.writeCheckpoint(
          StorageMigrationCheckpoint(
            source: StorageLocation.local,
            destination: StorageLocation.iCloud,
            phase: StorageMigrationPhase.copying,
            writtenFiles: [
              MigrationWrittenFile(
                relativePath: 'a (Conflict device).pdf',
                digest: written,
              ),
            ],
          ),
        );
        // …and another device has since edited that copy in iCloud.
        await _write(
          cloudStore,
          cloudRoot,
          'a (Conflict device).pdf',
          'edited on the other device',
        );
        var checks = 0;

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          shouldCancel: () => checks++ > 0,
        );

        expect(result.failureOrNull, isA<CancelledFailure>());
        expect(
          File('${cloudRoot.path}/a (Conflict device).pdf').readAsStringSync(),
          'edited on the other device',
          reason: 'Another device\'s edit must survive the rollback.',
        );
        // The retry's own new copy, under the next conflict name, is removed.
        expect(
          File('${cloudRoot.path}/a (Conflict device 2).pdf').existsSync(),
          isFalse,
        );
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'cloud');
        expect((await locations.readCheckpoint()).valueOrNull, isNull);
      },
    );

    test(
      'an owned entry from an older checkpoint without a digest is kept',
      () async {
        await _write(local, localContainer, 'a.pdf', 'a');
        await _write(local, localContainer, 'b.pdf', 'b');
        await _write(cloudStore, cloudRoot, 'legacy.pdf', 'unknown');
        await locations.writeCheckpoint(
          const StorageMigrationCheckpoint(
            source: StorageLocation.local,
            destination: StorageLocation.iCloud,
            phase: StorageMigrationPhase.copying,
            writtenFiles: [MigrationWrittenFile(relativePath: 'legacy.pdf')],
          ),
        );
        var checks = 0;

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          shouldCancel: () => checks++ > 0,
        );

        expect(result.failureOrNull, isA<CancelledFailure>());
        expect(File('${cloudRoot.path}/legacy.pdf').existsSync(), isTrue);
        expect(File('${cloudRoot.path}/a.pdf').existsSync(), isFalse);
      },
    );

    test('conflict names are ordinal, foldered and length-safe', () {
      final path = LibraryPath.parse('Tax/2026/Receipt.pdf');
      expect(
        conflictCopyPath(path, 1).relative,
        'Tax/2026/Receipt (Conflict device).pdf',
      );
      expect(
        conflictCopyPath(path, 3).relative,
        'Tax/2026/Receipt (Conflict device 3).pdf',
      );
      final long = LibraryPath.parse('${'x' * 251}.pdf');
      final renamed = conflictCopyPath(long, 12).fileName;
      expect(renamed.length, lessThanOrEqualTo(LibraryPath.maxNameLength));
      expect(renamed, endsWith(' (Conflict device 12).pdf'));
    });

    // The move stopped part-way and the user carried on with the device
    // library before it resumed.
    group('a resumed move follows what the device holds now', () {
      late _FaultInjectingStore destination;
      late MigrateLibraryLocation useCase;

      /// Copies the first file, then fails: `a.pdf` is in iCloud, the rest
      /// are not, and the checkpoint is kept.
      Future<void> stopAfterFirstCopy() async {
        destination = _FaultInjectingStore(cloudStore);
        destination.afterSuccessfulWrite = () {
          destination.nextWriteFailure = const Failure.storage(
            debugDetail: 'interrupted',
          );
        };
        useCase = MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: local, iCloud: destination),
          cloud: PlatformCloudContainerRepository(platform),
        );
        final first = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );
        expect(first.isFailure, isTrue);
        expect(File('${cloudRoot.path}/a.pdf').existsSync(), isTrue);
        expect((await locations.readCheckpoint()).valueOrNull, isNotNull);
      }

      Future<Result<void>> resume({
        StorageMigrationProgressCallback? onProgress,
      }) => useCase(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
        onProgress: onProgress,
      );

      test('a document deleted since does not come back in iCloud', () async {
        await _write(local, localContainer, 'a.pdf', 'deleted later');
        await _write(local, localContainer, 'b.pdf', 'kept');
        await stopAfterFirstCopy();
        await local.delete(LibraryPath.parse('a.pdf'));
        final progress = <StorageMigrationProgress>[];

        final result = await resume(onProgress: progress.add);

        expect(result.isSuccess, isTrue);
        expect(File('${cloudRoot.path}/a.pdf').existsSync(), isFalse);
        expect(File('${cloudRoot.path}/b.pdf').readAsStringSync(), 'kept');
        expect(
          progress.every((step) => step.completedFiles <= step.totalFiles),
          isTrue,
          reason: 'the deleted document is no longer counted as done',
        );
      });

      test('a document trashed since is only in the Trash', () async {
        await _write(local, localContainer, 'a.pdf', 'trashed later');
        await _write(local, localContainer, 'b.pdf', 'kept');
        await stopAfterFirstCopy();
        await local.moveFileToTrash('t1', LibraryPath.parse('a.pdf'));

        final result = await resume();

        expect(result.isSuccess, isTrue);
        expect(File('${cloudRoot.path}/a.pdf').existsSync(), isFalse);
        expect(
          File(
            '${cloudRoot.path}/$publicTrashFolderName/t1/payload/a.pdf',
          ).readAsStringSync(),
          'trashed later',
        );
      });

      test('a document edited since keeps its name, with no conflict '
          'copy', () async {
        await _write(local, localContainer, 'a.pdf', 'first version');
        await _write(local, localContainer, 'b.pdf', 'kept');
        await stopAfterFirstCopy();
        await _write(local, localContainer, 'a.pdf', 'second version');

        final result = await resume();

        expect(result.isSuccess, isTrue);
        expect(
          File('${cloudRoot.path}/a.pdf').readAsStringSync(),
          'second version',
        );
        expect(
          cloudRoot.listSync().whereType<File>().map(
            (file) => file.uri.pathSegments.last,
          ),
          unorderedEquals(['a.pdf', 'b.pdf']),
        );
      });

      test('a copy another device changed is not this move\'s to '
          'remove', () async {
        await _write(local, localContainer, 'a.pdf', 'mine');
        await _write(local, localContainer, 'b.pdf', 'kept');
        await stopAfterFirstCopy();
        File('${cloudRoot.path}/a.pdf').writeAsStringSync('edited elsewhere');
        await local.delete(LibraryPath.parse('a.pdf'));

        final result = await resume();

        expect(result.isSuccess, isTrue);
        expect(
          File('${cloudRoot.path}/a.pdf').readAsStringSync(),
          'edited elsewhere',
        );
      });

      test('an outdated copy that cannot be removed stops the move, and '
          'is still this move\'s on the next try', () async {
        await _write(local, localContainer, 'a.pdf', 'first version');
        await _write(local, localContainer, 'b.pdf', 'kept');
        await stopAfterFirstCopy();
        await _write(local, localContainer, 'a.pdf', 'second version');
        destination.nextRemovalFailure = const Failure.storage(
          debugDetail: 'busy',
        );

        final stopped = await resume();

        expect(stopped.failureOrNull, isA<StorageFailure>());
        expect(
          File('${cloudRoot.path}/a.pdf').readAsStringSync(),
          'first version',
        );

        final result = await resume();

        expect(result.isSuccess, isTrue);
        expect(
          File('${cloudRoot.path}/a.pdf').readAsStringSync(),
          'second version',
        );
        expect(
          cloudRoot.listSync().whereType<File>().map(
            (file) => file.uri.pathSegments.last,
          ),
          unorderedEquals(['a.pdf', 'b.pdf']),
        );
      });

      // A copy whose name leaves no room to set it aside cannot be removed
      // safely. It is kept, and the move goes on.
      test('an outdated copy with a very long name is kept, and the move '
          'still finishes', () async {
        final name = '${'a' * 236}.pdf';
        await _write(local, localContainer, name, 'first version');
        await _write(local, localContainer, 'b.pdf', 'kept');
        destination = _FaultInjectingStore(cloudStore);
        destination.afterSuccessfulWrite = () {
          destination.nextWriteFailure = const Failure.storage(
            debugDetail: 'interrupted',
          );
        };
        useCase = MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: local, iCloud: destination),
          cloud: PlatformCloudContainerRepository(platform),
        );
        expect((await resume()).isFailure, isTrue);
        expect(File('${cloudRoot.path}/$name').existsSync(), isTrue);
        await _write(local, localContainer, name, 'second version');

        final result = await resume();

        expect(result.isSuccess, isTrue);
        expect(
          File('${cloudRoot.path}/$name').readAsStringSync(),
          'first version',
        );
        expect(
          File(
            '${cloudRoot.path}/'
            '${conflictCopyPath(LibraryPath.parse(name), 1).fileName}',
          ).readAsStringSync(),
          'second version',
        );
      });

      test('an unchanged document is not copied a second time', () async {
        await _write(local, localContainer, 'a.pdf', 'same');
        await _write(local, localContainer, 'b.pdf', 'kept');
        await stopAfterFirstCopy();
        destination.createdPaths.clear();

        final result = await resume();

        expect(result.isSuccess, isTrue);
        expect(destination.createdPaths, ['b.pdf']);
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'same');
      });
    });

    // The switch is two writes. Stopped between them, the location says
    // iCloud while the checkpoint still says `switching`.
    group('a move stopped between the switch and its checkpoint', () {
      late _RefusingCleaningCheckpoint refusing;
      late StorageLocationPreferences refusingLocations;
      late MigrateLibraryLocation useCase;

      setUp(() {
        refusing = _RefusingCleaningCheckpoint({
          'settings.storage.location.v1': 'local',
        });
        refusingLocations = StorageLocationPreferences(refusing);
        useCase = MigrateLibraryLocation(
          locations: refusingLocations,
          stores: FixedLibraryStoreResolver(local: local, iCloud: cloudStore),
          cloud: PlatformCloudContainerRepository(platform),
        );
      });

      test(
        'reports the failed checkpoint, after reporting the switch',
        () async {
          await _write(local, localContainer, 'a.pdf', 'source');
          final phases = <StorageMigrationPhase>[];

          final result = await useCase(
            source: StorageLocation.local,
            destination: StorageLocation.iCloud,
            onProgress: (progress) => phases.add(progress.phase),
          );

          expect(result.failureOrNull, isA<StorageFailure>());
          expect(phases.last, StorageMigrationPhase.cleaning);
          expect(
            (await refusingLocations.readLocation()).valueOrNull,
            StorageLocation.iCloud,
          );
          expect(
            (await refusingLocations.readCheckpoint()).valueOrNull?.phase,
            StorageMigrationPhase.switching,
          );
          // Nothing was cleaned up without a record that cleanup had begun.
          expect(
            File('${local.rootDirectory.path}/a.pdf').existsSync(),
            isTrue,
          );
        },
      );

      test('the next run finishes forward and a cancel removes nothing '
          'from iCloud', () async {
        await _write(local, localContainer, 'a.pdf', 'source');
        await _write(local, localContainer, 'Tax/b.pdf', 'tax');
        await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );
        refusing.refuse = false;
        final phases = <StorageMigrationPhase>[];

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          // "Continue on this device", pressed straight away.
          shouldCancel: () => true,
          onProgress: (progress) => phases.add(progress.phase),
        );

        expect(result.isSuccess, isTrue);
        expect(phases.first, StorageMigrationPhase.cleaning);
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'source');
        expect(File('${cloudRoot.path}/Tax/b.pdf').readAsStringSync(), 'tax');
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isFalse);
        expect(
          (await refusingLocations.readLocation()).valueOrNull,
          StorageLocation.iCloud,
        );
        expect((await refusingLocations.readCheckpoint()).valueOrNull, isNull);
      });

      test('a `switching` checkpoint whose switch never happened is still '
          'an unfinished copy', () async {
        await _write(local, localContainer, 'a.pdf', 'source');
        await locations.writeCheckpoint(
          const StorageMigrationCheckpoint(
            source: StorageLocation.local,
            destination: StorageLocation.iCloud,
            phase: StorageMigrationPhase.switching,
          ),
        );
        final phases = <StorageMigrationPhase>[];

        final result = await migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          onProgress: (progress) => phases.add(progress.phase),
        );

        expect(result.isSuccess, isTrue);
        // Copied and verified before anything on the device was removed.
        expect(phases.first, StorageMigrationPhase.copying);
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'source');
      });
    });

    test('LoadedStorageLocation calls a switched move iCloud whatever its '
        'checkpoint says', () {
      const switching = StorageMigrationCheckpoint(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
        phase: StorageMigrationPhase.switching,
      );
      const available = CloudAvailability(CloudAvailabilityStatus.available);
      const decision = StorageDecision.migrateToICloud(resume: switching);

      expect(
        const LoadedStorageLocation(
          decision: decision,
          cloudAvailability: available,
          stored: StorageLocation.iCloud,
        ).location,
        StorageLocation.iCloud,
      );
      expect(
        const LoadedStorageLocation(
          decision: decision,
          cloudAvailability: available,
          stored: StorageLocation.local,
        ).location,
        StorageLocation.local,
      );
    });

    // Folders made in the Files app can carry names DocScanly refuses for a
    // new folder. The move used to fail on them at every launch.
    test('folders are moved under the names they already have', () async {
      final root = local.rootDirectory.path;
      File('$root/Bills?/a.pdf')
        ..createSync(recursive: true)
        ..writeAsStringSync('bill');
      Directory('$root/Notes: old').createSync();
      Directory('$root/Co.').createSync();

      final result = await migrate(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
      );

      expect(result.isSuccess, isTrue);
      expect(File('${cloudRoot.path}/Bills?/a.pdf').readAsStringSync(), 'bill');
      expect(Directory('${cloudRoot.path}/Notes: old').existsSync(), isTrue);
      expect(Directory('${cloudRoot.path}/Co.').existsSync(), isTrue);
      expect(Directory('$root/Bills?').existsSync(), isFalse);
    });

    // A document another device has not finished syncing down sits in the
    // container under a dot-name, which no listing shows.
    test('a cancel keeps a folder that only looks empty', () async {
      final placeholder = File('${cloudRoot.path}/Tax/.Receipt.pdf.icloud')
        ..createSync(recursive: true)
        ..writeAsStringSync('placeholder');
      Directory('${cloudRoot.path}/Empty').createSync();
      await _write(local, localContainer, 'Tax/a.pdf', 'a');
      await local.createFolder(const ['Empty']);
      await _write(local, localContainer, 'z.pdf', 'z');
      var checks = 0;

      final result = await migrate(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
        shouldCancel: () => checks++ > 0,
      );

      expect(result.failureOrNull, isA<CancelledFailure>());
      expect(File('${cloudRoot.path}/Tax/a.pdf').existsSync(), isFalse);
      expect(placeholder.readAsStringSync(), 'placeholder');
      // A folder that really is empty is still tidied away.
      expect(Directory('${cloudRoot.path}/Empty').existsSync(), isFalse);
    });

    test('a marker that could not be read in time is not taken for '
        'absent', () async {
      final slow = _SlowMarkerPlatform();
      final store = InMemoryPreferenceStore({
        'settings.storage.location.v1': 'local',
      });

      final loaded = await LoadStorageLocation(
        locations: StorageLocationPreferences(store),
        cloud: PlatformCloudContainerRepository(slow),
        localStore: local,
      )();

      expect(loaded.failureOrNull, isA<StorageFailure>());
      // Neither adopted nor given a fresh marker over the unread one.
      expect(slow.markerWrites, 0);
      expect(store.values['settings.storage.location.v1'], 'local');
      await slow.dispose();
    });

    test('a cancel with an unreadable marker removes no folders', () async {
      final slow = _SlowMarkerPlatform();
      Directory('${cloudRoot.path}/Tax').createSync();
      await _write(local, localContainer, 'Tax/a.pdf', 'a');
      await _write(local, localContainer, 'z.pdf', 'z');
      var checks = 0;

      final result =
          await MigrateLibraryLocation(
            locations: locations,
            stores: FixedLibraryStoreResolver(local: local, iCloud: cloudStore),
            cloud: PlatformCloudContainerRepository(slow),
          )(
            source: StorageLocation.local,
            destination: StorageLocation.iCloud,
            shouldCancel: () => checks++ > 0,
          );

      expect(result.failureOrNull, isA<CancelledFailure>());
      expect(File('${cloudRoot.path}/Tax/a.pdf').existsSync(), isFalse);
      // The library may be established: its folders are not this move's.
      expect(Directory('${cloudRoot.path}/Tax').existsSync(), isTrue);
      await slow.dispose();
    });

    test('a document that cannot be read fails the move instead of '
        'throwing', () async {
      await _write(local, localContainer, 'a.pdf', 'source');
      final unreadable = '${local.rootDirectory.path}/a.pdf';
      await Process.run('chmod', ['000', unreadable]);
      addTearDown(() => Process.run('chmod', ['600', unreadable]));

      final result = await migrate(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
      );

      expect(result.failureOrNull, isA<StorageFailure>());
      expect(File('${cloudRoot.path}/a.pdf').existsSync(), isFalse);
      expect(
        (await locations.readLocation()).valueOrNull,
        StorageLocation.local,
      );
    });

    test('a store that throws fails the move instead of throwing', () async {
      await _write(local, localContainer, 'a.pdf', 'source');
      final result = await MigrateLibraryLocation(
        locations: locations,
        stores: FixedLibraryStoreResolver(
          local: local,
          iCloud: _ThrowingStore(cloudStore),
        ),
        cloud: PlatformCloudContainerRepository(platform),
      )(source: StorageLocation.local, destination: StorageLocation.iCloud);

      expect(result.failureOrNull, isA<UnexpectedFailure>());
      expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isTrue);
    });

    group('a file that reaches iCloud while this move is copying', () {
      late _FaultInjectingStore destination;
      late MigrateLibraryLocation useCase;

      setUp(() {
        destination = _FaultInjectingStore(cloudStore);
        useCase = MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: local, iCloud: destination),
          cloud: PlatformCloudContainerRepository(platform),
        );
      });

      // PR #13 review: this used to fail the whole move, and only a retry
      // kept both.
      test('is kept, and this move\'s copy goes beside it', () async {
        await _write(local, localContainer, 'a.pdf', 'mine');
        // Synced in after the move found the name free.
        destination.beforeCreate = () {
          File('${cloudRoot.path}/a.pdf').writeAsStringSync('other device');
        };

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.isSuccess, isTrue);
        expect(
          File('${cloudRoot.path}/a.pdf').readAsStringSync(),
          'other device',
        );
        expect(
          File('${cloudRoot.path}/a (Conflict device).pdf').readAsStringSync(),
          'mine',
        );
        expect(destination.createdPaths, ['a.pdf', 'a (Conflict device).pdf']);
      });

      test('with the same bytes counts as copied, and is not this move\'s '
          'to remove', () async {
        await _write(local, localContainer, 'a.pdf', 'same');
        await _write(local, localContainer, 'b.pdf', 'b');
        destination.beforeCreate = () {
          File('${cloudRoot.path}/a.pdf').writeAsStringSync('same');
        };
        var checks = 0;

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          // After `a.pdf`, before `b.pdf`.
          shouldCancel: () => checks++ > 0,
        );

        expect(result.failureOrNull, isA<CancelledFailure>());
        expect(destination.createdPaths, ['a.pdf']);
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'same');
      });

      test('in the reserved Trash is a conflict, never a renamed '
          'copy', () async {
        const trashPath = '$publicTrashFolderName/t-1/payload/a.pdf';
        await _write(local, localContainer, trashPath, 'device');
        destination.beforeCreate = () {
          File('${cloudRoot.path}/$trashPath')
            ..createSync(recursive: true)
            ..writeAsStringSync('other device');
        };

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(
          result.failureOrNull,
          isA<StorageFailure>().having(
            (failure) => failure.debugDetail,
            'debugDetail',
            'cloud:conflict',
          ),
        );
        expect(destination.createdPaths, [trashPath]);
        expect(
          File('${cloudRoot.path}/$trashPath').readAsStringSync(),
          'other device',
        );
      });

      test('as something that is not a file fails the move instead of '
          'asking for the name for ever', () async {
        await _write(local, localContainer, 'a.pdf', 'mine');
        destination.beforeCreate = () {
          Directory('${cloudRoot.path}/a.pdf').createSync();
        };

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.failureOrNull, isA<ValidationFailure>());
        expect(destination.createdPaths, ['a.pdf']);
        expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isTrue);
      });

      test('with the same bytes is not removed by a later cancel', () async {
        await _write(local, localContainer, 'a.pdf', 'same');
        destination.nextWriteFailure = const Failure.storageFull();
        final first = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );
        expect(first.failureOrNull, isA<StorageFullFailure>());
        // Another device's copy of the very same document arrives.
        File('${cloudRoot.path}/a.pdf').writeAsStringSync('same');

        final cancelled = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          shouldCancel: () => true,
        );

        expect(cancelled.failureOrNull, isA<CancelledFailure>());
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'same');
      });
    });

    // PR #13 review: the file was checked and then deleted by name, so a
    // version another device wrote in between was the one deleted.
    group('a version another device writes after this move checked its '
        'copy', () {
      late _FaultInjectingStore destination;
      late MigrateLibraryLocation useCase;

      setUp(() {
        destination = _FaultInjectingStore(cloudStore);
        useCase = MigrateLibraryLocation(
          locations: locations,
          stores: FixedLibraryStoreResolver(local: local, iCloud: destination),
          cloud: PlatformCloudContainerRepository(platform),
        );
      });

      List<String> cloudNames() => [
        for (final entity in cloudRoot.listSync())
          entity.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty),
      ];

      test('survives a cancel', () async {
        await _write(local, localContainer, 'a.pdf', 'mine');
        await _write(local, localContainer, 'b.pdf', 'b');
        destination.beforeRemoval = () {
          File('${cloudRoot.path}/a.pdf').writeAsStringSync('edited elsewhere');
        };
        var checks = 0;

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
          shouldCancel: () => checks++ > 0,
        );

        expect(result.failureOrNull, isA<CancelledFailure>());
        expect(
          File('${cloudRoot.path}/a.pdf').readAsStringSync(),
          'edited elsewhere',
        );
        expect(cloudNames(), ['a.pdf'], reason: 'nothing is left set aside');
      });

      test('survives a resumed move that replaces its outdated copy', () async {
        await _write(local, localContainer, 'a.pdf', 'first version');
        await _write(local, localContainer, 'b.pdf', 'kept');
        destination.afterSuccessfulWrite = () {
          destination.nextWriteFailure = const Failure.storage(
            debugDetail: 'interrupted',
          );
        };
        final first = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );
        expect(first.isFailure, isTrue);
        await _write(local, localContainer, 'a.pdf', 'second version');
        destination.beforeRemoval = () {
          File('${cloudRoot.path}/a.pdf').writeAsStringSync('edited elsewhere');
        };

        final result = await useCase(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        );

        expect(result.isSuccess, isTrue);
        expect(
          File('${cloudRoot.path}/a.pdf').readAsStringSync(),
          'edited elsewhere',
        );
        // No longer this move's copy, so the device's version goes beside it.
        expect(
          File('${cloudRoot.path}/a (Conflict device).pdf').readAsStringSync(),
          'second version',
        );
      });

      test('is kept by a store that cannot check and delete in one '
          'step', () async {
        await _write(local, localContainer, 'a.pdf', 'mine');
        await _write(local, localContainer, 'b.pdf', 'b');
        final pathOnly = _PathOnlyStore(cloudStore);
        var checks = 0;

        final result =
            await MigrateLibraryLocation(
              locations: locations,
              stores: FixedLibraryStoreResolver(local: local, iCloud: pathOnly),
              cloud: PlatformCloudContainerRepository(platform),
            )(
              source: StorageLocation.local,
              destination: StorageLocation.iCloud,
              shouldCancel: () => checks++ > 0,
            );

        expect(result.failureOrNull, isA<CancelledFailure>());
        expect(pathOnly.deletedPaths, isEmpty);
        expect(File('${cloudRoot.path}/a.pdf').readAsStringSync(), 'mine');
      });
    });

    test('safe cancellation rolls back verified destination copies', () async {
      await _write(local, localContainer, 'a.pdf', 'a');
      await _write(local, localContainer, 'b.pdf', 'b');
      var checks = 0;

      final result = await migrate(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
        shouldCancel: () => checks++ > 0,
      );

      expect(result.failureOrNull, isA<CancelledFailure>());
      expect(File('${cloudRoot.path}/a.pdf').existsSync(), isFalse);
      expect(File('${local.rootDirectory.path}/a.pdf').existsSync(), isTrue);
      expect(
        (await locations.readLocation()).valueOrNull,
        StorageLocation.local,
      );
      expect((await locations.readCheckpoint()).valueOrNull, isNull);
    });
  });
}

ScriptedICloudPlatform _establishedPlatform() => ScriptedICloudPlatform(
  marker: const {'schemaVersion': 1, 'libraryIdentifier': 'docscanly-library'},
);

Future<void> _write(
  PublicFileStore store,
  Directory scratch,
  String relative,
  String contents,
) async {
  final source = File('${scratch.path}/source-${relative.hashCode}.pdf')
    ..writeAsStringSync(contents);
  final result = await store.writeFile(
    LibraryPath.parse(relative),
    source.path,
  );
  source.deleteSync();
  expect(result.isSuccess, isTrue);
}

/// The real store over another store's folder, with faults on request.
///
/// A filesystem store rather than a wrapper around one, as the stores the app
/// hands the migration are: what the migration may do to a destination
/// depends on that.
class _FaultInjectingStore extends FilesystemPublicFileStore {
  _FaultInjectingStore(FilesystemPublicFileStore delegate)
    : super.atRoot(delegate.rootDirectory);

  Failure? nextWriteFailure;
  Failure? nextDeleteFailure;
  bool corruptNextWrite = false;
  void Function()? afterSuccessfulWrite;

  /// Runs once, after the migration found the path free and before the store
  /// is asked to create it.
  void Function()? beforeCreate;

  /// Runs once, after the migration found a file to be its own and at the
  /// moment it asks the store to remove it.
  void Function()? beforeRemoval;

  /// Returned once, in place of removing a file the migration took for its
  /// own.
  Failure? nextRemovalFailure;

  /// Every path the migration asked this store to create.
  final List<String> createdPaths = [];

  // The migration creates its copies exclusively, so this is where a write
  // fault is injected.
  @override
  Future<Result<CreatedFile>> createFile(
    LibraryPath path,
    String sourcePath,
  ) async {
    createdPaths.add(path.relative);
    final failure = nextWriteFailure;
    nextWriteFailure = null;
    if (failure != null) return Result<CreatedFile>.failure(failure);
    beforeCreate?.call();
    beforeCreate = null;
    var source = sourcePath;
    if (corruptNextWrite) {
      corruptNextWrite = false;
      // Bad bytes that the store itself wrote, as a failing disk would
      // produce, so the file is still the store's own to take back.
      source = '$sourcePath.corrupted';
      File(source).writeAsStringSync('corrupted');
    }
    final result = await super.createFile(path, source);
    if (source != sourcePath) File(source).deleteSync();
    if (result.isSuccess) {
      afterSuccessfulWrite?.call();
      afterSuccessfulWrite = null;
    }
    return result;
  }

  @override
  Future<Result<void>> delete(LibraryPath path) async {
    final failure = nextDeleteFailure;
    nextDeleteFailure = null;
    if (failure != null) return Result<void>.failure(failure);
    beforeRemoval?.call();
    beforeRemoval = null;
    return super.delete(path);
  }

  @override
  Future<Result<bool>> deleteIfUnchanged(
    LibraryPath path, {
    required Future<bool> Function(File file) isUnchanged,
  }) async {
    final failure = nextRemovalFailure;
    nextRemovalFailure = null;
    if (failure != null) return Result<bool>.failure(failure);
    beforeRemoval?.call();
    beforeRemoval = null;
    return super.deleteIfUnchanged(path, isUnchanged: isUnchanged);
  }
}

/// A store that is not a filesystem store, and so has no way to check a file
/// and delete it in one step.
class _PathOnlyStore implements PublicFileStore {
  _PathOnlyStore(this.delegate);

  final PublicFileStore delegate;

  /// Every path this store was asked to delete.
  final List<String> deletedPaths = [];

  @override
  Future<Result<void>> initialise() => delegate.initialise();

  @override
  Future<Result<List<PublicEntry>>> listRecursive(List<String> folders) =>
      delegate.listRecursive(folders);

  @override
  Future<Result<void>> createFolder(List<String> folders) =>
      delegate.createFolder(folders);

  @override
  Future<Result<bool>> exists(LibraryPath path) => delegate.exists(path);

  @override
  Future<Result<String>> materialise(LibraryPath path) =>
      delegate.materialise(path);

  @override
  Future<Result<void>> releaseMaterialised(LibraryPath path) =>
      delegate.releaseMaterialised(path);

  @override
  Future<Result<CreatedFile>> createFile(LibraryPath path, String sourcePath) =>
      delegate.createFile(path, sourcePath);

  @override
  Future<Result<void>> deleteCreated(CreatedFile created) =>
      delegate.deleteCreated(created);

  @override
  Future<Result<void>> delete(LibraryPath path) {
    deletedPaths.add(path.relative);
    return delegate.delete(path);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingPreferenceStore extends InMemoryPreferenceStore {
  @override
  Future<Result<String?>> readString(String key) async =>
      const Result<String?>.failure(Failure.storage(debugDetail: 'read'));
}

class _FailingICloudPlatform extends ScriptedICloudPlatform {
  _FailingICloudPlatform({
    this.failAvailability = false,
    this.failList = false,
    this.failPick = false,
    this.failRelease = false,
    super.pickedPaths,
  });

  final bool failAvailability;
  final bool failList;
  final bool failPick;
  final bool failRelease;

  @override
  Future<String> availability() {
    if (failAvailability) {
      throw PlatformException(code: 'unavailable');
    }
    return super.availability();
  }

  @override
  Future<List<ICloudItemData>> listItems() {
    if (failList) throw PlatformException(code: 'offline');
    return super.listItems();
  }

  @override
  Future<List<String>> pickImportFolder() {
    if (failPick) throw PlatformException(code: 'picker_failed');
    return super.pickImportFolder();
  }

  @override
  Future<void> releaseImportFolder(List<String> paths) {
    if (failRelease) throw PlatformException(code: 'release_failed');
    return super.releaseImportFolder(paths);
  }
}

class _FailingListStore implements PublicFileStore {
  @override
  Future<Result<List<PublicEntry>>> listRecursive(List<String> folders) async =>
      const Result<List<PublicEntry>>.failure(
        Failure.storage(debugDetail: 'list'),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MarkerCountingPlatform extends ScriptedICloudPlatform {
  _MarkerCountingPlatform()
    : super(
        marker: const {
          'schemaVersion': 1,
          'libraryIdentifier': 'docscanly-library',
        },
      );

  int markerWrites = 0;

  @override
  Future<void> writeMarker(Map<String, Object?> marker) {
    markerWrites++;
    return super.writeMarker(marker);
  }
}

/// Refuses every write while [refuse] is set.
class _RefusingPreferenceStore extends InMemoryPreferenceStore {
  _RefusingPreferenceStore(super.initial);

  bool refuse = false;

  @override
  Future<Result<void>> writeString(String key, String value) async => refuse
      ? const Result<void>.failure(Failure.storage(debugDetail: 'refused'))
      : super.writeString(key, value);
}

/// Fails the one checkpoint write that records cleanup has begun.
class _RefusingCleaningCheckpoint extends InMemoryPreferenceStore {
  _RefusingCleaningCheckpoint(super.initial);

  bool refuse = true;

  @override
  Future<Result<void>> writeString(String key, String value) async =>
      refuse && value == StorageMigrationPhase.cleaning.name
      ? const Result<void>.failure(Failure.storage(debugDetail: 'checkpoint'))
      : super.writeString(key, value);
}

/// An iCloud container whose marker read never answers in time.
class _SlowMarkerPlatform extends ScriptedICloudPlatform {
  int markerWrites = 0;

  @override
  Future<Map<String, Object?>?> readMarker() =>
      throw TimeoutException('read_marker');

  @override
  Future<void> writeMarker(Map<String, Object?> marker) {
    markerWrites++;
    return super.writeMarker(marker);
  }
}

/// A store that breaks the contract and throws.
class _ThrowingStore extends _FaultInjectingStore {
  _ThrowingStore(super.delegate);

  @override
  Future<Result<bool>> exists(LibraryPath path) =>
      throw StateError('not a filesystem error');
}
