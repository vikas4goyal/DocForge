/// Tier 2 — adding pages to a creation session, through the real flow.
///
/// What is pinned here is wiring that no use-case test can see: what the flow
/// does with the pages the camera hands it, and whether a failure to add a
/// page reaches the user or is swallowed between two layers that each assumed
/// the other would say something.
library;

import 'dart:io';

import 'package:doc_scanly/app/creation_module.dart';
import 'package:doc_scanly/app/scanning_module.dart';
import 'package:doc_scanly/core/contracts/models/camera_resolution.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/contracts/models/page_draft.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/permissions/permission_service.dart';
import 'package:doc_scanly/core/storage/capture_staging.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_creation/application/usecases/add_page.dart';
import 'package:doc_scanly/features/document_creation/application/usecases/render_page.dart';
import 'package:doc_scanly/features/document_creation/presentation/creation_keys.dart';
import 'package:doc_scanly/features/document_scanning/domain/scan_session.dart';
import 'package:doc_scanly/features/document_scanning/infrastructure/camera_scanner_repository.dart';
import 'package:doc_scanly/features/document_scanning/presentation/scan_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

CapturedPage captured(String name) => CapturedPage(
  id: PageId(name),
  imagePath: '/scan/$name.jpg',
  quad: PageQuad.full,
);

