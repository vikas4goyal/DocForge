import 'dart:io';

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/permissions/permission_service.dart';
import 'package:doc_scanly/core/storage/public_storage/media_store_channel.dart';
import 'package:doc_scanly/core/storage/public_storage/media_store_public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_storage_factory.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'media_store_public_file_store_test.dart' show FakeMediaStoreChannel;

/// Storage access on Android 9 and earlier.
///
/// Those versions reach the library folder through the filesystem, which needs
/// the legacy storage permission. Nothing used to request it, so every save and
/// listing failed there. These tests pin down that the store now asks, that it
/// asks before touching the folder, and that later versions are never asked.
void main() {
  late FakeMediaStoreChannel channel;
  late Directory cache;

  setUp(() async {
    channel = FakeMediaStoreChannel();
    cache = await Directory.systemTemp.createTemp('docscanly_permission_');
  });

  tearDown(() async {
    if (cache.existsSync()) await cache.delete(recursive: true);
  });

  MediaStorePublicFileStore storeAsking(StoragePermissionRequest? request) =>
      MediaStorePublicFileStore(
        channel: channel,
        cacheDirectory: cache,
        requestStoragePermission: request,
      );

  group('a device that needs no permission', () {
    test('is never asked, and initialises as before', () async {
      var asked = 0;
      final store = storeAsking(() async {
        asked++;
        return const Result<void>.success(null);
      });

      final result = await store.initialise();

      expect(result.isSuccess, isTrue);
      expect(asked, 0);
      expect(channel.storagePermissionChecks, 1);
      expect(channel.calls.map((call) => call.method), [
        'migrateLegacyLibrary',
        'createFolder',
      ]);
    });

    test('initialises without anyone to ask', () async {
      final result = await storeAsking(null).initialise();

      expect(result.isSuccess, isTrue);
      expect(channel.hasCallTo('createFolder'), isTrue);
    });
  });

  group('a device missing the permission', () {
    setUp(() => channel.storagePermissionMissing = true);

    test('is asked before anything touches the folder', () async {
      final callsWhenAsked = <int>[];
      final store = storeAsking(() async {
        callsWhenAsked.add(channel.calls.length);
        return const Result<void>.success(null);
      });

      final result = await store.initialise();

      expect(result.isSuccess, isTrue);
      // Asked once, at a moment when no folder operation had been sent.
      expect(callsWhenAsked, [0]);
      expect(channel.calls.map((call) => call.method), [
        'migrateLegacyLibrary',
        'createFolder',
      ]);
    });

    test('a refusal is a permission failure and nothing else runs', () async {
      final store = storeAsking(
        () async => const Result<void>.failure(
          Failure.permission(kind: PermissionKind.files),
        ),
      );

      final result = await store.initialise();

      expect(
        result.failureOrNull,
        const Failure.permission(kind: PermissionKind.files),
      );
      expect(channel.calls, isEmpty);
    });

    test('a permanent refusal stays permanent', () async {
      // The difference decides whether the user is offered a retry or the
      // system settings screen, so it must survive the trip through the store.
      final store = storeAsking(
        () async => const Result<void>.failure(
          Failure.permission(
            kind: PermissionKind.files,
            permanentlyDenied: true,
          ),
        ),
      );

      final failure = (await store.initialise()).failureOrNull;

      expect(failure, isA<PermissionFailure>());
      expect((failure! as PermissionFailure).permanentlyDenied, isTrue);
      expect(channel.calls, isEmpty);
    });

    test('with nobody to ask, it reports the missing permission', () async {
      final failure = (await storeAsking(null).initialise()).failureOrNull;

      expect(failure, isA<PermissionFailure>());
      final refusal = failure! as PermissionFailure;
      expect(refusal.kind, PermissionKind.files);
      expect(refusal.permanentlyDenied, isFalse);
      expect(channel.calls, isEmpty);
    });

    test('a request that throws is a failure, not a crash', () async {
      final store = storeAsking(() async => throw StateError('no activity'));

      final result = await store.initialise();

      expect(result.failureOrNull, isA<UnexpectedFailure>());
      expect(channel.calls, isEmpty);
    });
  });

  test('a check the host cannot answer fails initialise', () async {
    channel.failures['needsStoragePermission'] = const MediaStoreException(
      'io_error',
      'boom',
    );
    var asked = 0;
    final store = storeAsking(() async {
      asked++;
      return const Result<void>.success(null);
    });

    final result = await store.initialise();

    expect(result.failureOrNull, isA<StorageFailure>());
    expect(asked, 0);
    expect(channel.calls, isEmpty);
  });

  group('wired to the permission service', () {
    MediaStorePublicFileStore storeWith(PermissionService permissions) {
      final built =
          buildPublicFileStore(
                documentsDirectory: cache,
                cacheDirectory: cache,
                isAndroid: true,
                permissions: permissions,
              )
              as MediaStorePublicFileStore;

      // The factory's store talks to the real host, so its request is moved
      // onto a store over the fake channel to see what it does.
      return storeAsking(built.requestStoragePermission);
    }

    setUp(() => channel.storagePermissionMissing = true);

    test('the factory leaves the request out when given no service', () {
      final built =
          buildPublicFileStore(
                documentsDirectory: cache,
                cacheDirectory: cache,
                isAndroid: true,
              )
              as MediaStorePublicFileStore;

      expect(built.requestStoragePermission, isNull);
    });

    test('accepting the prompt lets initialise go ahead', () async {
      final permissions = FakePermissionService(
        defaultState: PermissionState.denied,
        grantOnRequest: true,
      );

      final result = await storeWith(permissions).initialise();

      expect(result.isSuccess, isTrue);
      expect(permissions.requestCallCount, 1);
      expect(
        await permissions.status(PermissionKind.files),
        PermissionState.granted,
      );
      expect(channel.hasCallTo('createFolder'), isTrue);
    });

    test('declining the prompt is a files permission failure', () async {
      final permissions = FakePermissionService(
        defaultState: PermissionState.denied,
      );

      final result = await storeWith(permissions).initialise();

      expect(
        result.failureOrNull,
        const Failure.permission(kind: PermissionKind.files),
      );
      expect(channel.calls, isEmpty);
    });

    test('"do not ask again" is reported as permanent', () async {
      final permissions = FakePermissionService(
        defaultState: PermissionState.permanentlyDenied,
      );

      final result = await storeWith(permissions).initialise();

      expect(
        result.failureOrNull,
        const Failure.permission(
          kind: PermissionKind.files,
          permanentlyDenied: true,
        ),
      );
    });

    test('a device that needs nothing never reaches the service', () async {
      channel.storagePermissionMissing = false;
      final permissions = FakePermissionService(
        defaultState: PermissionState.denied,
      );

      final result = await storeWith(permissions).initialise();

      expect(result.isSuccess, isTrue);
      expect(permissions.requestCallCount, 0);
    });
  });

  group('MediaStoreChannel.needsStoragePermission', () {
    const methodChannel = MethodChannel('docscanly_test/media_store');
    const mediaStore = MediaStoreChannel(methodChannel);

    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(methodChannel, null));

    test('asks the host by the name the host answers to', () async {
      final asked = <String>[];
      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        asked.add(call.method);
        return true;
      });

      expect(await mediaStore.needsStoragePermission(), isTrue);
      expect(asked, ['needsStoragePermission']);
    });

    test('an empty answer means nothing is missing', () async {
      messenger.setMockMethodCallHandler(methodChannel, (call) async => null);

      expect(await mediaStore.needsStoragePermission(), isFalse);
    });

    test('a host error surfaces as a MediaStoreException', () async {
      messenger.setMockMethodCallHandler(
        methodChannel,
        (call) async => throw PlatformException(code: 'io_error'),
      );

      expect(
        mediaStore.needsStoragePermission(),
        throwsA(isA<MediaStoreException>()),
      );
    });
  });
}
