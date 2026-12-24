/// The Cubits driving the scanning flow.
///
/// Each method is emit / await a use case / emit. Page ordering, undo
/// positioning, the "at least one page" rule and the perspective maths all live
/// in the domain and application layers and are unit-tested there.
library;

// ignore_for_file: prefer_initializing_formals

import 'dart:async';

import 'package:doc_scanly/core/contracts/geometry/page_geometry.dart';
import 'package:doc_scanly/core/contracts/models/camera_resolution.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/contracts/models/page_draft.dart';
import 'package:doc_scanly/core/contracts/models/page_render_plan.dart';
import 'package:doc_scanly/core/contracts/page_renderer.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/telemetry/app_telemetry.dart';
import 'package:doc_scanly/features/document_scanning/application/usecases/scanning_usecases.dart';
import 'package:doc_scanly/features/document_scanning/domain/crop_selection_rules.dart';
import 'package:doc_scanly/features/document_scanning/domain/repositories/scanner_repository.dart';
import 'package:doc_scanly/features/document_scanning/domain/scan_session.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_states.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Drives the camera capture screen.
class ScanCaptureCubit extends Cubit<ScanCaptureState> {
  /// Creates the Cubit over its collaborators.
  ScanCaptureCubit(
    this._scanner,
    this._capturePage,
    this._discard, {
    DesiredCameraResolution Function()? desiredResolution,
  }) : _desiredResolution = desiredResolution ?? _fullResolution,
       super(const ScanCaptureState.initial());

  final ScannerRepository _scanner;
  final CapturePage _capturePage;
  final DiscardScanSession _discard;
  final DesiredCameraResolution Function() _desiredResolution;

  /// Pages captured in this session, in capture order.
  ///
  /// Held here rather than in the state because the state carries a count for
  /// the counter widget; the pages themselves are handed to the review screen
  /// when the user finishes.
  final List<CapturedPage> pages = [];

  /// Set as soon as [close] begins.
  ///
  /// [close] releases the camera before the bloc is marked closed, and that
  /// release is awaited — so `isClosed` alone stays false for exactly the
  /// stretch in which an operation still in flight is most likely to land.
  bool _closing = false;

  /// Counts [start] calls, so only the newest one reports.
  int _startGeneration = 0;

  /// Counts abandoned sessions, so a capture still in flight when the scan is
  /// abandoned is recognised as belonging to what was thrown away.
  int _sessionGeneration = 0;

  /// Whether the screen this Cubit drives has gone, or is going.
  bool get _gone => _closing || isClosed;

  /// Opens the camera.
  ///
  /// Also serves retry: both want the camera reopened from scratch, and a
  /// separate method would be the same three lines.
  Future<void> start() async {
    if (_gone) return;
    final generation = ++_startGeneration;
    emit(state.copyWith(status: ScanCaptureStatus.preparing));

    final desired = _desiredResolution();
    final result = await _capturePage.initialise(
      desired,
      // Opening a camera takes long enough for the user to leave first. The
      // camera layer asks this before adopting the controller it opened, so a
      // screen that has gone does not leave the camera running behind it.
      //
      // A start that a retry has overtaken gives its camera up the same way.
      // Adopted after the newer one, it would have the camera layer release
      // the newer start's camera: the one this Cubit reports as ready.
      isCancelled: () => _gone || generation != _startGeneration,
    );

    // Leaving while the camera opened is not a failure to show anyone, and a
    // closed Cubit cannot emit. An older start that a retry has overtaken says
    // nothing either: the newer one owns the outcome.
    if (_gone || generation != _startGeneration) return;

    emit(switch (result) {
      Success(:final value) => state.copyWith(
        status: ScanCaptureStatus.ready,
        desiredResolution: desired,
        activeResolution: value,
        clearActiveResolution: value == null,
        clearCapturedSize: true,
      ),
      Failed(:final failure) => state.copyWith(
        status: ScanCaptureStatus.failure,
        failure: failure,
      ),
    });
  }

