/// The camera-backed scanner and its in-memory stand-in.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:doc_scanly/core/contracts/models/camera_resolution.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/permissions/permission_service.dart';
import 'package:doc_scanly/core/theme/app_palette.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_scanning/domain/repositories/scanner_repository.dart';
import 'package:material_ui/material_ui.dart';

/// A staging area under the application's cache directory.
class LocalScanStagingArea implements ScanStagingArea {
  /// Creates a staging area inside [_root].
  ///
  /// The caller resolves [_root] once — the cache directory rather than the
  /// documents directory, so the operating system may reclaim abandoned
  /// captures under storage pressure instead of them counting as user data.
  const LocalScanStagingArea(this._root);

  final Directory _root;

  /// Name of the staging subdirectory.
  static const directoryName = 'scan_session';

  @override
  Future<Result<Directory>> directory() async {
    try {
      final staging = Directory('${_root.path}/$directoryName');
      if (!staging.existsSync()) await staging.create(recursive: true);
      return Result<Directory>.success(staging);
    } on FileSystemException catch (error) {
      return Result<Directory>.failure(_storageFailureFor(error));
    }
  }

  @override
  Future<Result<void>> clear() async {
    try {
      final staging = Directory('${_root.path}/$directoryName');
      if (staging.existsSync()) await staging.delete(recursive: true);
      return const Result<void>.success(null);
    } on FileSystemException catch (error) {
      return Result<void>.failure(_storageFailureFor(error));
    }
  }
}

/// Maps a filesystem error to the failure the user should see.
///
/// errno 28 is ENOSPC on both Android and iOS. It is separated from a general
/// storage failure because the recovery differs: a retry cannot help until the
/// user frees space, and the spec requires that offer specifically.
Failure _storageFailureFor(FileSystemException error) =>
    error.osError?.errorCode == 28
    ? Failure.storageFull(debugDetail: error.message)
    : Failure.storage(debugDetail: error.message);

/// A [ScannerRepository] over the device camera.
///
/// Owns the camera controller's whole lifecycle. Every capture is written to
/// the staging area before the call returns, so the bytes are never retained:
/// the method hands back a path and nothing else (`design.md` §7).
class CameraScannerRepository implements ScannerRepository {
  /// Creates the repository over its collaborators.
  CameraScannerRepository(this._permissions, this._staging, this._ids);

  final PermissionService _permissions;
  final ScanStagingArea _staging;
  final IdGenerator _ids;

  CameraController? _controller;
  SupportedCameraResolution? _requestedResolution;
  bool _torchOn = false;

  @override
  bool get isReady => _controller?.value.isInitialized ?? false;

  @override
  bool get isTorchOn => _torchOn;

