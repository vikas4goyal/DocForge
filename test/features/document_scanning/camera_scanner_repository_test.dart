/// Tier 1 — the real camera adapter, against the plugin's platform channel.
///
/// The fake scanner mirrors the adapter's contract, so the Cubit tests prove
/// what the Cubit does with it. They cannot prove the adapter keeps the
/// contract: that every controller it creates is either adopted or released.
/// A controller that is neither holds the camera until the process ends, with
/// nothing left in the application that knows it exists.
library;

import 'dart:io';

import 'package:doc_scanly/core/contracts/models/camera_resolution.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/permissions/permission_service.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_scanning/infrastructure/camera_scanner_repository.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const cameraChannel = MethodChannel('plugins.flutter.io/camera');

  // Never reused between tests. The plugin's platform object outlives each
  // test, and a camera that failed to open leaves it still listening for that
  // id's "opened" event; a later test reusing the id would wake it.
  var nextCameraId = 0;

  late Directory workspace;
  late List<int> created;
  late List<int> disposed;

  /// What the platform does when asked to open a camera. Returning normally
  /// opens it; throwing refuses.
  late void Function(int cameraId) onInitialize;

  /// Tells the plugin the camera with [cameraId] has finished opening, as the
  /// platform side does once the session is running.
  Future<void> reportOpened(int cameraId) =>
      binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter.io/cameraPlugin/camera$cameraId',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('initialized', <String, Object?>{
            'previewWidth': 1920.0,
            'previewHeight': 1080.0,
            'exposureMode': 'auto',
            'exposurePointSupported': true,
            'focusMode': 'auto',
            'focusPointSupported': true,
          }),
        ),
        (_) {},
      );

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('docscanly_camera_adapter');
    created = [];
    disposed = [];
    onInitialize = (_) {};

    binding.defaultBinaryMessenger.setMockMethodCallHandler(cameraChannel, (
      call,
    ) async {
      switch (call.method) {
        case 'availableCameras':
          return [
            <String, Object?>{
              'name': 'rear',
              'lensFacing': 'back',
              'sensorOrientation': 90,
            },
          ];
        case 'create':
          created.add(++nextCameraId);
          return <String, Object?>{'cameraId': created.last};
        case 'initialize':
          final cameraId = (call.arguments as Map)['cameraId'] as int;
          onInitialize(cameraId);
          await reportOpened(cameraId);
          return <String, Object?>{};
        case 'dispose':
          disposed.add((call.arguments as Map)['cameraId'] as int);
          return null;
      }
      return null;
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      cameraChannel,
      null,
    );
    if (workspace.existsSync()) workspace.deleteSync(recursive: true);
  });

  CameraScannerRepository build() => CameraScannerRepository(
    FakePermissionService(),
    FakeScanStagingArea(workspace),
    SequentialIdGenerator(prefix: 'page'),
  );

  test('opens the camera and holds on to it', () async {
    final repository = build();

    final opened = await repository.initialise();

    expect(opened.isSuccess, isTrue);
    expect(repository.isReady, isTrue);
    expect(disposed, isEmpty);

    await repository.dispose();
    expect(disposed, created);
    expect(repository.isReady, isFalse);
  });

  test('a camera that fails to open is released, not abandoned', () async {
    onInitialize = (_) =>
        throw PlatformException(code: 'cameraUnavailable', message: 'in use');
    final repository = build();

    final opened = await repository.initialise();

    expect(opened.failureOrNull, isA<CameraFailure>());
    // The controller that failed was created, so the platform holds a camera
    // for it. It was never the adapter's current controller, so the ordinary
    // teardown could not reach it — and it stayed held.
    expect(created, hasLength(1));
    expect(disposed, created);
    expect(repository.isReady, isFalse);
  });

  test('a retry after a failure leaves exactly one camera held', () async {
    var attempts = 0;
    onInitialize = (_) {
      if (++attempts == 1) {
        throw PlatformException(code: 'cameraUnavailable', message: 'in use');
      }
    };
    final repository = build();

    expect((await repository.initialise()).isFailure, isTrue);
    expect((await repository.initialise()).isSuccess, isTrue);

    expect(created, hasLength(2));
    expect(disposed, [created.first]);
    expect(repository.isReady, isTrue);
    await repository.dispose();
  });

  test('a caller that has gone by the time the camera opens does not leave '
      'it open', () async {
    var gone = false;
    // The screen is closed while the platform is still opening the camera.
    onInitialize = (_) => gone = true;
    final repository = build();

    final opened = await repository.initialise(isCancelled: () => gone);

    expect(opened.failureOrNull, isA<CancelledFailure>());
    // Opened after the screen's own release had already run and found nothing
    // to release. Adopting it would leave the camera on with nobody left to
    // turn it off.
    expect(created, hasLength(1));
    expect(disposed, created);
    expect(repository.isReady, isFalse);
  });

  test('a caller that has gone before the camera is asked for opens '
      'nothing', () async {
    final repository = build();

    final opened = await repository.initialise(isCancelled: () => true);

    expect(opened.failureOrNull, isA<CancelledFailure>());
    expect(created, isEmpty);
  });

  test(
    'a cancelled open does not release a camera someone else holds',
    () async {
      final repository = build();
      await repository.initialise();
      expect(repository.isReady, isTrue);

      // A stale request for a different size, from a screen that has gone,
      // arriving after the next screen has opened the camera for itself.
      final stale = await repository.initialise(
        resolution: SupportedCameraResolution(
          tier: CameraResolutionTier.hd720,
          width: 1280,
          height: 720,
        ),
        isCancelled: () => true,
      );

      // Abandoned before it touched anything: the camera the other screen is
      // using is still open and still theirs.
      expect(stale.failureOrNull, isA<CancelledFailure>());
      expect(repository.isReady, isTrue);
      expect(disposed, isEmpty);
      await repository.dispose();
    },
  );
}
