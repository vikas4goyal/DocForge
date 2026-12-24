/// Tier 1 — the composition seam itself.
///
/// Proves that [buildDocScanly] assembles the same tree `main.dart` used to
/// assemble inline, and that each platform-edge parameter is actually consulted
/// rather than quietly ignored. Without this, a substituted fake could be
/// accepted and dropped, and every flow above it would be testing the real
/// platform without saying so.
library;

import 'dart:io';

import 'package:doc_scanly/app/app.dart';
import 'package:doc_scanly/app/app_dependencies.dart';
import 'package:doc_scanly/app/cloud_storage_module.dart';
import 'package:doc_scanly/app/creation_module.dart';
import 'package:doc_scanly/app/doc_scanly.dart';
import 'package:doc_scanly/app/fake_dependencies.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/legacy_public_library_migration.dart';
import 'package:doc_scanly/core/storage/public_storage/filesystem_public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/features/app_security/domain/app_lock.dart';
import 'package:doc_scanly/features/app_security/domain/repositories/app_lock_repository.dart';
import 'package:doc_scanly/features/app_security/infrastructure/repositories/local_auth_authenticator.dart';
import 'package:doc_scanly/features/app_security/presentation/screens/unlock_screen.dart';
import 'package:doc_scanly/features/app_security/presentation/security_keys.dart';
import 'package:doc_scanly/features/app_security/presentation/widgets/app_lock_observer.dart';
import 'package:doc_scanly/features/app_shell/presentation/shell_keys.dart';
import 'package:doc_scanly/features/cloud_storage/infrastructure/datasource/ios_icloud_channel.dart';
import 'package:doc_scanly/features/cloud_storage/infrastructure/datasource/scripted_icloud_platform.dart';
import 'package:doc_scanly/features/cloud_storage/presentation/cloud_storage_keys.dart';
import 'package:doc_scanly/features/document_import/domain/repositories/import_repository.dart';
import 'package:doc_scanly/features/document_import/presentation/import_keys.dart';
import 'package:doc_scanly/features/document_library/infrastructure/models/isar_entities.dart';
import 'package:doc_scanly/features/document_library/presentation/library_dashboard_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/dashboard_screen.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/document_list_screen.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/library_reconciler.dart';
import 'package:doc_scanly/features/document_scanning/infrastructure/camera_scanner_repository.dart';
import 'package:doc_scanly/features/document_viewer/domain/repositories/pdf_renderer.dart';
import 'package:doc_scanly/features/document_viewer/infrastructure/repositories/pdfrx_renderer.dart';
import 'package:doc_scanly/features/onboarding/presentation/screens/onboarding_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory cacheDirectory;
  late Directory documentsDirectory;
  late Directory databaseDirectory;
  late Directory derivedDirectory;
  late Isar isar;

  setUpAll(() async {
    // Isar needs its native binaries; on a test VM they are downloaded once to
    // a temp location rather than bundled with the app.
    await Isar.initializeIsarCore(download: true);
    databaseDirectory = await Directory.systemTemp.createTemp('docscanly_db_');
    isar = await Isar.open(
      [
        DocumentEntitySchema,
        FolderEntitySchema,
        PageEntitySchema,
        TrashEntitySchema,
      ],
      directory: databaseDirectory.path,
      name: 'doc_scanly_composition_test',
      inspector: false,
    );
  });

  setUp(() async {
    cacheDirectory = await Directory.systemTemp.createTemp('docscanly_cache_');
    documentsDirectory = await Directory.systemTemp.createTemp(
      'docscanly_doc_',
    );
    derivedDirectory = await Directory.systemTemp.createTemp('docscanly_der_');
  });

  /// Boots the application with every platform edge substituted.
  ///
  /// Mirrors what the end-to-end harness does, at the one level a host test can
  /// reach: no plugin is touched, so anything this returns was built from the
  /// arguments and nothing else.
  ///
  /// Built inside [WidgetTester.runAsync] because booting does real work —
  /// creating the library folder, opening the store, reading the settings. A
  /// `testWidgets` body runs in a fake-async zone where real I/O futures never
  /// complete, so building there would hang rather than fail.
  Future<Widget> boot(
    WidgetTester tester, {
    AppDependencies? dependencies,
    PublicFileStore? publicStore,
    DeviceAuthenticator? authenticator,
    PdfRenderer? renderer,
    ICloudPlatformApi? iCloudPlatform,
    bool? isIOS,
    String initialLocation = '/',
    bool cloudChoosesStore = false,
  }) async {
    return (await tester.runAsync(
      () => buildDocScanly(
        dependencies: dependencies ?? buildFakeAppDependencies(),
        cacheDirectory: cacheDirectory,
        documentsDirectory: documentsDirectory,
        // An iOS cloud test lets the composition root choose the authority.
        publicStore: cloudChoosesStore
            ? null
            : publicStore ?? FilesystemPublicFileStore(documentsDirectory),
        libraryOverride: LibraryOverride(
          isar: isar,
          documentsDirectory: derivedDirectory,
        ),
        scanner: FakeScannerRepository(directory: cacheDirectory),
        authenticator: authenticator ?? FakeDeviceAuthenticator(),
        pdfRenderer: renderer ?? FakePdfRenderer(),
        sharedContent: _SilentSharedContentSource(),
        iCloudPlatform: iCloudPlatform,
        isIOS: isIOS,
        initialLocation: initialLocation,
      ),
    ))!;
  }

  /// Pumps a bounded number of frames.
  ///
  /// Not `pumpAndSettle`: the booted app does real work — reading the library,
  /// rendering thumbnails — which never completes inside a `testWidgets`
  /// fake-async zone, so a loading indicator spins forever and an unbounded
  /// settle times out. A fixed number of frames is enough for the router to
  /// resolve its redirect, which is what these tests assert on.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    // Lets the real work the screens started — the library queries in
    // particular — actually run. Without this the database still has a query in
    // flight when the test ends, and closing it in teardown blocks forever.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  void compositionTestWidgets(
    String description,
    Future<void> Function(WidgetTester tester) body,
  ) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        // Run cleanup while the widget-test zone is still active. Unmounting
        // stops reconciliation from starting a fresh query; the real-async
        // turn lets the last query finish before Isar is closed and deleted.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        for (final directory in [
          cacheDirectory,
          documentsDirectory,
          derivedDirectory,
        ]) {
          if (directory.existsSync()) directory.deleteSync(recursive: true);
        }
      }
    });
  }

  group('buildDocScanly', () {
    compositionTestWidgets(
      'builds the same tree main.dart used to build inline',
      (tester) async {
        await tester.pumpWidget(await boot(tester));
        await settle(tester);

        // The order matters and is the whole point of the wrapping: the lock
        // observer is outside the app so a re-lock happens on whatever route the
        // user was on, and reconciliation is inside it.
        final observer = find.byType(AppLockObserver);
        final reconciler = find.byType(LibraryReconciler);
        final app = find.byType(DocScanlyApp);

        expect(observer, findsOneWidget);
        expect(
          find.descendant(of: observer, matching: reconciler),
          findsOneWidget,
        );
        expect(find.descendant(of: reconciler, matching: app), findsOneWidget);
      },
    );

    compositionTestWidgets('keys the three app-wide wrappers', (tester) async {
      final dependencies = buildFakeAppDependencies();
      await dependencies.preferences.writeBool(
        PreferenceKeys.onboardingComplete,
        true,
      );

      await tester.pumpWidget(await boot(tester, dependencies: dependencies));
      await settle(tester);

      // None of the three renders anything of its own, so a flow can only
      // assert they are mounted by key. The watcher is inside Home, which is
      // why onboarding has to be complete for this to find it.
      expect(find.byKey(SecurityKeys.appLockObserver), findsOneWidget);
      expect(find.byKey(LibraryKeys.libraryReconciler), findsOneWidget);
      expect(find.byKey(ImportKeys.sharedContentWatcher), findsOneWidget);
    });

    compositionTestWidgets('the tab bar follows the open folder', (
      tester,
    ) async {
      final dependencies = buildFakeAppDependencies();
      await dependencies.preferences.writeBool(
        PreferenceKeys.onboardingComplete,
        true,
      );
      Directory(
        '${documentsDirectory.path}/DocScanly/Receipts',
      ).createSync(recursive: true);

      await tester.pumpWidget(await boot(tester, dependencies: dependencies));
      final folder = find.byKey(DashboardKeys.folderTile('Receipts'));
      for (var turn = 0; turn < 20 && folder.evaluate().isEmpty; turn++) {
        await settle(tester);
      }

      await tester.tap(folder);
      for (var turn = 0; turn < 20 && folder.evaluate().isNotEmpty; turn++) {
        await settle(tester);
      }

      // Settings and back keeps the open folder.
      await tester.tap(find.byKey(ShellKeys.settingsTab));
      await settle(tester);
      await tester.tap(find.byKey(ShellKeys.dashboardTab));
      await settle(tester);
      expect(folder, findsNothing);

      // Tapping Dashboard while on it returns to the root.
      await tester.tap(find.byKey(ShellKeys.dashboardTab));
      for (var turn = 0; turn < 20 && folder.evaluate().isEmpty; turn++) {
        await settle(tester);
      }
      expect(folder, findsOneWidget);

      await tester.tap(folder);
      for (var turn = 0; turn < 20 && folder.evaluate().isNotEmpty; turn++) {
        await settle(tester);
      }
      await tester.tap(find.byKey(ShellKeys.createTab));
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));

      final flow = tester.widget<CreationFlow>(find.byType(CreationFlow));
      expect(flow.folders, ['Receipts']);
    });

    compositionTestWidgets(
      'hands the supplied dependencies to the root widget',
      (tester) async {
        final dependencies = buildFakeAppDependencies();

        await tester.pumpWidget(await boot(tester, dependencies: dependencies));
        await settle(tester);

        final app = tester.widget<DocScanlyApp>(find.byType(DocScanlyApp));
        expect(app.dependencies, same(dependencies));
      },
    );

    compositionTestWidgets(
      'initialises the supplied public store rather than its own',
      (tester) async {
        final store = _CountingPublicFileStore(
          FilesystemPublicFileStore(documentsDirectory),
        );

        await tester.pumpWidget(await boot(tester, publicStore: store));
        await settle(tester);

        expect(store.initialiseCount, 1);
      },
    );

    compositionTestWidgets(
      'Android never invokes or exposes the iCloud platform edge',
      (tester) async {
        final cloud = ScriptedICloudPlatform();
        addTearDown(cloud.dispose);

        await tester.pumpWidget(
          await boot(tester, iCloudPlatform: cloud, isIOS: false),
        );
        await settle(tester);

        expect(cloud.operationRequests, 0);
        expect(find.text('Storage location'), findsNothing);
      },
    );

    group('on iOS the storage decision', () {
      late Directory cloudRoot;
      late ScriptedICloudPlatform cloud;
      late AppDependencies dependencies;

      setUp(() async {
        cloudRoot = await Directory.systemTemp.createTemp('docscanly_icloud_');
        cloud = ScriptedICloudPlatform(rootPath: cloudRoot.path);
        dependencies = buildFakeAppDependencies();
      });

      tearDown(() async {
        await cloud.dispose();
        if (cloudRoot.existsSync()) cloudRoot.deleteSync(recursive: true);
      });

      Future<Widget> bootIOS(WidgetTester tester) => boot(
        tester,
        dependencies: dependencies,
        iCloudPlatform: cloud,
        isIOS: true,
        cloudChoosesStore: true,
      );

      Future<String?> storedLocation(WidgetTester tester) async =>
          (await tester.runAsync(
            () => dependencies.preferences.readString(
              PreferenceKeys.libraryStorageLocation,
            ),
          ))!.valueOrNull;

      /// Lets real file I/O started by a startup screen finish, then pumps.
      ///
      /// Each turn lets one hop of real I/O land. The move needs about twenty,
      /// so the count leaves room for a slow or busy machine rather than
      /// passing only when every hop finishes inside its 20 ms.
      Future<void> drain(WidgetTester tester) async {
        for (var turn = 0; turn < 50; turn++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
      }

      Future<void> seedDeviceDocument(WidgetTester tester) async {
        await tester.runAsync(() async {
          final device = FilesystemPublicFileStore(documentsDirectory);
          await device.initialise();
          final source = File('${cacheDirectory.path}/seed.pdf')
            ..writeAsStringSync('%PDF-1.7 seed');
          await device.writeFile(LibraryPath.parse('Seed.pdf'), source.path);
        });
      }

      compositionTestWidgets('a fresh install composes on iCloud', (
        tester,
      ) async {
        await tester.pumpWidget(await bootIOS(tester));
        await settle(tester);

        expect(find.byType(DocScanlyApp), findsOneWidget);
        expect(await storedLocation(tester), 'icloud');
        expect(cloud.marker, isNotNull);
      });

      compositionTestWidgets('a signed-out install composes on the device', (
        tester,
      ) async {
        cloud.availabilityValue = 'signedOut';

        await tester.pumpWidget(await bootIOS(tester));
        await settle(tester);

        expect(find.byType(DocScanlyApp), findsOneWidget);
        expect(await storedLocation(tester), 'local');
        expect(cloud.marker, isNull);
      });

      compositionTestWidgets(
        'device documents pass through the migration gate first',
        (tester) async {
          await seedDeviceDocument(tester);

          await tester.pumpWidget(await bootIOS(tester));
          await tester.pump();
          expect(find.byType(CloudMigrationGateApp), findsOneWidget);
          expect(find.byType(DocScanlyApp), findsNothing);

          await drain(tester);
          expect(find.byKey(CloudStorageKeys.migrationDone), findsOneWidget);
          expect(await storedLocation(tester), 'icloud');
          expect(File('${cloudRoot.path}/Seed.pdf').existsSync(), isTrue);

          await tester.ensureVisible(
            find.byKey(CloudStorageKeys.migrationContinue),
          );
          await tester.tap(find.byKey(CloudStorageKeys.migrationContinue));
          await drain(tester);

          expect(find.byType(DocScanlyApp), findsOneWidget);
        },
      );

      // PR #13 review: a document the retired folder could not hand over was
      // moved into the device library by the next start, after an empty
      // device library had already let iCloud become the authority.
      compositionTestWidgets(
        'a document stuck in the retired folder keeps the device until it '
        'has moved, and is then taken to iCloud',
        (tester) async {
          final stuck = File(
            '${documentsDirectory.path}/'
            '${LegacyPublicLibraryMigration.legacyLibraryName}/Old.pdf',
          );
          await tester.runAsync(() async {
            stuck
              ..createSync(recursive: true)
              ..writeAsStringSync('%PDF-1.7 old');
            await Process.run('chmod', ['000', stuck.path]);
          });
          addTearDown(() {
            if (stuck.existsSync()) {
              Process.runSync('chmod', ['600', stuck.path]);
            }
          });

          await tester.pumpWidget(await bootIOS(tester));
          await settle(tester);

          expect(find.byType(DocScanlyApp), findsOneWidget);
          expect(await storedLocation(tester), 'local');
          expect(cloud.marker, isNull);
          expect(stuck.existsSync(), isTrue);

          // The next start, when the document can be read again.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await tester.runAsync(() async {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            await Process.run('chmod', ['600', stuck.path]);
          });

          await tester.pumpWidget(await bootIOS(tester));
          await tester.pump();
          expect(find.byType(CloudMigrationGateApp), findsOneWidget);

          await drain(tester);
          expect(find.byKey(CloudStorageKeys.migrationDone), findsOneWidget);
          expect(await storedLocation(tester), 'icloud');
          expect(
            File('${cloudRoot.path}/Old.pdf').readAsStringSync(),
            '%PDF-1.7 old',
          );
        },
      );

      // PR #2 review: a failed availability check showed the unavailable
      // screen without the confirmed device escape.
      compositionTestWidgets(
        'a failed iCloud check still offers the device escape',
        (tester) async {
          await dependencies.preferences.writeString(
            PreferenceKeys.libraryStorageLocation,
            'icloud',
          );
          cloud = _FailingAvailabilityPlatform(rootPath: cloudRoot.path);

          await tester.pumpWidget(await bootIOS(tester));
          await tester.pump();

          expect(find.byType(CloudLibraryUnavailableApp), findsOneWidget);
          expect(find.byKey(CloudStorageKeys.useDevice), findsOneWidget);

          await tester.tap(find.byKey(CloudStorageKeys.useDevice));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(CloudStorageKeys.useDeviceConfirm));
          await drain(tester);

          expect(await storedLocation(tester), 'local');
          expect(find.byType(DocScanlyApp), findsOneWidget);
        },
      );

      // PR #2 review: a failed adoption was ignored and the app silently
      // recomposed onto the same unavailable library.
      compositionTestWidgets(
        'a device escape that cannot be saved explains itself',
        (tester) async {
          final failing = _LocationWriteFailingStore();
          await failing.writeString(
            PreferenceKeys.libraryStorageLocation,
            'icloud',
          );
          dependencies = buildFakeAppDependencies(preferences: failing);
          cloud.availabilityValue = 'disabled';

          await tester.pumpWidget(await bootIOS(tester));
          await tester.pump();
          failing.failLocationWrites = true;

          await tester.tap(find.byKey(CloudStorageKeys.useDevice));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(CloudStorageKeys.useDeviceConfirm));
          await drain(tester);

          expect(find.byKey(CloudStorageKeys.unavailable), findsOneWidget);
          expect(find.byKey(CloudStorageKeys.useDeviceFailed), findsOneWidget);
          // The escape remains, so the user can try again.
          expect(find.byKey(CloudStorageKeys.useDevice), findsOneWidget);
          expect(await storedLocation(tester), 'icloud');
        },
      );

      compositionTestWidgets(
        'an unreachable iCloud library offers retry and the device escape',
        (tester) async {
          await dependencies.preferences.writeString(
            PreferenceKeys.libraryStorageLocation,
            'icloud',
          );
          cloud.availabilityValue = 'disabled';

          await tester.pumpWidget(await bootIOS(tester));
          await tester.pump();

          expect(find.byType(CloudLibraryUnavailableApp), findsOneWidget);
          expect(find.byKey(CloudStorageKeys.retry), findsOneWidget);

          // Dismissing keeps the iCloud authority.
          await tester.tap(find.byKey(CloudStorageKeys.useDevice));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          expect(await storedLocation(tester), 'icloud');
          expect(find.byType(CloudLibraryUnavailableApp), findsOneWidget);

          await tester.tap(find.byKey(CloudStorageKeys.useDevice));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(CloudStorageKeys.useDeviceConfirm));
          await drain(tester);

          expect(await storedLocation(tester), 'local');
          expect(find.byType(DocScanlyApp), findsOneWidget);
        },
      );
    });

    compositionTestWidgets(
      'lands on onboarding when the flag has never been written',
      (tester) async {
        await tester.pumpWidget(await boot(tester));
        await settle(tester);

        // The default first-launch state: `RouteGuard` redirects home →
        // onboarding, which is the chain the first-launch flow depends on.
        expect(find.byType(OnboardingScreen), findsOneWidget);
      },
    );

    compositionTestWidgets(
      'lands on the dashboard once onboarding is complete',
      (tester) async {
        final dependencies = buildFakeAppDependencies();
        await dependencies.preferences.writeBool(
          PreferenceKeys.onboardingComplete,
          true,
        );

        await tester.pumpWidget(await boot(tester, dependencies: dependencies));
        await settle(tester);

        expect(find.byType(DashboardScreen), findsOneWidget);
      },
    );

    compositionTestWidgets(
      'honours the supplied authenticator on the unlock screen',
      (tester) async {
        final dependencies = buildFakeAppDependencies();
        await dependencies.preferences.writeBool(
          PreferenceKeys.onboardingComplete,
          true,
        );
        await dependencies.secureStorage.write(
          SecureStorageKeys.appLockEnabled,
          'true',
        );
        // Rejecting keeps the app on the unlock screen. A succeeding fake lets
        // the screen's automatic prompt unlock and redirect to the dashboard
        // within the frames `settle` pumps, which go_router 18 does sooner.
        final authenticator = FakeDeviceAuthenticator(
          outcome: AuthOutcome.rejected,
        );

        await tester.pumpWidget(
          await boot(
            tester,
            dependencies: dependencies,
            authenticator: authenticator,
          ),
        );
        await settle(tester);

        // An enabled lock covers everything else, so reaching this screen at
        // all proves the lock gate was read before the first frame — and the
        // screen is driven by the authenticator passed in, not by the real
        // biometric prompt, which no host test could answer.
        expect(find.byType(UnlockScreen), findsOneWidget);
        expect(authenticator.prompts, isNotEmpty);

        // Nothing of the library was built behind it, painted or not.
        expect(find.byType(DashboardScreen, skipOffstage: false), findsNothing);
      },
    );

    compositionTestWidgets(
      'a re-lock in the middle of something returns to the same screen',
      (tester) async {
        final dependencies = buildFakeAppDependencies();
        await dependencies.preferences.writeBool(
          PreferenceKeys.onboardingComplete,
          true,
        );
        await dependencies.secureStorage.write(
          SecureStorageKeys.appLockEnabled,
          'true',
        );
        final authenticator = FakeDeviceAuthenticator();

        await tester.pumpWidget(
          await boot(
            tester,
            dependencies: dependencies,
            authenticator: authenticator,
            initialLocation: '/documents',
          ),
        );
        await settle(tester);

        // The automatic prompt succeeded, and what opened is the screen that
        // was asked for rather than Home: the lock stood in front of the
        // destination instead of replacing it.
        expect(authenticator.prompts, hasLength(1));
        expect(find.byType(DocumentListScreen), findsOneWidget);
        final before = tester.element(find.byType(DocumentListScreen));

        // The phone goes into a pocket. Rejecting from here on, so the lock
        // screen stays up long enough to be looked at.
        authenticator.outcome = AuthOutcome.rejected;
        tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
          ..handleAppLifecycleStateChanged(AppLifecycleState.paused)
          ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await settle(tester);

        expect(find.byType(UnlockScreen), findsOneWidget);
        expect(find.byType(DocumentListScreen), findsNothing);
        // Prompted again on return, once.
        expect(authenticator.prompts, hasLength(2));

        authenticator.outcome = AuthOutcome.succeeded;
        await tester.tap(find.byKey(SecurityKeys.unlockRetryButton));
        await settle(tester);

        // The very same screen, not a fresh one built by navigating again.
        expect(find.byType(UnlockScreen), findsNothing);
        expect(tester.element(find.byType(DocumentListScreen)), same(before));
      },
    );

    compositionTestWidgets(
      'tells the host whether the lock is on before the first frame',
      (tester) async {
        // Only the host can keep the open document out of the app switcher,
        // and it covers the window only once it has been told to.
        const channel = MethodChannel('com.bruxkey.docscanly/app_lock');
        final calls = <MethodCall>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );

        final dependencies = buildFakeAppDependencies();
        await dependencies.secureStorage.write(
          SecureStorageKeys.appLockEnabled,
          'true',
        );

        final app = await boot(
          tester,
          dependencies: dependencies,
          authenticator: FakeDeviceAuthenticator(outcome: AuthOutcome.rejected),
        );

        expect(calls, hasLength(1));
        expect(calls.single.method, 'setLockEnabled');
        expect(calls.single.arguments, {'enabled': true});

        await tester.pumpWidget(app);
        await settle(tester);
      },
    );

    compositionTestWidgets('starts at the requested initial location', (
      tester,
    ) async {
      final dependencies = buildFakeAppDependencies();
      await dependencies.preferences.writeBool(
        PreferenceKeys.onboardingComplete,
        true,
      );

      await tester.pumpWidget(
        await boot(
          tester,
          dependencies: dependencies,
          initialLocation: '/documents',
        ),
      );
      await settle(tester);

      // Proves the parameter reaches GoRouter: the guard lets it through once
      // onboarding is complete, so the app opens on the document list rather
      // than on Home.
      expect(find.byType(DocumentListScreen), findsOneWidget);
    });
  });
}