  /// Builds the live preview for the current controller.
  ///
  /// Lives on the concrete repository rather than on [ScannerRepository]: a
  /// preview is a Flutter widget, and the contract is depended on by the
  /// application layer, which may not import Flutter. The composition root
  /// knows the concrete type and passes this down to the screen.
  ///
  /// Returns a plain surface when the camera is not running, so a caller never
  /// has to handle a null and the screen never flashes an empty hole between
  /// frames.
  Widget buildPreview(BuildContext context) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      // The camera scrim over the capture screen's dark surround: the same
      // dark the live image will replace, so nothing flashes in between.
      return const ColoredBox(color: AppPalette.cameraScrim);
    }

    return CameraPreview(controller);
  }

  @override
  Future<bool> hasCameraAccess() async =>
      await _permissions.status(PermissionKind.camera) ==
      PermissionState.granted;

  @override
  Future<Result<void>> requestCameraAccess() async {
    final permission = await _permissions.request(PermissionKind.camera);
    if (permission == PermissionState.granted) {
      return const Result<void>.success(null);
    }

    // The permanently-denied distinction survives to the UI, because it is
    // what decides between offering a retry and offering system settings.
    // Restricted (for example by Screen Time) cannot be re-asked either, so
    // it gets the settings path too rather than a retry that does nothing.
    return Result<void>.failure(
      Failure.permission(
        kind: PermissionKind.camera,
        permanentlyDenied: permission != PermissionState.denied,
      ),
    );
  }

  @override
  Future<Result<void>> initialise({
    SupportedCameraResolution? resolution,
    bool Function()? isCancelled,
  }) async {
    bool cancelled() => isCancelled?.call() ?? false;

    if (isReady && _requestedResolution == resolution) {
      return const Result<void>.success(null);
    }
    final access = await requestCameraAccess();
    if (access case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    if (cancelled()) return const Result<void>.failure(Failure.cancelled());

    // Held outside the try so the failure path can release the controller this
    // call created. `_controller` is only assigned once it has opened, so until
    // then nothing else knows this one exists.
    CameraController? opening;
    try {
      final cameras = await availableCameras();
      if (cancelled()) return const Result<void>.failure(Failure.cancelled());
      if (cameras.isEmpty) {
        return const Result<void>.failure(
          Failure.camera(debugDetail: 'no cameras reported by the platform'),
        );
      }

      // Rear camera when there is one: a document scanner pointed at the user
      // is never what was intended.
      final camera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      // Any previous controller is disposed first, so a retry after a failure
      // cannot leave two controllers holding the device.
      await _disposeController();
      if (cancelled()) return const Result<void>.failure(Failure.cancelled());

      final controller = opening = CameraController(
        camera,
        resolutionPresetFor(resolution),
        // Audio would require the microphone permission for no benefit.
        enableAudio: false,
      );

      await controller.initialize();

      if (cancelled()) {
        // Whoever asked has gone — typically the capture screen was closed
        // while the camera was still opening. Its own release ran before this
        // controller existed and found nothing to release, so adopting the
        // controller now would leave the camera on behind a screen that is no
        // longer there. Only this controller is disposed: `_controller` may by
        // now belong to a screen opened since.
        await _disposeQuietly(controller);
        return const Result<void>.failure(Failure.cancelled());
      }

      // Adopted in the same turn as the check above, so the caller cannot
      // leave in between. A controller adopted while this one was opening is
      // then released rather than orphaned: two calls can overlap when one
      // screen's camera is still opening as the next screen asks for its own.
      final overlapped = _controller;
      _controller = controller;
      _requestedResolution = resolution;
      _torchOn = false;
      if (overlapped != null) await _disposeQuietly(overlapped);

      return const Result<void>.success(null);
    } on CameraException catch (error) {
      // The controller that failed to open is the one to release. It was never
      // assigned to `_controller`, so the shared teardown cannot reach it, and
      // a half-opened controller still holds the device on some platforms.
      if (opening case final failed?) {
        await _disposeQuietly(failed);
      } else {
        await _disposeController();
      }
      return Result<void>.failure(_cameraFailureFor(error));
    }
  }

  @override
  Future<Result<CaptureResult>> capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const Result<CaptureResult>.failure(
        Failure.camera(debugDetail: 'capture before initialise'),
      );
    }

    final staging = await _staging.directory();
    if (staging case Failed<Directory>(:final failure)) {
      return Result<CaptureResult>.failure(failure);
    }

    try {
      final id = PageId(_ids.generate());
      final file = await controller.takePicture();
      final destination = '${staging.valueOrNull!.path}/${id.value}.jpg';

      // Moved out of the plugin's temporary location immediately: the platform
      // may reclaim that directory at any time, and a capture the user can see
      // in the review list must not be able to vanish from under them.
      await File(file.path).rename(destination);

      final size = await decodedImageSize(destination);
      return Result<CaptureResult>.success(
        CaptureResult(
          id: id,
          imagePath: destination,
          actualWidth: size?.$1,
          actualHeight: size?.$2,
        ),
      );
    } on CameraException catch (error) {
      return Result<CaptureResult>.failure(_cameraFailureFor(error));
    } on FileSystemException catch (error) {
      // Storage-full arrives here, and the spec requires the already-captured
      // pages to survive it — which they do, because each was written on its
      // own capture and nothing rolls back.
      return Result<CaptureResult>.failure(_storageFailureFor(error));
    }
  }

  @override
  Future<Result<void>> setTorch({required bool on}) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return const Result<void>.failure(
        Failure.camera(debugDetail: 'torch before initialise'),
      );
    }

    try {
      await controller.setFlashMode(on ? FlashMode.torch : FlashMode.off);
      _torchOn = on;
      return const Result<void>.success(null);
    } on CameraException catch (error) {
      return Result<void>.failure(_cameraFailureFor(error));
    }
  }

  @override
  Future<Result<void>> dispose() async {
    await _disposeController();
    return const Result<void>.success(null);
  }

  /// Tears down the controller, tolerating every state it might be in.
  ///
  /// Never throws. The capture screen releases the camera on every exit path,
  /// including paths taken because initialisation failed, and a dispose that
  /// could throw would turn one failure into two.
  Future<void> _disposeController() async {
    final controller = _controller;
    _controller = null;
    _requestedResolution = null;
    _torchOn = false;

    if (controller == null) return;
    await _disposeQuietly(controller);
  }

  /// Disposes [controller] without ever throwing.
  static Future<void> _disposeQuietly(CameraController controller) async {
    try {
      await controller.dispose();
    } on Object {
      // Nothing useful to do: the camera is being given up either way.
    }
  }
}