void main() {
  group('stageCapturedPages', () {
    test('stages every page, in the order they were shot', () async {
      final asked = <String>[];

      final staged = await stageCapturedPages(
        [captured('one'), captured('two'), captured('three')],
        stage: (path) async {
          asked.add(path);
          return Result<PageDraft>.success(
            PageDraft(
              id: PageId('staged-${asked.length}'),
              originalImagePath: path,
            ),
          );
        },
      );

      // A batch used to come back as its last page alone.
      expect(asked, ['/scan/one.jpg', '/scan/two.jpg', '/scan/three.jpg']);
      expect(
        staged.pages.map((page) => page.originalImagePath).toList(),
        asked,
      );
      expect(staged.failure, isNull);
    });

    test('one page that cannot be staged does not cost the others', () async {
      final staged = await stageCapturedPages(
        [captured('one'), captured('two'), captured('three')],
        stage: (path) async => path.contains('two')
            ? const Result<PageDraft>.failure(Failure.storageFull())
            : Result<PageDraft>.success(
                PageDraft(id: PageId(path), originalImagePath: path),
              ),
      );

      expect(staged.pages, hasLength(2));
      // Handed back so the flow can say why a page is missing.
      expect(staged.failure, isA<StorageFullFailure>());
    });

    test('reports the first failure when nothing could be staged', () async {
      final staged = await stageCapturedPages(
        [captured('one'), captured('two')],
        stage: (path) async => path.contains('one')
            ? const Result<PageDraft>.failure(Failure.storageFull())
            : const Result<PageDraft>.failure(Failure.notFound()),
      );

      expect(staged.pages, isEmpty);
      expect(staged.failure, isA<StorageFullFailure>());
    });
  });

  group('addPageFailureMessage', () {
    test('says what went wrong', () {
      expect(
        addPageFailureMessage(const Failure.storageFull()),
        const Failure.storageFull().presentation.message,
      );
    });

    test('is silent for a cancellation', () {
      // Backing out of the camera or the picker is not news to the user.
      expect(addPageFailureMessage(const Failure.cancelled()), isNull);
    });
  });

  group('CreationFlow', () {
    late Directory cache;
    late FakePermissionService permissions;
    late Result<List<String>> picked;

    setUp(() {
      cache = Directory.systemTemp.createTempSync('docscanly_creation_flow_');
      permissions = FakePermissionService();
      picked = const Result<List<String>>.success([]);
    });

    tearDown(() {
      if (cache.existsSync()) cache.deleteSync(recursive: true);
    });

    /// The files the creation session has staged, across every session.
    List<File> stagedOriginals() {
      final root = CaptureStaging(cache).root;
      if (!root.existsSync()) return const [];
      return root.listSync(recursive: true).whereType<File>().toList();
    }

    CreationModule module(
      FakeScannerRepository scanner, {
      PagePixelWriter? render,
    }) {
      final staging = CaptureStaging(cache);
      final renderPage = RenderPage(
        cacheDirectory: cache,
        sizeOf: (path) async => const Result<({int width, int height})>.success(
          (width: 1000, height: 800),
        ),
        render:
            render ??
            (plan, {required destinationPath, transform, scope}) async =>
                const Result<void>.success(null),
      );
      final stagePage = StagePageImage(
        staging,
        SequentialIdGenerator(prefix: 'page'),
      );

      return CreationModule(
        staging: staging,
        renderPage: renderPage,
        stagePage: stagePage,
        addFromGallery: AddPagesFromGallery(() async => picked, stagePage),
        discardSession: DiscardCreationSession(staging),
        scanning: buildScanningModule(
          directory: cache,
          permissions: permissions,
          ids: SequentialIdGenerator(prefix: 'capture'),
          renderPage: renderPage,
          scanner: scanner,
        ),
        save:
            (
              pages, {
              required title,
              required folders,
              password,
              folderId,
            }) async => const Result<Document>.failure(Failure.unexpected()),
        suggestName: () async => 'Scan',
        store: InMemoryPublicFileStore(),
        resolveFolderId: (folders) async => null,
        desiredCameraResolution: () =>
            const DesiredCameraResolution.fullResolution(),
      );
    }

    Future<void> pumpFlow(
      WidgetTester tester,
      FakeScannerRepository scanner,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CreationFlow(
            module: module(scanner),
            onExit: () {},
            onSaved: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// Bounded pumps: the camera and the editors keep a spinner turning, which
    /// pumpAndSettle would wait on for ever.
    Future<void> pumpFrames(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// Lets real file work finish. A widget test runs on a fake clock, where a
    /// rename or a delete never completes unless real time is allowed to pass.
    Future<void> pumpUntil(
      WidgetTester tester,
      bool Function() done, {
      required String what,
    }) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(done(), isTrue, reason: 'never happened: $what');
    }

    Future<void> openCamera(WidgetTester tester) async {
      await tester.tap(find.byKey(CreationKeys.addPageButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CreationKeys.addFromCamera));
      await pumpFrames(tester);
      expect(find.byKey(ScanKeys.shutterButton), findsOneWidget);
    }

    testWidgets('a batch brings back every page it captured', (tester) async {
      final scanDirectory = Directory(
        '${cache.path}/${LocalScanStagingArea.directoryName}',
      )..createSync(recursive: true);
      final scanner = FakeScannerRepository(
        directory: scanDirectory,
        ids: SequentialIdGenerator(prefix: 'capture'),
      );
      await pumpFlow(tester, scanner);
      await openCamera(tester);

      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await pumpFrames(tester);
      for (var shot = 1; shot <= 3; shot++) {
        await tester.tap(find.byKey(ScanKeys.shutterButton));
        await pumpUntil(
          tester,
          () =>
              scanner.captures.length == shot &&
              find.text('$shot').evaluate().isNotEmpty,
          what: 'capture $shot',
        );
      }

      await tester.tap(find.byKey(ScanKeys.doneButton));
      await pumpUntil(
        tester,
        () => find.byKey(ScanKeys.cropScreen).evaluate().isNotEmpty,
        what: 'the first page opening in the crop editor',
      );

      // All three are now the session's, moved out of the camera's staging
      // area. Only the last one used to be; the other two were left behind.
      expect(stagedOriginals(), hasLength(3));
      expect(scanDirectory.listSync().whereType<File>(), isEmpty);
    });

    testWidgets('cancelling the camera brings back nothing, and says nothing', (
      tester,
    ) async {
      final scanDirectory = Directory(
        '${cache.path}/${LocalScanStagingArea.directoryName}',
      )..createSync(recursive: true);
      final scanner = FakeScannerRepository(
        directory: scanDirectory,
        ids: SequentialIdGenerator(prefix: 'capture'),
      );
      await pumpFlow(tester, scanner);
      await openCamera(tester);

      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await pumpFrames(tester);
      for (var shot = 1; shot <= 2; shot++) {
        await tester.tap(find.byKey(ScanKeys.shutterButton));
        await pumpUntil(
          tester,
          () =>
              scanner.captures.length == shot &&
              find.text('$shot').evaluate().isNotEmpty,
          what: 'capture $shot',
        );
      }

      await tester.tap(find.byKey(ScanKeys.captureCancelButton));
      await pumpUntil(
        tester,
        () => find.byKey(ScanKeys.cameraScreen).evaluate().isEmpty,
        what: 'the camera closing',
      );
      await pumpFrames(tester);

      // Cancelling deleted the captures. Staging them anyway would have
      // reported two images "no longer exist" for a scan the user threw away.
      expect(find.byKey(ScanKeys.cropScreen), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(stagedOriginals(), isEmpty);
      expect(find.byKey(CreationKeys.pageTableScreen), findsOneWidget);
    });

    testWidgets('a capture that cannot be staged is reported', (tester) async {
      // No directory: the fake reports a path it never wrote, so staging finds
      // nothing to move — what a full disk or a reclaimed cache looks like.
      final scanner = FakeScannerRepository(
        ids: SequentialIdGenerator(prefix: 'capture'),
      );
      await pumpFlow(tester, scanner);
      await openCamera(tester);

      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await pumpFrames(tester);

      // No page appeared. Without a message that is all the user would know.
      expect(
        find.text(const Failure.notFound().presentation.message),
        findsOneWidget,
      );
      expect(find.byKey(ScanKeys.cropScreen), findsNothing);
      expect(find.byKey(CreationKeys.pageTableScreen), findsOneWidget);
    });

    testWidgets('refused photo access is reported, with the way to Settings', (
      tester,
    ) async {
      picked = const Result<List<String>>.failure(
        Failure.permission(
          kind: PermissionKind.photos,
          permanentlyDenied: true,
        ),
      );
      await pumpFlow(
        tester,
        FakeScannerRepository(ids: SequentialIdGenerator(prefix: 'capture')),
      );

      await tester.tap(find.byKey(CreationKeys.addPageButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CreationKeys.addFromGallery));
      await pumpFrames(tester);

      expect(
        find.text(
          const Failure.permission(
            kind: PermissionKind.photos,
            permanentlyDenied: true,
          ).presentation.message,
        ),
        findsOneWidget,
      );

      await tester.tap(find.widgetWithText(SnackBarAction, 'Open settings'));
      await tester.pump();
      expect(permissions.openSettingsCallCount, 1);
    });

    testWidgets('picked images that cannot be kept are reported', (
      tester,
    ) async {
      // The picker succeeded; the copy into the session is what failed.
      picked = Result<List<String>>.success(['${cache.path}/gone.jpg']);
      await pumpFlow(
        tester,
        FakeScannerRepository(ids: SequentialIdGenerator(prefix: 'capture')),
      );

      await tester.tap(find.byKey(CreationKeys.addPageButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CreationKeys.addFromGallery));
      await pumpFrames(tester);

      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.text(const Failure.notFound().presentation.message),
        findsOneWidget,
      );
    });

    group('row previews', () {
      // Enhanced, so the row's picture is a render rather than the original.
      const imported = PageDraft(
        id: PageId('imported'),
        originalImagePath: '/import/imported.jpg',
        enhancement: EnhancementSettings(filter: EnhancementFilter.grayscale),
      );

      Widget flow(CreationModule module) => MaterialApp(
        theme: AppTheme.light,
        home: CreationFlow(
          module: module,
          initialPages: const [imported],
          onExit: () {},
          onSaved: (_) {},
        ),
      );

      testWidgets('a preview another session discarded is rendered again', (
        tester,
      ) async {
        final rendered = <String>[];
        final creation = module(
          FakeScannerRepository(ids: SequentialIdGenerator(prefix: 'capture')),
          render: (plan, {required destinationPath, transform, scope}) async {
            // Written synchronously: on a widget test's clock an awaited
            // write never finishes.
            File(destinationPath).writeAsStringSync('rendered');
            rendered.add(destinationPath);
            return const Result<void>.success(null);
          },
        );
        await tester.pumpWidget(flow(creation));
        await pumpFrames(tester);
        expect(rendered, hasLength(1));
        expect(find.byType(Image), findsOneWidget);

        // A second session — a share arriving over this one — ends, and its
        // discard clears the render folder the two of them write to.
        await tester.runAsync(() => creation.discardSession('another-session'));
        expect(File(rendered.single).existsSync(), isFalse);

        await tester.pumpWidget(flow(creation));
        await pumpFrames(tester);

        // The row used to keep the path it remembered, to a file that was no
        // longer there, and never asked for the page again.
        expect(rendered, hasLength(2));
        expect(File(rendered.last).existsSync(), isTrue);
        expect(find.byType(Image), findsOneWidget);
      });

      testWidgets('a render that left no file is not asked for over and over', (
        tester,
      ) async {
        var renders = 0;
        final creation = module(
          FakeScannerRepository(ids: SequentialIdGenerator(prefix: 'capture')),
          render: (plan, {required destinationPath, transform, scope}) async {
            renders++;
            return const Result<void>.success(null);
          },
        );
        await tester.pumpWidget(flow(creation));
        await pumpFrames(tester);
        await tester.pumpWidget(flow(creation));
        // Settles: a path that never had a file behind it is not one a discard
        // took away, and treating it so would render on every frame for ever.
        await tester.pumpAndSettle();

        expect(renders, 1);
      });
    });

    testWidgets('backing out of the picker says nothing', (tester) async {
      picked = const Result<List<String>>.failure(Failure.cancelled());
      await pumpFlow(
        tester,
        FakeScannerRepository(ids: SequentialIdGenerator(prefix: 'capture')),
      );

      await tester.tap(find.byKey(CreationKeys.addPageButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(CreationKeys.addFromGallery));
      await pumpFrames(tester);

      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
