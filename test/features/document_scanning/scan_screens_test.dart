import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/core/contracts/geometry/perspective_transform.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_scanning/application/usecases/scanning_usecases.dart';
import 'package:doc_scanly/features/document_scanning/domain/repositories/scanner_repository.dart';
import 'package:doc_scanly/features/document_scanning/domain/scan_session.dart';
import 'package:doc_scanly/features/document_scanning/infrastructure/camera_scanner_repository.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_cubits.dart';
import 'package:doc_scanly/features/document_scanning/presentation/scan_keys.dart';
import 'package:doc_scanly/features/document_scanning/presentation/screens/page_review_screen.dart';
import 'package:doc_scanly/features/document_scanning/presentation/screens/scan_capture_screen.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A correction job that reports the destination without writing.
String passthroughJob(PageCorrectionRequest request) => request.destinationPath;

/// A crop that is not the full page.
const skewedQuad = PageQuad(
  topLeft: NormalisedPoint(x: 0.1, y: 0.08),
  topRight: NormalisedPoint(x: 0.9, y: 0.14),
  bottomRight: NormalisedPoint(x: 0.87, y: 0.92),
  bottomLeft: NormalisedPoint(x: 0.12, y: 0.86),
);

/// Builds [count] captured pages.
List<CapturedPage> pages(int count) => List.generate(
  count,
  (index) => CapturedPage(
    id: PageId('page-$index'),
    imagePath: '/scan/page-$index.jpg',
    quad: PageQuad.full,
  ),
);

/// A staging area that records clears without touching the filesystem.
///
/// testWidgets runs in a fake-async zone where a real directory delete never
/// completes, so a filesystem-backed staging area would hang the test rather
/// than fail it. The real one is covered in `scanning_usecases_test.dart`.
class _RecordingStagingArea implements ScanStagingArea {
  int clears = 0;

  @override
  Future<Result<Directory>> directory() async =>
      Result<Directory>.success(Directory.systemTemp);

  @override
  Future<Result<void>> clear() async {
    clears++;
    return const Result<void>.success(null);
  }
}

/// Records what each screen callback was asked to do.
class _Recorder {
  int finished = 0;
  int cancelled = 0;
  int settings = 0;
  int importInstead = 0;
  int saved = 0;
  int addPages = 0;
  int exited = 0;
  int? croppedIndex;
  CapturedPage? croppedPage;
  int? enhancedIndex;
  CapturedPage? enhancedPage;
  int? capturedIndex;
  CapturedPage? capturedPage;
}