  /// Looks again at camera access when the app comes back to the foreground.
  ///
  /// The permission-denied view sends the user to Settings. Coming back with
  /// access granted and still facing "camera access is off" — with, for a
  /// permanent refusal, no retry control at all — left closing the screen and
  /// opening it again as the only way forward.
  ///
  /// Only *reads* the permission. The system prompt itself sends the app to
  /// the background and back, so asking here would raise it a second time for
  /// someone who had just said no.
  Future<void> recheckCameraAccess() async {
    bool waitingOnPermission() =>
        !_gone &&
        state.status == ScanCaptureStatus.failure &&
        state.isPermissionDenied;

    if (!waitingOnPermission()) return;
    if (!await _scanner.hasCameraAccess()) return;
    if (waitingOnPermission()) await start();
  }

  /// Captures one page.
  ///
  /// Ignored while a capture is already running, so a double tap on the shutter
  /// cannot produce two pages from one intent.
  Future<void> capture() async {
    if (_gone || !state.canCapture) return;

    emit(state.copyWith(status: ScanCaptureStatus.capturing));

    final session = _sessionGeneration;
    final desired = _desiredResolution();
    // Anything the camera throws that it did not report as a failure is turned
    // into one here. Left to escape, it would leave the screen "capturing" for
    // good, with the shutter and Done both held back and the pages already
    // taken out of reach.
    Result<CapturedPage> result;
    try {
      result = await _capturePage(desired: desired);
    } on Object catch (error) {
      result = Result<CapturedPage>.failure(
        Failure.camera(debugDetail: '$error'),
      );
    }

    if (session != _sessionGeneration) {
      // The scan was abandoned while the shutter was open. Its pages are gone
      // and this one must not come back as the first page of nothing. If the
      // shot did land after the discard, its file is left for the next discard
      // or the startup sweep: discarding again from here would also release
      // the camera, which by now may belong to the next scan.
      return;
    }

    switch (result) {
      case Success(:final value):
        // Recorded even when the screen has gone meanwhile: the image is on
        // disk, and the list is what whoever closes the session reads.
        pages.add(value);
        if (_gone) return;
        emit(
          state.copyWith(
            status: ScanCaptureStatus.ready,
            pageCount: pages.length,
            // The capture re-applied the current preference, so the label
            // must describe that request and the size it actually produced.
            desiredResolution: desired,
            capturedWidth: value.actualWidth,
            capturedHeight: value.actualHeight,
            clearCapturedSize: value.actualWidth == null,
          ),
        );
      case Failed(:final failure):
        if (_gone) return;
        // Back to ready, not to failure: the pages already captured are intact
        // and the user can try the shot again. The spec requires exactly that
        // for a storage-full capture.
        emit(state.copyWith(status: ScanCaptureStatus.ready, failure: failure));
    }
  }

  /// Turns batch mode on or off.
  ///
  /// Batch mode changes what the *screen* does after a capture — stay on the
  /// preview rather than move on — so the Cubit only records the flag.
  void setBatchMode({required bool enabled}) {
    if (_gone) return;
    emit(state.copyWith(batchMode: enabled));
  }

  /// Turns the torch on or off.
  Future<void> setTorch({required bool on}) async {
    if (_gone) return;
    final result = await _scanner.setTorch(on: on);
    if (_gone) return;

    emit(switch (result) {
      Success() => state.copyWith(torchOn: on),
      Failed(:final failure) => state.copyWith(failure: failure),
    });
  }

  /// Releases the camera without discarding the captured pages.
  ///
  /// The path taken when the user moves on to review: the camera must not stay
  /// held while another screen is showing, but the captures are still wanted.
  Future<void> release() async {
    await _scanner.dispose();
    if (!_gone) emit(state.copyWith(status: ScanCaptureStatus.idle));
  }

  /// Releases the camera and deletes everything this session captured.
  ///
  /// The path taken when the user abandons the scan.
  Future<void> abandon() async {
    _sessionGeneration++;
    pages.clear();
    await _discard();
    // The route is usually popped while the discard runs, which closes this
    // Cubit: emitting then would throw from a handler nobody is awaiting.
    if (!_gone) emit(const ScanCaptureState.initial());
  }

  @override
  Future<void> close() async {
    _closing = true;
    // The last line of defence for "the camera is released on every exit path":
    // however the screen goes away, closing its Cubit gives the device back.
    await _scanner.dispose();
    return super.close();
  }

  static DesiredCameraResolution _fullResolution() =>
      const DesiredCameraResolution.fullResolution();
}