/// Counts [initialise] calls, delegating everything else.
///
/// The composition root must initialise the store it was handed exactly once,
/// before anything reads a document. A test that only checked the app booted
/// would pass against a root that built its own store and left this one
/// untouched.
class _CountingPublicFileStore implements PublicFileStore {
  _CountingPublicFileStore(this._inner);

  final PublicFileStore _inner;

  /// How many times [initialise] was called.
  int initialiseCount = 0;

  @override
  Future<Result<void>> initialise() {
    initialiseCount++;
    return _inner.initialise();
  }

  @override
  Future<Result<List<PublicEntry>>> list(List<String> folders) =>
      _inner.list(folders);

  @override
  Future<Result<List<PublicEntry>>> listRecursive(List<String> folders) =>
      _inner.listRecursive(folders);

  @override
  Future<Result<PublicTreeInventory>> inventory({
    LibraryPath? file,
    List<String>? folder,
  }) => _inner.inventory(file: file, folder: folder);

  @override
  Future<Result<void>> moveFileToTrash(String trashId, LibraryPath path) =>
      _inner.moveFileToTrash(trashId, path);

  @override
  Future<Result<void>> moveFolderToTrash(
    String trashId,
    List<String> folders,
  ) => _inner.moveFolderToTrash(trashId, folders);

