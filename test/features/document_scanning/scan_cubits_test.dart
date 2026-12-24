import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:doc_scanly/core/contracts/geometry/perspective_transform.dart';
import 'package:doc_scanly/core/contracts/models/camera_resolution.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_scanning/application/usecases/scanning_usecases.dart';
import 'package:doc_scanly/features/document_scanning/domain/repositories/camera_capability_repository.dart';
import 'package:doc_scanly/features/document_scanning/domain/repositories/scanner_repository.dart';
import 'package:doc_scanly/features/document_scanning/domain/scan_session.dart';
import 'package:doc_scanly/features/document_scanning/infrastructure/camera_scanner_repository.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_cubits.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_states.dart';
import 'package:flutter_test/flutter_test.dart';

/// A correction job that pretends to write and reports the destination.
String passthroughCorrectionJob(PageCorrectionRequest request) =>
    request.destinationPath;

/// A correction job that always fails.
String brokenCorrectionJob(PageCorrectionRequest request) =>
    throw const FormatException('unreadable');

/// A crop that is not the full page, so correction is genuinely required.
const skewedQuad = PageQuad(
  topLeft: NormalisedPoint(x: 0.1, y: 0.08),
  topRight: NormalisedPoint(x: 0.9, y: 0.14),
  bottomRight: NormalisedPoint(x: 0.87, y: 0.92),
  bottomLeft: NormalisedPoint(x: 0.12, y: 0.86),
);

/// Builds [count] captured pages with stable identifiers.
List<CapturedPage> pages(int count) => List.generate(
  count,
  (index) => CapturedPage(
    id: PageId('page-$index'),
    imagePath: '/scan/page-$index.jpg',
    quad: PageQuad.full,
  ),
);

/// A staging area whose clear waits to be let through.
class _GatedStagingArea implements ScanStagingArea {
  _GatedStagingArea(this._gate);

  final Completer<void> _gate;

  @override
  Future<Result<Directory>> directory() async =>
      Result<Directory>.success(Directory.systemTemp);

  @override
  Future<Result<void>> clear() async {
    await _gate.future;
    return const Result<void>.success(null);
  }
}

/// A scanner whose shot can be made to throw something it never reports.
class _ThrowingScanner extends FakeScannerRepository {
  _ThrowingScanner({super.directory, super.ids});

  bool throwOnCapture = false;

  @override
  Future<Result<CaptureResult>> capture() {
    if (throwOnCapture) throw StateError('camera gone');
    return super.capture();
  }
}