// The crop screen has its own file, `crop_screen_test.dart`: it applies in
// place over a layered page rather than popping with a corrected capture, and
// the harness this file uses predates that.
void main() {
  late Directory workspace;
  late FakeScannerRepository scanner;
  late _RecordingStagingArea staging;
  late _Recorder recorder;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('docscanly_scan_screens');
    // No directory: the fake then returns synthetic paths and writes nothing.
    // testWidgets runs in a fake-async zone, where a real file write never
    // completes, so a writing fake would hang every pumpAndSettle here. The
    // disk-first rule is exercised against the writing fake in
    // scanning_usecases_test.dart, which is not in that zone.
    scanner = FakeScannerRepository(ids: SequentialIdGenerator(prefix: 'page'));
    staging = _RecordingStagingArea();
    recorder = _Recorder();
  });

  tearDown(() {
    if (workspace.existsSync()) workspace.deleteSync(recursive: true);
  });

  ScanCaptureCubit captureCubit() => ScanCaptureCubit(
    scanner,
    CapturePage(scanner),
    DiscardScanSession(staging, scanner),
  );

  Widget host(Widget child, {Brightness brightness = Brightness.light}) =>
      MaterialApp(
        theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
        home: child,
      );

  Widget captureScreen({
    ScanCaptureCubit? cubit,
    Brightness brightness = Brightness.light,
  }) => host(
    brightness: brightness,
    BlocProvider.value(
      value: cubit ?? captureCubit(),
      child: ScanCaptureScreen(
        // A stand-in for the live preview: a real CameraPreview needs the
        // plugin's controller, which a widget test cannot create.
        previewBuilder: (_) =>
            const ColoredBox(key: Key('fake_preview'), color: Colors.black),
        onFinished: () => recorder.finished++,
        onPageCaptured: (index, page) async {
          recorder.capturedIndex = index;
          recorder.capturedPage = page;
        },
        onCancelled: () => recorder.cancelled++,
        onOpenSettings: () => recorder.settings++,
        onImportInstead: () => recorder.importInstead++,
      ),
    ),
  );

  Widget reviewScreen(List<CapturedPage> initial) => host(
    BlocProvider(
      create: (_) => PageReviewCubit(initial),
      child: PageReviewScreen(
        onSave: () => recorder.saved++,
        onAddPages: () => recorder.addPages++,
        onExit: () => recorder.exited++,
        onCropPage: (index, page) {
          recorder.croppedIndex = index;
          recorder.croppedPage = page;
        },
        onEnhancePage: (index, page) {
          recorder.enhancedIndex = index;
          recorder.enhancedPage = page;
        },
      ),
    ),
  );

  group('ScanCaptureScreen', () {
    testWidgets('shows the preview and the shutter once the camera is ready', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.cameraScreen), findsOneWidget);
      expect(find.byKey(const Key('fake_preview')), findsOneWidget);
      expect(find.byKey(ScanKeys.shutterButton), findsOneWidget);
      expect(scanner.captures, isEmpty);
    });

    testWidgets('the page counter starts at zero and follows captures', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();
      expect(find.text('0'), findsOneWidget);

      // Batch mode keeps the screen up so the counter can be observed rising.
      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();

      expect(find.text('1'), findsOneWidget);
    });

    testWidgets('a captured page is handed straight to the editors', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();

      // Offered while the document is still in front of the user, rather than
      // left to be found again in the review list later.
      expect(recorder.capturedIndex, 0);
      expect(recorder.capturedPage, isNotNull);
    });

    testWidgets('a failed capture opens no editor', (tester) async {
      scanner.captureFailure = const Failure.camera(debugDetail: 'no camera');
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();

      // Opening an editor over a page that never existed would turn a failed
      // shot into a puzzle.
      expect(recorder.capturedPage, isNull);
    });

    testWidgets('batch mode keeps the camera up between captures', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();

      // Two pages, and no move to review: that is exactly what batch mode is.
      expect(find.text('2'), findsOneWidget);
      expect(recorder.finished, 0);
    });

    testWidgets('a single capture moves straight on to review', (tester) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.shutterButton));
      // Bounded pumps rather than pumpAndSettle: releasing the camera leaves an
      // indefinite spinner on screen while the route changes, and pumpAndSettle
      // waits for animations to finish, which that one never does.
      await tester.pump();
      await tester.pump();

      expect(recorder.finished, 1);
    });

    testWidgets('a second tap on cancel leaves once', (tester) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      // The control stays live while the session is being discarded.
      await tester.tap(find.byKey(ScanKeys.captureCancelButton));
      await tester.tap(find.byKey(ScanKeys.captureCancelButton));
      // Bounded: an abandoned session shows the opening spinner, which never
      // settles on a host that does not pop the route.
      await tester.pump();
      await tester.pump();

      // Each exit pops a route. A second one would pop the screen underneath.
      expect(recorder.cancelled, 1);
      expect(staging.clears, 1);
    });

    testWidgets('a second tap on done leaves once', (tester) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.doneButton));
      await tester.tap(find.byKey(ScanKeys.doneButton), warnIfMissed: false);
      await tester.pump();
      await tester.pump();

      expect(recorder.finished, 1);
    });

    testWidgets('done then cancel leaves once, keeping the pages', (
      tester,
    ) async {
      final cubit = captureCubit();
      await tester.pumpWidget(captureScreen(cubit: cubit));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.doneButton));
      await tester.tap(find.byKey(ScanKeys.captureCancelButton));
      await tester.pump();
      await tester.pump();

      // The first exit wins: the user finished, so nothing is discarded.
      expect(recorder.finished, 1);
      expect(recorder.cancelled, 0);
      expect(cubit.pages, hasLength(1));
      expect(staging.clears, 0);
    });

    testWidgets('cancelling while a shot is being taken does not also finish', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();
      scanner.captureGate = Completer<void>();

      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pump();
      await tester.tap(find.byKey(ScanKeys.captureCancelButton));
      await tester.pump();
      scanner.captureGate!.complete();
      await tester.pump();
      await tester.pump();

      // The shot landing after the cancel used to hand its page to the flow
      // and leave a second time.
      expect(recorder.cancelled, 1);
      expect(recorder.finished, 0);
      expect(recorder.capturedPage, isNull);
    });

    testWidgets('done waits for a shot still being taken, and keeps its page', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();
      scanner.captureGate = Completer<void>();

      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pump();
      await tester.tap(find.byKey(ScanKeys.doneButton), warnIfMissed: false);
      await tester.pump();
      scanner.captureGate!.complete();
      await tester.pump();
      await tester.pump();

      // Done used to leave here, and the shot landing afterwards was dropped
      // before the flow ever heard of it: a page the user watched being taken,
      // missing from the document.
      expect(recorder.finished, 0);
      expect(recorder.capturedIndex, 1);

      await tester.tap(find.byKey(ScanKeys.doneButton));
      await tester.pump();
      await tester.pump();

      expect(recorder.finished, 1);
    });

    testWidgets('done in the same frame as the shutter does not leave either', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();
      scanner.captureGate = Completer<void>();

      // No frame in between: the control has not been redrawn as disabled yet.
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.tap(find.byKey(ScanKeys.doneButton));
      await tester.pump();
      scanner.captureGate!.complete();
      await tester.pump();
      await tester.pump();

      expect(recorder.finished, 0);
      expect(recorder.capturedIndex, 1);
    });

    testWidgets('coming back from Settings with access granted opens the '
        'camera', (tester) async {
      scanner.cameraAccessFailure = const Failure.permission(
        kind: PermissionKind.camera,
        permanentlyDenied: true,
      );
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();
      expect(find.byKey(ScanKeys.permissionDeniedView), findsOneWidget);
      // Permanently refused: Settings is the only control on offer.
      expect(find.byKey(ScanKeys.permissionRetryButton), findsNothing);

      scanner.cameraAccessFailure = null;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.permissionDeniedView), findsNothing);
      expect(find.byKey(const Key('fake_preview')), findsOneWidget);
    });

    testWidgets('coming back still refused stays put and does not ask again', (
      tester,
    ) async {
      scanner.cameraAccessFailure = const Failure.permission(
        kind: PermissionKind.camera,
        permanentlyDenied: true,
      );
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();
      final asked = scanner.cameraAccessRequestCount;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.permissionDeniedView), findsOneWidget);
      expect(scanner.cameraAccessRequestCount, asked);
    });

    testWidgets('the done control is disabled until something is captured', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      final button = tester.widget<IconButton>(find.byKey(ScanKeys.doneButton));

      expect(button.onPressed, isNull);
    });

    testWidgets('the torch toggles from the app bar', (tester) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.flashToggle));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.flash_on), findsOneWidget);
    });

    testWidgets('opens the camera straight away, with no custom popup', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      // Guideline 5.1.1(iv): nothing of ours stands between the user and the
      // system permission prompt.
      expect(find.byType(AlertDialog), findsNothing);
      expect(scanner.requestedResolutions, hasLength(1));
      expect(find.byKey(const Key('fake_preview')), findsOneWidget);
    });

    testWidgets('a refused permission shows the permission view', (
      tester,
    ) async {
      scanner.initialiseFailure = const Failure.permission(
        kind: PermissionKind.camera,
      );

      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.permissionDeniedView), findsOneWidget);
      // Still askable, so the retry is what is offered first.
      expect(find.byKey(ScanKeys.permissionRetryButton), findsOneWidget);
    });

    testWidgets('a permanently denied permission offers settings, not a retry', (
      tester,
    ) async {
      scanner.initialiseFailure = const Failure.permission(
        kind: PermissionKind.camera,
        permanentlyDenied: true,
      );

      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      // Re-requesting shows no system prompt once it is permanently denied, so
      // a retry button here would be a control that cannot work.
      expect(find.byKey(ScanKeys.permissionRetryButton), findsNothing);
      expect(find.byKey(ScanKeys.permissionSettingsButton), findsOneWidget);

      await tester.tap(find.byKey(ScanKeys.permissionSettingsButton));
      expect(recorder.settings, 1);
    });

    testWidgets('the permission view says access was not granted', (
      tester,
    ) async {
      scanner.initialiseFailure = const Failure.permission(
        kind: PermissionKind.camera,
        permanentlyDenied: true,
      );

      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      // Not "the camera is unavailable": the camera works, the user said no.
      expect(find.text('Camera permission not granted'), findsOneWidget);
      expect(find.textContaining('turn on Camera'), findsOneWidget);
      expect(find.text('Open settings'), findsOneWidget);
    });

    testWidgets('an unavailable camera offers a retry and the gallery', (
      tester,
    ) async {
      scanner.initialiseFailure = const Failure.camera(inUseByAnotherApp: true);

      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.cameraErrorView), findsOneWidget);

      await tester.tap(find.byKey(ScanKeys.importInsteadButton));
      expect(recorder.importInstead, 1);
    });

    testWidgets('retrying after a camera failure reaches the preview', (
      tester,
    ) async {
      scanner.initialiseFailure = const Failure.camera();
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      scanner.initialiseFailure = null;
      await tester.tap(find.byKey(ScanKeys.cameraRetryButton));
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.cameraErrorView), findsNothing);
      expect(find.byKey(const Key('fake_preview')), findsOneWidget);
    });

    testWidgets('a failed capture keeps the preview and reports it', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();
      scanner.captureFailure = const Failure.storageFull();

      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();

      // The camera still works, so this is a message rather than a screen.
      expect(find.byKey(const Key('fake_preview')), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(recorder.finished, 0);
    });

    testWidgets('cancelling releases the camera and discards the captures', (
      tester,
    ) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.batchModeToggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.shutterButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('scan_cancel_button')));
      await tester.pump();
      await tester.pump();

      expect(recorder.cancelled, 1);
      expect(scanner.isReady, isFalse);
      // The captures are cleared, not merely orphaned: an abandoned scan must
      // not leave full-resolution images on the device.
      expect(staging.clears, 1);
    });

    testWidgets('the camera is released when the screen is disposed', (
      tester,
    ) async {
      final cubit = captureCubit();
      await tester.pumpWidget(captureScreen(cubit: cubit));
      await tester.pumpAndSettle();
      expect(scanner.isReady, isTrue);

      // Replacing the whole tree is what a route pop does to the screen.
      await tester.pumpWidget(host(const SizedBox.shrink()));
      await tester.pumpAndSettle();
      await cubit.close();

      expect(scanner.isReady, isFalse);
      expect(scanner.disposeCount, greaterThanOrEqualTo(1));
    });

    testWidgets('every capture control carries a semantics label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('Capture page'), findsOneWidget);
      expect(find.bySemanticsLabel('Batch mode off'), findsOneWidget);
      expect(find.bySemanticsLabel('Flash off'), findsOneWidget);
      expect(find.bySemanticsLabel('Review captured pages'), findsOneWidget);
      expect(find.bySemanticsLabel('0 pages captured'), findsOneWidget);

      handle.dispose();
    });

    testWidgets('every capture control clears 48dp', (tester) async {
      await tester.pumpWidget(captureScreen());
      await tester.pumpAndSettle();

      for (final key in [
        ScanKeys.shutterButton,
        ScanKeys.batchModeToggle,
        ScanKeys.flashToggle,
        ScanKeys.doneButton,
      ]) {
        final size = tester.getSize(find.byKey(key));
        expect(
          size.shortestSide,
          greaterThanOrEqualTo(AppTheme.minimumTouchTarget),
          reason: '$key is only ${size.shortestSide}dp',
        );
      }
    });

    for (final brightness in Brightness.values) {
      testWidgets(
        'the shutter is the only accent control (${brightness.name})',
        (tester) async {
          await tester.pumpWidget(captureScreen(brightness: brightness));
          await tester.pumpAndSettle();
          // With batch mode on, so the toggle's active state is checked too.
          await tester.tap(find.byKey(ScanKeys.batchModeToggle));
          await tester.pumpAndSettle();

          final screen = find.byKey(ScanKeys.cameraScreen);
          final accent = tester.element(screen).tokens.accent;
          final accentFills = find.descendant(
            of: screen,
            matching: find.byWidgetPredicate(
              (widget) => widget is Material && widget.color == accent,
            ),
          );
          expect(accentFills, findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(ScanKeys.shutterButton),
              matching: accentFills,
            ),
            findsOneWidget,
          );

          final accentIcons = find
              .descendant(of: screen, matching: find.byType(Icon))
              .evaluate()
              // An explicit colour overrides the inherited one, so both forms
              // are checked.
              .where(
                (element) =>
                    ((element.widget as Icon).color ??
                        IconTheme.of(element).color) ==
                    accent,
              );
          expect(accentIcons, isEmpty);
        },
      );
    }
  });

  group('PageReviewScreen', () {
    testWidgets('lists every captured page', (tester) async {
      await tester.pumpWidget(reviewScreen(pages(3)));
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.reviewScreen), findsOneWidget);
      expect(find.byKey(ScanKeys.pageList), findsOneWidget);
      expect(find.text('Page 1'), findsOneWidget);
      expect(find.text('Page 3'), findsOneWidget);
    });

    testWidgets('enhancing a page reports which one', (tester) async {
      await tester.pumpWidget(reviewScreen(pages(2)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.pageEnhanceButton).last);
      await tester.pumpAndSettle();

      // Per page rather than for the session: pages of one document are often
      // shot under different light.
      expect(recorder.enhancedIndex, 1);
      expect(recorder.enhancedPage, isNotNull);
    });

    testWidgets('deleting a page removes it and offers an undo', (
      tester,
    ) async {
      await tester.pumpWidget(reviewScreen(pages(2)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.pageDeleteButton).first);
      await tester.pumpAndSettle();

      expect(find.text('Page 2'), findsNothing);
      expect(find.text('Undo'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('undoing a delete restores the page', (tester) async {
      await tester.pumpWidget(reviewScreen(pages(2)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.pageDeleteButton).first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(find.text('Page 1'), findsOneWidget);
      expect(find.text('Page 2'), findsOneWidget);
    });

    testWidgets('deleting the last page shows the empty state', (tester) async {
      await tester.pumpWidget(reviewScreen(pages(1)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.pageDeleteButton));
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.reviewEmptyState), findsOneWidget);
      // Both ways forward the spec names.
      expect(find.text('Capture a page'), findsOneWidget);
      expect(find.text('Leave without saving'), findsOneWidget);
    });

    testWidgets('the empty state can undo the deletion that caused it', (
      tester,
    ) async {
      await tester.pumpWidget(reviewScreen(pages(1)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ScanKeys.pageDeleteButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('scan_review_undo_button')));
      await tester.pumpAndSettle();

      // Deleting the last page by accident must not be a dead end.
      expect(find.byKey(ScanKeys.reviewEmptyState), findsNothing);
      expect(find.text('Page 1'), findsOneWidget);
    });

    testWidgets('saving is offered only while a page remains', (tester) async {
      await tester.pumpWidget(reviewScreen(pages(1)));
      await tester.pumpAndSettle();
      expect(find.byKey(ScanKeys.saveButton), findsOneWidget);

      await tester.tap(find.byKey(ScanKeys.pageDeleteButton));
      await tester.pumpAndSettle();

      // The library forbids a document with no pages.
      expect(find.byKey(ScanKeys.saveButton), findsNothing);
    });

    testWidgets('saving reports it to the caller', (tester) async {
      await tester.pumpWidget(reviewScreen(pages(2)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.saveButton));

      expect(recorder.saved, 1);
    });

    testWidgets('adding pages returns to the camera', (tester) async {
      await tester.pumpWidget(reviewScreen(pages(1)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.addPagesButton));

      expect(recorder.addPages, 1);
    });

    testWidgets('cropping reports which page was chosen', (tester) async {
      await tester.pumpWidget(reviewScreen(pages(3)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.pageCropButton).at(1));
      await tester.pumpAndSettle();

      expect(recorder.croppedIndex, 1);
      expect(recorder.croppedPage?.id.value, 'page-1');
    });

    testWidgets('each row action names the page it acts on', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(reviewScreen(pages(2)));
      await tester.pumpAndSettle();

      // A screen-reader user moving through a long list must always know which
      // page they are about to change.
      expect(find.bySemanticsLabel('Crop and rotate page 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Enhance page 1'), findsOneWidget);
      expect(find.bySemanticsLabel('Delete page 2'), findsOneWidget);

      handle.dispose();
    });

    testWidgets('renders in dark mode without overflowing', (tester) async {
      await tester.pumpWidget(
        host(
          BlocProvider(
            create: (_) => PageReviewCubit(pages(4)),
            child: PageReviewScreen(
              onSave: () {},
              onAddPages: () {},
              onExit: () {},
              onCropPage: (_, _) {},
              onEnhancePage: (_, _) {},
            ),
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