  @override
  Future<Result<void>> restoreFileFromTrash(
    String trashId,
    String originalName,
    LibraryPath destination,
  ) => _inner.restoreFileFromTrash(trashId, originalName, destination);

  @override
  Future<Result<void>> restoreFolderFromTrash(
    String trashId,
    String originalName,
    List<String> destinationFolders,
  ) => _inner.restoreFolderFromTrash(trashId, originalName, destinationFolders);

  @override
  Future<Result<void>> purgeTrashPayload(String trashId) =>
      _inner.purgeTrashPayload(trashId);

  @override
  Future<Result<bool>> trashPayloadExists(String trashId) =>
      _inner.trashPayloadExists(trashId);

  @override
  Future<Result<void>> createFolder(List<String> folders) =>
      _inner.createFolder(folders);

  @override
  Future<Result<void>> deleteFolder(List<String> folders) =>
      _inner.deleteFolder(folders);

  @override
  Future<Result<void>> renameFolder(List<String> folders, String newName) =>
      _inner.renameFolder(folders, newName);

  @override
  Future<Result<void>> moveFolder(List<String> from, List<String> toParent) =>
      _inner.moveFolder(from, toParent);

  @override
  Future<Result<String>> writeFile(LibraryPath path, String sourcePath) =>
      _inner.writeFile(path, sourcePath);