/// Returns the encoded pixel size of the image at [path], or null when it
/// cannot be read.
///
/// Reads only the image header through [ui.ImageDescriptor]; no pixels are
/// decoded, so this costs microseconds even for a 12 MP capture. This is the
/// ground truth for what the camera delivered — a plugin may silently pick a
/// size other than the one requested — and it is what the capture screen
/// reports. Never throws: an unreadable header just leaves the size unknown.
Future<(int, int)?> decodedImageSize(String path) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  try {
    buffer = await ui.ImmutableBuffer.fromFilePath(path);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return (descriptor.width, descriptor.height);
  } on Object {
    return null;
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// Returns the camera plugin preset that requests [resolution].
///
/// Prefers [SupportedCameraResolution.requestKey]: the exact preset whose
/// measurement produced this resolution, replayed verbatim. Deriving a preset
/// from the tier instead let two tiers collapse onto one request — 2K and 4K
/// both became `ultraHigh`, so choosing 2K could capture 4K.
///
/// Falls back to a tier mapping only when the key is absent or not a preset
/// this plugin version knows. Null means enumeration was unavailable, so the
/// maximum is requested. Actual capture dimensions are still decoded after the
/// shutter, because plugins may silently choose another size.
ResolutionPreset resolutionPresetFor(SupportedCameraResolution? resolution) {
  if (resolution == null) return ResolutionPreset.max;
  final key = resolution.requestKey;
  if (key != null) {
    for (final preset in ResolutionPreset.values) {
      if (preset.name == key) return preset;
    }
  }
  final tier = resolution.tier;
  if (tier == CameraResolutionTier.hd720) return ResolutionPreset.high;
  if (tier == CameraResolutionTier.fullHd1080) {
    return ResolutionPreset.veryHigh;
  }
  return ResolutionPreset.ultraHigh;
}

/// Maps a camera plugin error to a failure.
Failure _cameraFailureFor(CameraException error) {
  final code = error.code.toLowerCase();

  // The platform reports a refused permission through the camera channel as
  // well as through the permission channel, and the two must not disagree.
  if (code.contains('permission') ||
      code.contains('denied') ||
      code.contains('restricted')) {
    // The plugin reports these only after the system has already answered, so
    // an in-app retry cannot show the prompt again: offer Settings.
    return const Failure.permission(
      kind: PermissionKind.camera,
      permanentlyDenied: true,
    );
  }

  return Failure.camera(
    inUseByAnotherApp: code.contains('inuse') || code.contains('busy'),
    debugDetail: '${error.code}: ${error.description}',
  );
}

/// A [ScannerRepository] that captures nothing and touches no device.
///
/// For tests, previews and goldens. Writes a small placeholder file per capture
/// so the disk-first rule is genuinely exercised — a fake that returned a path
/// to nothing would let a bug that never writes the file pass every test.
class FakeScannerRepository implements ScannerRepository {
  /// Creates a fake writing captures into [directory].
  ///
  /// When [directory] is null nothing is written and the returned paths are
  /// synthetic, which suits a preview that only needs a page count.
  FakeScannerRepository({this.directory, IdGenerator? ids, this.imageBytes})
    : _ids = ids ?? SequentialIdGenerator(prefix: 'capture');

  /// Where captures are written, when anywhere.
  final Directory? directory;

  /// The bytes each capture writes.
  ///
  /// Defaults to a single byte, which is enough to prove the disk-first rule —
  /// the file exists before the capture is returned — and is all a widget test
  /// or a preview needs.
  ///
  /// An end-to-end flow passes a real fixture image instead, because it goes on
  /// to *compose a PDF* from these captures: a placeholder byte is not a
  /// decodable image, and generation fails on it with "the PDF could not be
  /// processed" — which looks exactly like a product bug and is not one.
  final List<int>? imageBytes;

  final IdGenerator _ids;

  /// Fails [initialise] with this failure when set.
  Failure? initialiseFailure;

  /// Holds [initialise] open until completed, when set.
  ///
  /// A real camera takes long enough to open that the screen asking for it can
  /// be closed first. A test completes this after closing to stand in that gap.
  Completer<void>? initialiseGate;

  /// How many initialisations were abandoned because the caller had gone.
  int cancelledInitialisations = 0;

  /// Fails [requestCameraAccess] with this failure when set.
  Failure? cameraAccessFailure;

  /// How many times [requestCameraAccess] was called.
  int cameraAccessRequestCount = 0;

  /// How many times [hasCameraAccess] was called.
  int cameraAccessCheckCount = 0;

  // Granted exactly when a request would succeed: clearing
  // [cameraAccessFailure] is how a test grants access "in Settings".
  @override
  Future<bool> hasCameraAccess() async {
    cameraAccessCheckCount++;
    return cameraAccessFailure == null;
  }

  @override
  Future<Result<void>> requestCameraAccess() async {
    cameraAccessRequestCount++;
    final failure = cameraAccessFailure;
    return failure == null
        ? const Result<void>.success(null)
        : Result<void>.failure(failure);
  }

  /// Fails [capture] with this failure when set.
  Failure? captureFailure;

  /// Holds [capture] open until completed, when set.
  ///
  /// A real shutter takes about a second, in which the user can still press
  /// Cancel. A test completes this afterwards to stand in that gap.
  Completer<void>? captureGate;

  /// The pixel size every capture reports, overriding the default.
  ///
  /// By default a capture reports the dimensions of the resolution the camera
  /// was opened at — a camera that honoured the request — or nothing when it
  /// was opened at the plugin maximum. Set this to model a plugin that
  /// silently delivered another size.
  (int, int)? actualSizeOverride;

  /// Every capture this fake produced, in order.
  final List<CaptureResult> captures = [];

  /// Resolutions requested at each initialisation, including null for maximum.
  final List<SupportedCameraResolution?> requestedResolutions = [];

  /// How many times [dispose] was called.
  ///
  /// The spec requires the camera to be released on every exit path, and a
  /// counter is how a test proves it happened exactly once per path.
  int disposeCount = 0;

  bool _ready = false;
  bool _torchOn = false;
  SupportedCameraResolution? _openResolution;

  @override
  bool get isReady => _ready;

  @override
  bool get isTorchOn => _torchOn;

  @override
  Future<Result<void>> initialise({
    SupportedCameraResolution? resolution,
    bool Function()? isCancelled,
  }) async {
    // Mirrors the real adapter's contract: an unchanged request on an open
    // camera is a no-op, so it is not recorded as an initialisation.
    if (_ready && _openResolution == resolution) {
      return const Result<void>.success(null);
    }
    requestedResolutions.add(resolution);
    if (initialiseGate case final gate?) await gate.future;
    if (initialiseFailure != null) {
      return Result<void>.failure(initialiseFailure!);
    }
    // As the real adapter: a caller that left while the camera was opening
    // gets a cancellation, and the camera is not left open behind it.
    if (isCancelled?.call() ?? false) {
      cancelledInitialisations++;
      return const Result<void>.failure(Failure.cancelled());
    }
    _ready = true;
    _openResolution = resolution;
    return const Result<void>.success(null);
  }

  @override
  Future<Result<CaptureResult>> capture() async {
    if (captureGate case final gate?) await gate.future;
    if (captureFailure != null) {
      return Result<CaptureResult>.failure(captureFailure!);
    }
    if (!_ready) {
      return const Result<CaptureResult>.failure(
        Failure.camera(debugDetail: 'capture before initialise'),
      );
    }

    final id = PageId(_ids.generate());
    final path = directory == null
        ? '/scan/${id.value}.jpg'
        : '${directory!.path}/${id.value}.jpg';

    if (directory != null) {
      // Content, so a test can assert the file exists and a caller that forgets
      // to write is caught rather than silently passing.
      await File(path).writeAsBytes(imageBytes ?? const [0]);
    }

    final size =
        actualSizeOverride ??
        switch (_openResolution) {
          final SupportedCameraResolution open => (open.width, open.height),
          null => null,
        };
    final result = CaptureResult(
      id: id,
      imagePath: path,
      actualWidth: size?.$1,
      actualHeight: size?.$2,
    );
    captures.add(result);
    return Result<CaptureResult>.success(result);
  }

  @override
  Future<Result<void>> setTorch({required bool on}) async {
    if (!_ready) {
      return const Result<void>.failure(
        Failure.camera(debugDetail: 'torch before initialise'),
      );
    }
    _torchOn = on;
    return const Result<void>.success(null);
  }

  @override
  Future<Result<void>> dispose() async {
    disposeCount++;
    _ready = false;
    _torchOn = false;
    return const Result<void>.success(null);
  }
}

/// A [ScanStagingArea] in a temporary directory, for tests.
class FakeScanStagingArea implements ScanStagingArea {
  /// Creates a staging area over [_directory].
  const FakeScanStagingArea(this._directory);

  final Directory _directory;

  @override
  Future<Result<Directory>> directory() async =>
      Result<Directory>.success(_directory);

  @override
  Future<Result<void>> clear() async {
    if (_directory.existsSync()) {
      await _directory.delete(recursive: true);
    }
    return const Result<void>.success(null);
  }
}