// The crop screen's Cubit is covered by `crop_cubit_test.dart`: it works on the
// layered page model (an original plus geometry and enhancement), which this
// file's capture-and-review fixtures predate.
void main() {
  late Directory workspace;
  late FakeScannerRepository scanner;
  late FakeScanStagingArea staging;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('docscanly_scan_cubit');
    scanner = FakeScannerRepository(
      directory: workspace,
      ids: SequentialIdGenerator(prefix: 'page'),
    );
    staging = FakeScanStagingArea(workspace);
  });

  tearDown(() {
    if (workspace.existsSync()) workspace.deleteSync(recursive: true);
  });

  ScanCaptureCubit buildCapture() => ScanCaptureCubit(
    scanner,
    CapturePage(scanner),
    DiscardScanSession(staging, scanner),
  );

  group('ScanCaptureCubit', () {
    test('a shot that throws leaves the screen usable', () async {
      // An error the camera layer did not turn into a failure. Left to escape,
      // it kept the screen "capturing": no shutter, no Done, and the pages
      // already taken could only be discarded.
      final throwing = _ThrowingScanner(
        directory: workspace,
        ids: SequentialIdGenerator(prefix: 'page'),
      );
      final cubit = ScanCaptureCubit(
        throwing,
        CapturePage(throwing),
        DiscardScanSession(staging, throwing),
      );
      addTearDown(cubit.close);
      await cubit.start();
      await cubit.capture();
      expect(cubit.state.pageCount, 1);

      throwing.throwOnCapture = true;
      await cubit.capture();

      expect(cubit.state.status, ScanCaptureStatus.ready);
      expect(cubit.state.failure, isA<CameraFailure>());
      expect(cubit.state.pageCount, 1);
      expect(cubit.state.canCapture, isTrue);
    });

    test('starts idle with nothing captured', () {
      final cubit = buildCapture();

      expect(cubit.state.status, ScanCaptureStatus.idle);
      expect(cubit.state.pageCount, 0);
      expect(cubit.state.canCapture, isFalse);
    });

    blocTest<ScanCaptureCubit, ScanCaptureState>(
      'opening the camera goes through preparing to ready',
      build: buildCapture,
      act: (cubit) => cubit.start(),
      expect: () => [
        isA<ScanCaptureState>().having(
          (s) => s.status,
          'status',
          ScanCaptureStatus.preparing,
        ),
        isA<ScanCaptureState>()
            .having((s) => s.status, 'status', ScanCaptureStatus.ready)
            .having((s) => s.canCapture, 'canCapture', isTrue),
      ],
    );

    blocTest<ScanCaptureCubit, ScanCaptureState>(
      'a refused permission is distinguishable from a camera fault',
      setUp: () => scanner.initialiseFailure = const Failure.permission(
        kind: PermissionKind.camera,
        permanentlyDenied: true,
      ),
      build: buildCapture,
      act: (cubit) => cubit.start(),
      skip: 1,
      expect: () => [
        isA<ScanCaptureState>()
            .having((s) => s.status, 'status', ScanCaptureStatus.failure)
            .having((s) => s.isPermissionDenied, 'permissionDenied', isTrue)
            // Decides between offering settings and offering a retry.
            .having((s) => s.isPermanentlyDenied, 'permanentlyDenied', isTrue),
      ],
    );

    blocTest<ScanCaptureCubit, ScanCaptureState>(
      'an unavailable camera fails without claiming a permission problem',
      setUp: () => scanner.initialiseFailure = const Failure.camera(
        inUseByAnotherApp: true,
      ),
      build: buildCapture,
      act: (cubit) => cubit.start(),
      skip: 1,
      expect: () => [
        isA<ScanCaptureState>()
            .having((s) => s.status, 'status', ScanCaptureStatus.failure)
            .having((s) => s.isPermissionDenied, 'permissionDenied', isFalse)
            .having((s) => s.message, 'message', isNotEmpty),
      ],
    );

    test('a retry after a camera failure recovers', () async {
      scanner.initialiseFailure = const Failure.camera();
      final cubit = buildCapture();
      await cubit.start();
      expect(cubit.state.status, ScanCaptureStatus.failure);

      scanner.initialiseFailure = null;
      await cubit.start();

      expect(cubit.state.status, ScanCaptureStatus.ready);
      // The stale error is gone, not carried into the recovered state.
      expect(cubit.state.failure, isNull);
      await cubit.close();
    });

    test('capturing increments the page counter', () async {
      final cubit = buildCapture();
      await cubit.start();

      await cubit.capture();
      await cubit.capture();
      await cubit.capture();

      expect(cubit.state.pageCount, 3);
      expect(cubit.pages, hasLength(3));
      await cubit.close();
    });

    test('pages are kept in capture order', () async {
      final cubit = buildCapture();
      await cubit.start();

      await cubit.capture();
      await cubit.capture();

      // Compared against what the scanner actually produced rather than
      // against literal identifiers, so the assertion is about ordering rather
      // than about how the generator happens to number things.
      expect(cubit.pages.map((p) => p.id), scanner.captures.map((c) => c.id));
      await cubit.close();
    });

    test('the shutter is ignored while a capture is in flight', () async {
      final cubit = buildCapture();
      await cubit.start();

      // Both taps issued before either completes, which is what a double tap
      // on the shutter actually looks like.
      await Future.wait([cubit.capture(), cubit.capture()]);

      expect(cubit.state.pageCount, 1);
      await cubit.close();
    });

    test('storage full keeps the pages already captured', () async {
      final cubit = buildCapture();
      await cubit.start();
      await cubit.capture();

      scanner.captureFailure = const Failure.storageFull();
      await cubit.capture();

      // Back to ready with a message, not to a failure screen: the spec
      // requires the captured pages to survive and the user to be able to retry.
      expect(cubit.state.status, ScanCaptureStatus.ready);
      expect(cubit.state.pageCount, 1);
      expect(cubit.state.message, isNotEmpty);
      await cubit.close();
    });

    blocTest<ScanCaptureCubit, ScanCaptureState>(
      'batch mode is recorded on the state',
      build: buildCapture,
      act: (cubit) => cubit.setBatchMode(enabled: true),
      expect: () => [
        isA<ScanCaptureState>().having((s) => s.batchMode, 'batchMode', isTrue),
      ],
    );

    test('batch mode survives a capture', () async {
      final cubit = buildCapture();
      await cubit.start();
      cubit.setBatchMode(enabled: true);

      await cubit.capture();

      // Losing the mode after each shot would defeat the point of batch mode.
      expect(cubit.state.batchMode, isTrue);
      await cubit.close();
    });

    test('the torch toggles once the camera is ready', () async {
      final cubit = buildCapture();
      await cubit.start();

      await cubit.setTorch(on: true);

      expect(cubit.state.torchOn, isTrue);
      await cubit.close();
    });

    test('a torch failure leaves the state saying it is off', () async {
      final cubit = buildCapture();

      // Never initialised, so the fake refuses.
      await cubit.setTorch(on: true);

      expect(cubit.state.torchOn, isFalse);
      expect(cubit.state.message, isNotEmpty);
      await cubit.close();
    });

    test('releasing gives the camera back but keeps the pages', () async {
      final cubit = buildCapture();
      await cubit.start();
      await cubit.capture();

      await cubit.release();

      expect(scanner.disposeCount, 1);
      expect(scanner.isReady, isFalse);
      // The captures are still wanted: the user is moving on to review them.
      expect(cubit.pages, hasLength(1));
      await cubit.close();
    });

    test('abandoning gives the camera back and deletes the captures', () async {
      final cubit = buildCapture();
      await cubit.start();
      await cubit.capture();

      await cubit.abandon();

      expect(cubit.pages, isEmpty);
      expect(workspace.existsSync(), isFalse);
      await cubit.close();
    });

    test('closing the cubit releases the camera', () async {
      final cubit = buildCapture();
      await cubit.start();

      await cubit.close();

      // The last line of defence for "released on every exit path": however the
      // screen goes away, its Cubit closes and the device comes back.
      expect(scanner.disposeCount, greaterThanOrEqualTo(1));
      expect(scanner.isReady, isFalse);
    });

    test('the camera is released exactly once per exit path', () async {
      final cubit = buildCapture();
      await cubit.start();

      await cubit.release();
      await cubit.close();

      // Two paths, two releases, and neither throws — dispose must tolerate
      // being called on a camera that is already given up.
      expect(scanner.disposeCount, 2);
    });
  });

  group('ScanCaptureCubit leaving mid-flight', () {
    test('closing while the camera is still opening does not leave it open '
        'or throw', () async {
      final cubit = buildCapture();
      scanner.initialiseGate = Completer<void>();

      final starting = cubit.start();
      await pumpEventQueue();
      // The user backs out before the camera has finished opening.
      final closing = cubit.close();
      scanner.initialiseGate!.complete();
      await closing;

      // Completes rather than throwing: a closed Cubit cannot emit, and this
      // used to try.
      await starting;
      // And the camera that finished opening after the release was given back
      // rather than adopted with nobody left to release it.
      expect(scanner.isReady, isFalse);
      expect(scanner.cancelledInitialisations, 1);
    });

    test('abandoning as the screen closes does not throw', () async {
      final gate = Completer<void>();
      final cubit = ScanCaptureCubit(
        scanner,
        CapturePage(scanner),
        DiscardScanSession(_GatedStagingArea(gate), scanner),
      );
      await cubit.start();

      // Cancel pops the route as soon as the discard is under way, which
      // closes the Cubit before the discard has finished.
      final abandoning = cubit.abandon();
      await cubit.close();
      gate.complete();

      await abandoning;
      expect(cubit.pages, isEmpty);
    });

    test('a page still being captured when the scan is abandoned is not '
        'brought back', () async {
      final cubit = buildCapture();
      await cubit.start();
      scanner.captureGate = Completer<void>();

      final shooting = cubit.capture();
      await pumpEventQueue();
      await cubit.abandon();
      scanner.captureGate!.complete();
      await shooting;

      // The session it belonged to was thrown away while the shutter was
      // open. Appearing afterwards, it would be page one of nothing.
      expect(cubit.pages, isEmpty);
      expect(cubit.state.pageCount, 0);
      await cubit.close();
    });

    test('a shot landing after the scan was abandoned does not take the '
        'camera from the scan that followed', () async {
      final cubit = buildCapture();
      await cubit.start();
      scanner.captureGate = Completer<void>();

      final shooting = cubit.capture();
      await pumpEventQueue();
      await cubit.abandon();
      // The user starts over, and the camera is opened for the new scan. The
      // fake staging area deletes its directory on discard and never makes it
      // again; the real one does when the next scan asks for it.
      workspace.createSync(recursive: true);
      await cubit.start();
      final releasesSoFar = scanner.disposeCount;
      expect(scanner.isReady, isTrue);

      scanner.captureGate!.complete();
      await shooting;

      // The late shot is dropped and nothing more. Discarding again from here
      // releases the camera — by now the new scan's — and left the user
      // looking at a dead preview.
      expect(cubit.pages, isEmpty);
      expect(scanner.isReady, isTrue);
      expect(scanner.disposeCount, releasesSoFar);
      await cubit.close();
    });

    test('nothing done after closing throws', () async {
      final cubit = buildCapture();
      await cubit.start();
      await cubit.close();

      await cubit.start();
      await cubit.capture();
      await cubit.setTorch(on: true);
      cubit.setBatchMode(enabled: true);
      await cubit.release();
      await cubit.abandon();
      await cubit.recheckCameraAccess();
    });

    test('a retry that overtakes an opening camera owns the outcome', () async {
      final cubit = buildCapture();
      scanner
        ..initialiseGate = Completer<void>()
        ..initialiseFailure = const Failure.camera();

      final first = cubit.start();
      await pumpEventQueue();
      final second = cubit.start();
      await pumpEventQueue();
      scanner
        ..initialiseFailure = null
        ..initialiseGate!.complete();
      await Future.wait([first, second]);

      expect(cubit.state.status, ScanCaptureStatus.ready);
      await cubit.close();
    });

    test('a start that a retry has overtaken gives up the camera it was '
        'opening', () async {
      final cubit = buildCapture();
      scanner.initialiseGate = Completer<void>();

      final first = cubit.start();
      await pumpEventQueue();
      final second = cubit.start();
      await pumpEventQueue();
      scanner.initialiseGate!.complete();
      await Future.wait([first, second]);

      // Left to adopt its camera, the older start would do so after the newer
      // one and the camera layer would release the newer one's — the one the
      // screen says is ready.
      expect(scanner.cancelledInitialisations, 1);
      expect(scanner.isReady, isTrue);
      expect(cubit.state.status, ScanCaptureStatus.ready);
      await cubit.close();
    });
  });

  group('ScanCaptureCubit coming back from Settings', () {
    const refused = Failure.permission(
      kind: PermissionKind.camera,
      permanentlyDenied: true,
    );

    test('opens the camera once access has been granted', () async {
      final cubit = buildCapture();
      scanner.cameraAccessFailure = refused;
      await cubit.start();
      expect(cubit.state.isPermissionDenied, isTrue);

      // Granted in Settings, then back to the app.
      scanner.cameraAccessFailure = null;
      await cubit.recheckCameraAccess();

      // A permanent refusal offers no retry control, so without this the only
      // way forward was to close the screen and open it again.
      expect(cubit.state.status, ScanCaptureStatus.ready);
      await cubit.close();
    });

    test('does not ask again while access is still refused', () async {
      final cubit = buildCapture();
      scanner.cameraAccessFailure = refused;
      await cubit.start();
      final asked = scanner.cameraAccessRequestCount;

      await cubit.recheckCameraAccess();

      // The system prompt itself sends the app to the background and back.
      // Asking on every return would raise it again the moment it was
      // dismissed.
      expect(scanner.cameraAccessRequestCount, asked);
      expect(cubit.state.isPermissionDenied, isTrue);
      await cubit.close();
    });

    test('leaves a working camera alone', () async {
      final cubit = buildCapture();
      await cubit.start();

      await cubit.recheckCameraAccess();

      expect(scanner.cameraAccessCheckCount, 0);
      expect(scanner.requestedResolutions, hasLength(1));
      await cubit.close();
    });

    test('leaves a camera fault alone', () async {
      final cubit = buildCapture();
      scanner.initialiseFailure = const Failure.camera();
      await cubit.start();

      await cubit.recheckCameraAccess();

      // Not a permission problem, so nothing a trip to Settings would fix.
      expect(scanner.cameraAccessCheckCount, 0);
      expect(cubit.state.status, ScanCaptureStatus.failure);
      await cubit.close();
    });
  });

  group('ScanCaptureCubit actual captured size', () {
    final hd = SupportedCameraResolution(
      tier: CameraResolutionTier.hd720,
      width: 1280,
      height: 720,
    );

    ScanCaptureCubit buildResolved(DesiredCameraResolution desired) =>
        ScanCaptureCubit(
          scanner,
          CapturePage(
            scanner,
            resolveCaptureResolution: ResolveCaptureResolution(
              LoadCameraResolutions(_Capabilities([hd])),
            ),
          ),
          DiscardScanSession(staging, scanner),
          desiredResolution: () => desired,
        );

    blocTest<ScanCaptureCubit, ScanCaptureState>(
      'a capture reports the size the camera delivered',
      build: () => buildResolved(
        DesiredCameraResolution.tier(CameraResolutionTier.hd720),
      ),
      act: (cubit) async {
        await cubit.start();
        await cubit.capture();
      },
      skip: 3,
      expect: () => [
        isA<ScanCaptureState>()
            .having((s) => s.capturedWidth, 'width', 1280)
            .having((s) => s.capturedHeight, 'height', 720)
            .having(
              (s) => s.resolutionLabel,
              'label',
              '720p, captured 1280 by 720',
            ),
      ],
    );

    blocTest<ScanCaptureCubit, ScanCaptureState>(
      'a capture below the requested tier never claims that tier',
      setUp: () => scanner.actualSizeOverride = (960, 540),
      build: () => buildResolved(
        DesiredCameraResolution.tier(CameraResolutionTier.hd720),
      ),
      act: (cubit) async {
        await cubit.start();
        await cubit.capture();
      },
      skip: 3,
      expect: () => [
        isA<ScanCaptureState>().having(
          (s) => s.resolutionLabel,
          'label',
          '720p requested, captured 960 by 540',
        ),
      ],
    );

    blocTest<ScanCaptureCubit, ScanCaptureState>(
      're-opening the camera forgets the previous capture size',
      build: () => buildResolved(
        DesiredCameraResolution.tier(CameraResolutionTier.hd720),
      ),
      act: (cubit) async {
        await cubit.start();
        await cubit.capture();
        await cubit.start();
      },
      skip: 5,
      expect: () => [
        isA<ScanCaptureState>()
            .having((s) => s.capturedWidth, 'width', isNull)
            .having((s) => s.resolutionLabel, 'label', '720p, 1280 by 720'),
      ],
    );
  });

  group('PageReviewCubit', () {
    test('starts with the pages it was given', () {
      final cubit = PageReviewCubit(pages(3));

      expect(cubit.state.pages, hasLength(3));
      expect(cubit.state.canSave, isTrue);
      expect(cubit.state.isEmpty, isFalse);
    });

    blocTest<PageReviewCubit, PageReviewState>(
      'rotating turns one page and leaves the rest',
      build: () => PageReviewCubit(pages(3)),
      act: (cubit) => cubit.rotate(1),
      expect: () => [
        isA<PageReviewState>()
            .having((s) => s.pages[1].rotation, 'rotated', PageRotation.quarter)
            .having((s) => s.pages[0].rotation, 'first', PageRotation.none),
      ],
    );

    blocTest<PageReviewCubit, PageReviewState>(
      'reordering moves a page and keeps every other',
      build: () => PageReviewCubit(pages(3)),
      act: (cubit) => cubit.reorder(0, 2),
      expect: () => [
        isA<PageReviewState>()
            .having((s) => s.pages.map((p) => p.id.value).toList(), 'order', [
              'page-1',
              'page-2',
              'page-0',
            ])
            .having((s) => s.pages, 'count', hasLength(3)),
      ],
    );

    blocTest<PageReviewCubit, PageReviewState>(
      'deleting removes the page and offers an undo',
      build: () => PageReviewCubit(pages(3)),
      act: (cubit) => cubit.delete(1),
      expect: () => [
        isA<PageReviewState>()
            .having((s) => s.pages, 'remaining', hasLength(2))
            .having((s) => s.canUndo, 'canUndo', isTrue),
      ],
    );

    test('undo puts the page back where it was', () {
      final cubit = PageReviewCubit(pages(3))..delete(1);

      cubit.undoDelete();

      // Appending instead would silently reorder the document as a side effect
      // of an undo, which is the opposite of what undo means.
      expect(cubit.state.pages.map((p) => p.id.value), [
        'page-0',
        'page-1',
        'page-2',
      ]);
      expect(cubit.state.canUndo, isFalse);
    });

    test('deleting the last page leaves an empty session', () {
      final cubit = PageReviewCubit(pages(1))..delete(0);

      expect(cubit.state.isEmpty, isTrue);
      // The library forbids a document with no pages, so saving is off.
      expect(cubit.state.canSave, isFalse);
      // The undo is what makes the empty state recoverable.
      expect(cubit.state.canUndo, isTrue);
    });

    test('undo from an empty session restores the page', () {
      final cubit = PageReviewCubit(pages(1))..delete(0);

      cubit.undoDelete();

      expect(cubit.state.pages, hasLength(1));
      expect(cubit.state.canSave, isTrue);
    });

    test('a further edit withdraws the undo offer', () {
      final cubit = PageReviewCubit(pages(3))
        ..delete(1)
        ..rotate(0);

      // An undo offered after further changes would put the page back into a
      // list it no longer belongs to.
      expect(cubit.state.canUndo, isFalse);
    });

    test('undo does nothing when nothing was deleted', () {
      final cubit = PageReviewCubit(pages(2));
      final before = cubit.state;

      cubit.undoDelete();

      expect(cubit.state, before);
    });

    test('an out-of-range delete changes nothing', () {
      final cubit = PageReviewCubit(pages(2));
      final before = cubit.state;

      cubit
        ..delete(9)
        ..delete(-1);

      expect(cubit.state, before);
    });

    test('replacing swaps in a corrected page at the same position', () {
      final cubit = PageReviewCubit(pages(3));
      final corrected = pages(1).single.copyWith(
        id: const PageId('page-1'),
        imagePath: '/scan/page-1-corrected.jpg',
        isCorrected: true,
      );

      cubit.replace(1, corrected);

      expect(cubit.state.pages[1].imagePath, '/scan/page-1-corrected.jpg');
      expect(cubit.state.pages, hasLength(3));
    });

    test('pages captured after returning to the camera are appended', () {
      final cubit = PageReviewCubit(pages(2));

      cubit.addAll([
        const CapturedPage(
          id: PageId('page-new'),
          imagePath: '/scan/page-new.jpg',
          quad: PageQuad.full,
        ),
      ]);

      expect(cubit.state.pages, hasLength(3));
      expect(cubit.state.pages.last.id.value, 'page-new');
    });
  });
}

/// Capabilities that always answer with [resolutions].
class _Capabilities implements CameraCapabilityRepository {
  _Capabilities(this.resolutions);

  final List<SupportedCameraResolution> resolutions;

  @override
  Future<Result<List<SupportedCameraResolution>>> loadActiveResolutions({
    bool refresh = false,
  }) async => Result<List<SupportedCameraResolution>>.success(resolutions);
}