  @override
  Future<Result<CreatedFile>> createFile(LibraryPath path, String sourcePath) =>
      _inner.createFile(path, sourcePath);

  @override
  Future<Result<void>> deleteCreated(CreatedFile created) =>
      _inner.deleteCreated(created);

  @override
  Future<Result<String>> materialise(LibraryPath path) =>
      _inner.materialise(path);

  @override
  Future<Result<void>> releaseMaterialised(LibraryPath path) =>
      _inner.releaseMaterialised(path);

  @override
  Future<Result<void>> rename(LibraryPath from, LibraryPath to) =>
      _inner.rename(from, to);

  @override
  Future<Result<void>> delete(LibraryPath path) => _inner.delete(path);

  @override
  Future<Result<bool>> exists(LibraryPath path) => _inner.exists(path);

  @override
  Future<Result<int>> totalBytes() => _inner.totalBytes();
}

/// A shared-content channel that never delivers anything.
///
/// Production listens to a platform channel here. A host test has none, and a
/// source that emitted would make every boot's outcome depend on what it chose
/// to emit — which is exactly the nondeterminism the fakes exist to remove.
class _SilentSharedContentSource implements SharedContentSource {
  @override
  Future<Result<List<String>>> pending() async =>
      const Result<List<String>>.success([]);

  @override
  Stream<List<String>> get incoming => const Stream<List<String>>.empty();

  @override
  Future<void> dispose() async {}
}

/// An iCloud edge whose availability check fails in transport, as a broken
/// platform channel would, rather than reporting a status.
class _FailingAvailabilityPlatform extends ScriptedICloudPlatform {
  _FailingAvailabilityPlatform({required super.rootPath});

  @override
  Future<String> availability() async =>
      throw PlatformException(code: 'channel', message: 'no answer');
}

/// Preferences whose library-location writes fail once [failLocationWrites]
/// is set — a full disk at the moment the user confirms the device escape.
class _LocationWriteFailingStore extends InMemoryPreferenceStore {
  var failLocationWrites = false;

  @override
  Future<Result<void>> writeString(String key, String value) async {
    if (failLocationWrites && key == PreferenceKeys.libraryStorageLocation) {
      return const Result<void>.failure(Failure.storage());
    }
    return super.writeString(key, value);
  }
}