/// Drives the page review screen.
class PageReviewCubit extends Cubit<PageReviewState> {
  /// Creates the Cubit seeded with the pages captured so far.
  PageReviewCubit(List<CapturedPage> pages)
    : super(PageReviewState(pages: List.unmodifiable(pages)));

  /// Rotates the page at [index] one quarter clockwise.
  void rotate(int index) =>
      emit(state.copyWith(pages: ScanSessionRules.rotate(state.pages, index)));

  /// Moves the page at [from] to [to].
  void reorder(int from, int to) => emit(
    state.copyWith(pages: ScanSessionRules.reorder(state.pages, from, to)),
  );

  /// Removes the page at [index], keeping it available for undo.
  void delete(int index) {
    if (index < 0 || index >= state.pages.length) return;

    final removed = state.pages[index];
    emit(
      state.copyWith(
        pages: ScanSessionRules.delete(state.pages, index),
        lastDeleted: DeletedPage(removed, index),
      ),
    );
  }

  /// Puts the most recently deleted page back where it was.
  void undoDelete() {
    final deleted = state.lastDeleted;
    if (deleted == null) return;

    emit(
      PageReviewState(
        pages: ScanSessionRules.restore(
          state.pages,
          deleted.page,
          deleted.index,
        ),
      ),
    );
  }

  /// Replaces the page at [index], after a crop has been applied to it.
  void replace(int index, CapturedPage page) {
    if (index < 0 || index >= state.pages.length) return;

    final updated = [...state.pages];
    updated[index] = page;
    emit(PageReviewState(pages: updated));
  }

  /// Appends pages captured after returning to the camera.
  void addAll(List<CapturedPage> pages) =>
      emit(PageReviewState(pages: [...state.pages, ...pages]));
}

/// Drives the crop screen.
///
/// Edits the page's geometry layer and nothing else. Applying appends a
/// [CropOp] and re-renders; the enhancement is carried through untouched, which
/// is what lets the two layers be reverted independently (`design.md` D6).
class CropCubit extends Cubit<CropState> {
  /// Creates the Cubit for [page], rendering through [_render].
  // A named public `telemetry` parameter is clearer than exposing the private
  // field name solely to use an initializing formal.
  CropCubit(
    PageDraft page,
    this._render, {
    AppTelemetry telemetry = const NoopAppTelemetry(),
  }) : _telemetry = telemetry,
       super(CropState.adjusting(page)) {
    unawaited(_refresh());
  }

  final PageRenderer _render;
  final AppTelemetry _telemetry;

  /// Counts the renders asked for, so one that has been overtaken is dropped.
  int _renderGeneration = 0;

  String get _renderScope => 'crop:${state.page.id.value}';

  /// Moves the selection to [quad] as the user drags a handle.
  ///
  /// Emits on every drag frame, which is cheap: the state holds four points
  /// and nothing is rendered until the crop is applied.
  ///
  /// Coordinates that land on a page edge give or take rounding are placed
  /// exactly on it, so a selection turned away and back again is once more
  /// *equal* to the whole page rather than a trillionth off it — which the
  /// screen would otherwise read as a change waiting to be applied.
  void adjust(PageQuad quad) {
    if (isClosed) return;
    emit(state.copyWith(quad: CropSelectionRules.snapToPageEdges(quad)));
  }

  /// Sets the pending rotation, in degrees.
  void rotate(double degrees) => emit(state.copyWith(rotationDegrees: degrees));

