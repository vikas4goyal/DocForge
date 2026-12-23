/// The contracts the scanning feature depends on.
library;

import 'dart:io';

import 'package:doc_scanly/core/contracts/models/camera_resolution.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/failures/result.dart';

/// Where a scanning session writes its captures.
///
/// A session's pages are written before the document exists, so they cannot go
/// in the document's own directory yet. They live in a staging directory that
/// is handed to PDF generation on save and cleared if the session is abandoned.
///
/// Declared here rather than in infrastructure because the use cases depend on
/// it: discarding a session clears it, and correcting a page writes into it.
abstract interface class ScanStagingArea {
  /// Returns the directory this session's captures are written to.
  Future<Result<Directory>> directory();

  /// Removes everything the session wrote.
  ///
  /// Called when a session is abandoned. Without it, every cancelled scan would
  /// leave full-resolution captures on the device forever.
  Future<Result<void>> clear();
}

/// A capture written to disk, plus what was learned about it.
class CaptureResult {
  /// Creates a capture result.
  const CaptureResult({
    required this.id,
    required this.imagePath,
    this.thumbnailPath,
    this.actualWidth,
    this.actualHeight,
  });

  /// Identifier assigned to this capture.
  final PageId id;

  /// Path to the full-resolution image already written to disk.
  final String imagePath;

  /// Path to a generated thumbnail, when one was produced.
  final String? thumbnailPath;

  /// Actual captured width decoded from the staged image, when available.
  final int? actualWidth;

  /// Actual captured height decoded from the staged image, when available.
  final int? actualHeight;
}

/// Drives the device camera and writes captures to disk.
///
/// Declared here and implemented in infrastructure, so the capture use cases
/// depend on this rather than on `camera`, and every one of them can be tested
/// against a fake that never opens a device.
abstract interface class ScannerRepository {
  /// Asks for camera access, raising the system prompt when it can still be
  /// asked, without opening the camera.
  ///
  /// Must run before anything else touches the camera — the resolution probe
  /// opens controllers too, and a controller opened first raises the prompt
  /// itself and reports a refusal as an opaque camera error, which hides the
  /// "open Settings" recovery behind a misleading "camera unavailable".
  ///
  /// Fails with a permission failure when access is refused.
  Future<Result<void>> requestCameraAccess();

  /// Whether camera access is granted right now, without asking for it.
  ///
  /// For looking again after the user has been to Settings. Asking would raise
  /// the system prompt a second time for someone who has only just answered
  /// it; this reads what they decided and nothing more.
  Future<bool> hasCameraAccess();

  /// Prepares the camera for capture.
  ///
  /// Fails with a permission failure when access was refused and a camera
  /// failure when the device could not be opened — the two lead to different
  /// recovery actions, so they are never collapsed into one.
  ///
  /// Idempotent for an unchanged request: when the camera is already open at
  /// [resolution] this succeeds without touching the device. A *different*
  /// [resolution] re-opens it. Capture relies on this to re-apply the user's
  /// current preference before every shot without paying for a re-open when
  /// nothing changed.
  ///
  /// [isCancelled] is asked at each point the caller could have gone away —
  /// opening a camera takes long enough for the screen that wanted it to be
  /// closed first. When it answers true the camera this call was opening is
  /// released and a cancellation is returned, so a screen that has already left
  /// cannot leave the device held behind it. Only the camera *this call* opened
  /// is released: one opened since by someone else is not touched.
  Future<Result<void>> initialise({
    SupportedCameraResolution? resolution,
    bool Function()? isCancelled,
  });

  /// Captures one page, writing it to disk before returning.
  ///
  /// Returns only paths. The bytes never come back across this boundary, which
  /// is what keeps a long batch from accumulating images in memory.
  Future<Result<CaptureResult>> capture();

  /// Releases the camera.
  ///
  /// Must be safe to call more than once and safe to call when the camera was
  /// never opened: the capture screen releases on every exit path, and some of
  /// those paths run without a successful initialise.
  Future<Result<void>> dispose();

  /// Whether the torch is currently on.
  bool get isTorchOn;

  /// Turns the torch on or off.
  Future<Result<void>> setTorch({required bool on});

  /// Whether the camera is currently ready to capture.
  bool get isReady;
}
