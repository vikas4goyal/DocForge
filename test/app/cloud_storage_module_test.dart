import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/app/cloud_storage_module.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/public_storage/filesystem_public_file_store.dart';
import 'package:doc_scanly/features/cloud_storage/application/usecases/migrate_library_location.dart';
import 'package:doc_scanly/features/cloud_storage/domain/entities/storage_decision.dart';
import 'package:doc_scanly/features/cloud_storage/domain/entities/storage_location.dart';
import 'package:doc_scanly/features/cloud_storage/infrastructure/datasource/scripted_icloud_platform.dart';
import 'package:doc_scanly/features/cloud_storage/presentation/cloud_storage_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('CloudStorageModule', () {
    late Directory scratch;
    late ScriptedICloudPlatform platform;

    setUp(() async {
      scratch = await Directory.systemTemp.createTemp('docscanly_module_');
      platform = ScriptedICloudPlatform(rootPath: '${scratch.path}/cloud');
      Directory('${scratch.path}/cloud').createSync();
    });

    tearDown(() async {
      await platform.dispose();
      await scratch.delete(recursive: true);
    });

    Future<CloudStorageModule> build(
      InMemoryPreferenceStore preferences, {
      bool continueLocal = false,
      bool legacyPayloadsPending = false,
    }) async => (await buildCloudStorageModule(
      preferences: preferences,
      documentsDirectory: Directory('${scratch.path}/documents'),
      platform: platform,
      continueLocalThisSession: continueLocal,
      legacyPayloadsPending: legacyPayloadsPending,
    )).valueOrNull!;

    test('an iCloud session summarises and resolves the iCloud root', () async {
      final module = await build(InMemoryPreferenceStore());

      expect(
        module.decision,
        const StorageDecision.useICloud(writeMarker: true),
      );
      expect(module.authority, StorageLocation.iCloud);
      expect(module.summary, 'iCloud Drive');
      final store = (await module.authoritativeStore()).valueOrNull!;
      expect(
        (store as FilesystemPublicFileStore).rootDirectory.path,
        '${scratch.path}/cloud',
      );
    });

    test('a device session summarises and resolves the device root', () async {
      platform.availabilityValue = 'signedOut';
      final module = await build(InMemoryPreferenceStore());

      expect(module.authority, StorageLocation.local);
      expect(module.summary, 'On this device');
      expect(
        (await module.authoritativeStore()).valueOrNull,
        same(module.localStore),
      );
    });

    test('the session override is passed to the startup policy', () async {
      final module = await build(
        InMemoryPreferenceStore({'settings.storage.location.v1': 'local'}),
        continueLocal: true,
      );
      expect(module.authority, StorageLocation.local);
    });

    test('documents waiting in the retired folder reach the startup '
        'policy', () async {
      final module = await build(
        InMemoryPreferenceStore(),
        legacyPayloadsPending: true,
      );
      expect(module.authority, StorageLocation.local);
    });

    test('migration refuses to start while iCloud is unavailable', () async {
      final module = await build(InMemoryPreferenceStore());
      platform.availabilityValue = 'disabled';

      final result = await module.migrate(
        source: StorageLocation.local,
        destination: StorageLocation.iCloud,
      );

      expect(result.failureOrNull, isA<StorageFailure>());
    });

    test('a missing container root is reported, never replaced', () async {
      final module = await build(
        InMemoryPreferenceStore({'settings.storage.location.v1': 'icloud'}),
      );
      platform.rootPath = null;

      expect(
        (await module.authoritativeStore()).failureOrNull,
        isA<StorageFailure>(),
      );
      expect(
        (await module.migrate(
          source: StorageLocation.local,
          destination: StorageLocation.iCloud,
        )).failureOrNull,
        isA<StorageFailure>(),
      );
    });
  });

  group('CloudLibraryUnavailableApp', () {
    Future<void> pump(
      WidgetTester tester, {
      required Future<Widget> Function() onRetry,
      Future<Widget> Function()? onUseDevice,
    }) async {
      await tester.pumpWidget(
        CloudLibraryUnavailableApp(onRetry: onRetry, onUseDevice: onUseDevice),
      );
    }

    testWidgets('announces the unavailable library and retries', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, onRetry: () async => _stand('recomposed'));

      expect(
        find.bySemanticsLabel(CloudStorageSemantics.unavailable),
        findsOneWidget,
      );
      expect(find.byKey(CloudStorageKeys.useDevice), findsNothing);

      await tester.tap(find.byKey(CloudStorageKeys.retry));
      await tester.pump();
      expect(find.text('recomposed'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('the device escape runs only after confirmation', (
      tester,
    ) async {
      var adopted = 0;
      await pump(
        tester,
        onRetry: () async => _stand('retried'),
        onUseDevice: () async {
          adopted++;
          return _stand('device library');
        },
      );

      await tester.tap(find.byKey(CloudStorageKeys.useDevice));
      await tester.pumpAndSettle();
      expect(find.byKey(CloudStorageKeys.useDeviceConfirm), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(adopted, 0);

      await tester.tap(find.byKey(CloudStorageKeys.useDevice));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CloudStorageKeys.useDeviceConfirm));
      await tester.pumpAndSettle();

      expect(adopted, 1);
      expect(find.text('device library'), findsOneWidget);
    });

    testWidgets(
      'a retry that cannot start the app says so, and can be retried',
      (tester) async {
        // Composition opens the database and the library folder; either can
        // throw. The screen used to stay on "Checking iCloud…" with its buttons
        // disabled until the app was force-quit.
        var attempts = 0;
        await pump(
          tester,
          onRetry: () async {
            attempts++;
            if (attempts == 1) throw StateError('the database is locked');
            return _stand('recomposed');
          },
        );

        await tester.tap(find.byKey(CloudStorageKeys.retry));
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text(cloudStartFailedMessage), findsOneWidget);
        expect(find.text('Checking iCloud…'), findsNothing);
        expect(
          tester
              .widget<FilledButton>(find.byKey(CloudStorageKeys.retry))
              .onPressed,
          isNotNull,
          reason: 'the retry control must be usable again.',
        );

        await tester.tap(find.byKey(CloudStorageKeys.retry));
        await tester.pump();
        await tester.pump();

        expect(attempts, 2);
        expect(find.text('recomposed'), findsOneWidget);
      },
    );

    testWidgets('the failure message goes away while the next attempt runs', (
      tester,
    ) async {
      final second = Completer<Widget>();
      var attempts = 0;
      await pump(
        tester,
        onRetry: () {
          attempts++;
          if (attempts == 1) throw StateError('the database is locked');
          return second.future;
        },
      );

      await tester.tap(find.byKey(CloudStorageKeys.retry));
      await tester.pump();
      await tester.pump();
      expect(find.text(cloudStartFailedMessage), findsOneWidget);

      await tester.tap(find.byKey(CloudStorageKeys.retry));
      await tester.pump();

      // An old error beside a running attempt reads as "it failed again".
      expect(find.text(cloudStartFailedMessage), findsNothing);
      expect(find.text('Checking iCloud…'), findsOneWidget);

      // And a tap while it runs does not start another beside it.
      await tester.tap(find.byKey(CloudStorageKeys.retry), warnIfMissed: false);
      await tester.pump();
      expect(attempts, 2);

      second.complete(_stand('recomposed'));
      await tester.pump();
      await tester.pump();
      expect(find.text('recomposed'), findsOneWidget);
    });

    testWidgets('a device escape that cannot start the app says so', (
      tester,
    ) async {
      var adoptions = 0;
      await pump(
        tester,
        onRetry: () async => _stand('retried'),
        onUseDevice: () async {
          adoptions++;
          if (adoptions == 1) throw StateError('the library folder is gone');
          return _stand('device library');
        },
      );

      await tester.tap(find.byKey(CloudStorageKeys.useDevice));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CloudStorageKeys.useDeviceConfirm));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(cloudStartFailedMessage), findsOneWidget);

      await tester.tap(find.byKey(CloudStorageKeys.useDevice));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CloudStorageKeys.useDeviceConfirm));
      await tester.pumpAndSettle();

      expect(find.text('device library'), findsOneWidget);
    });
  });

  group('CloudMigrationGateApp', () {
    /// A migration with nothing to move, which finishes at once.
    Future<Result<void>> migrated({
      required StorageLocation source,
      required StorageLocation destination,
      StorageMigrationProgressCallback? onProgress,
      bool Function()? shouldCancel,
    }) async => const Result<void>.success(null);

    testWidgets('a finished migration whose app cannot start says so, and can '
        'be retried', (tester) async {
      // The documents are already in iCloud at this point. A Continue button
      // that silently stopped working would leave the user staring at "done"
      // with no way into the app that holds them.
      var attempts = 0;
      await tester.pumpWidget(
        CloudMigrationGateApp(
          runMigration: migrated,
          onFinished: () async {
            attempts++;
            if (attempts == 1) throw StateError('the database is locked');
            return _stand('library in iCloud');
          },
          onContinueLocal: () async => _stand('device library'),
        ),
      );
      await tester.pumpAndSettle();

      final proceed = find.byKey(CloudStorageKeys.migrationContinue);
      await tester.ensureVisible(proceed);
      await tester.tap(proceed);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(cloudStartFailedDialogKey), findsOneWidget);
      expect(find.text(cloudStartFailedMessage), findsOneWidget);
      expect(find.text('library in iCloud'), findsNothing);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(cloudStartFailedDialogKey), findsNothing);

      // The same control works again.
      await tester.tap(proceed);
      await tester.pump();
      await tester.pump();

      expect(attempts, 2);
      expect(find.text('library in iCloud'), findsOneWidget);
    });

    testWidgets('a second tap while the app is starting starts nothing more', (
      tester,
    ) async {
      final composed = Completer<Widget>();
      var attempts = 0;
      await tester.pumpWidget(
        CloudMigrationGateApp(
          runMigration: migrated,
          onFinished: () {
            attempts++;
            return composed.future;
          },
          onContinueLocal: () async => _stand('device library'),
        ),
      );
      await tester.pumpAndSettle();

      final proceed = find.byKey(CloudStorageKeys.migrationContinue);
      await tester.ensureVisible(proceed);
      await tester.tap(proceed);
      await tester.tap(proceed);
      await tester.pump();

      // Two compositions at once would both open the same database.
      expect(attempts, 1);

      composed.complete(_stand('library in iCloud'));
      await tester.pump();
      await tester.pump();
      expect(find.text('library in iCloud'), findsOneWidget);
    });
  });
}

/// A recomposed-app stand-in; it replaces the whole app, so it brings its own
/// text direction.
Widget _stand(String label) =>
    Directionality(textDirection: TextDirection.ltr, child: Text(label));