  /// Applies the pending selection and rotation to the page.
  ///
  /// Appends to the geometry rather than replacing the image, then re-renders
  /// and resets the pending state — so the screen stays put, showing the
  /// cropped result, ready to be cropped again. It deliberately does not
  /// navigate: continuing is the Next control's job.
  ///
  /// Returns whether the crop became part of the page. False covers a failed
  /// render as well as there being nothing to apply, so a caller about to move
  /// on can tell "applied" from "still pending" without reading the state.
  Future<bool> apply() async {
    final pending = state.pendingOp;
    if (pending == null || state.isWorking) return false;

    // A selection whose corners have crossed, or that has been squeezed to a
    // line, does not describe a page. The handles refuse to make one, so this
    // is not reached from the screen; it is here so no other caller can turn
    // one into the page either.
    if (!CropSelectionRules.isWellFormed(pending.quad)) return false;

    emit(state.copyWith(status: CropStatus.applying));

    final cropped = state.page.withCrop(pending);
    final trace = await _telemetry.startTrace('page_crop');
    trace.putAttribute('rotated', (pending.rotationDegrees != 0).toString());

    late final Result<String> rendered;
    try {
      rendered = await _render(PageRenderPlan.of(cropped), scope: _renderScope);
      trace.putAttribute(
        'outcome',
        rendered is Success<String> ? 'success' : 'failure',
      );
    } on Object catch (error, stackTrace) {
      trace.putAttribute('outcome', 'exception');
      await _telemetry.recordError(
        error,
        stackTrace,
        reason: 'Page crop render',
      );
      rethrow;
    } finally {
      await trace.stop();
    }
    if (isClosed) return false;

    switch (rendered) {
      case Success(:final value):
        await _telemetry.logEvent(
          'page_cropped',
          parameters: {
            'outcome': 'success',
            'rotated': pending.rotationDegrees != 0 ? 1 : 0,
          },
        );
        if (isClosed) return false;
        // Any render still on its way back was of the page as it was before
        // this crop, and must not be shown over the result. Only now that the
        // crop is part of the page: until then that render is still the right
        // picture, and a crop that fails has nothing to put in its place.
        _renderGeneration++;
        emit(
          state.copyWith(
            status: CropStatus.adjusting,
            page: cropped,
            // The view resets: the selection covers the whole of the new
            // image and the rotation returns to square, because the crop the
            // user just made is now part of the picture rather than pending.
            quad: PageQuad.full,
            rotationDegrees: 0,
            renderPath: value,
          ),
        );
        return true;
      case Failed(:final failure):
        await _telemetry.logEvent(
          'page_cropped',
          parameters: {
            'outcome': 'failure',
            'rotated': pending.rotationDegrees != 0 ? 1 : 0,
          },
        );
        if (isClosed) return false;
        // The page is untouched — the crop was never appended — so the user
        // can adjust the selection and try again.
        emit(state.copyWith(status: CropStatus.adjusting, failure: failure));
        // The crop's render shares the page's scope, and the renderer ends
        // whatever was running there to make way for it. If that was the
        // page's own render, nothing is coming back to show: the canvas would
        // stay on the original, without the page's enhancement or earlier
        // crops. Asked for again, it is the cached file when it did land.
        unawaited(_refresh());
        return false;
    }
  }

  /// Discards every crop and rotation, returning to the full original frame.
  ///
  /// The enhancement is deliberately untouched: reverting the crop gives the
  /// user their whole page back, still enhanced. There is no undo stack —
  /// one that only ever unwinds to the bottom is a flag pretending to be a
  /// stack.
  Future<void> revertToOriginal() async {
    if (!state.page.hasGeometry || state.isWorking) return;

    final reverted = state.page.revertGeometry();
    emit(
      state.copyWith(page: reverted, quad: PageQuad.full, rotationDegrees: 0),
    );
    await _refresh();
  }

  /// The page as it now stands, for the caller to keep.
  PageDraft get page => state.page;

  /// Renders the page as it currently is and shows the result.
  ///
  /// A failed render leaves the previous image on screen rather than blanking
  /// it: the user is mid-edit, and an empty canvas would look like data loss.
  ///
  /// Only the newest request is shown. The first render starts when the screen
  /// opens and can still be running when the user applies a crop or reverts
  /// one; landing afterwards, it would put the page as it *was* back on screen
  /// under a selection drawn for the page as it now is.
  Future<void> _refresh() async {
    final generation = ++_renderGeneration;
    final rendered = await _render(
      PageRenderPlan.of(state.page),
      scope: _renderScope,
    );
    if (isClosed || generation != _renderGeneration) return;

    if (rendered case Success(:final value)) {
      // The failure is carried over, which a copy would otherwise clear: a
      // render landing after a failed crop is not the error being dealt with.
      emit(state.copyWith(renderPath: value, failure: state.failure));
    }
  }

  @override
  Future<void> close() async {
    await _render.cancel(_renderScope);
    await super.close();
  }
}

/// The failure shown when a scan is started without a usable camera.
///
/// Exposed so the capture screen and its previews agree on what "no camera"
/// looks like without either constructing it inline.
const cameraUnavailableFailure = Failure.camera();
