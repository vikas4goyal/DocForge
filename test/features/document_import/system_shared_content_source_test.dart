/// Tests for the share-sheet source that sits on the sharing plugin.
///
/// The plugin is replaced through its own test seam, so what runs here is the
/// real source: the queue that keeps a share nobody was listening for, what it
/// remembers about each file, and which files it is willing to delete.
library;

import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/document_import/domain/import_rules.dart';
import 'package:doc_scanly/features/document_import/infrastructure/datasource/shared_content_host_channel.dart';
import 'package:doc_scanly/features/document_import/infrastructure/repositories/platform_import_sources.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

SharedMediaFile _shared(String path, {String? mimeType}) =>
    SharedMediaFile(path: path, type: SharedMediaType.file, mimeType: mimeType);

/// Counts the reports made to the host, with no platform channel behind it.
class _RecordingHost extends SharedContentHostChannel {
  int taken = 0;
  final finished = <String>[];

  @override
  Future<void> launchShareTaken() async => taken++;

  @override
  Future<void> launchFileFinished(String path) async => finished.add(path);
}

/// A plugin whose launch payload cannot be read.
class _UnreadableLaunch extends ReceiveSharingIntent {
  @override
  Future<List<SharedMediaFile>> getInitialMedia() async =>
      throw PlatformException(code: 'unreadable');

  @override
  Stream<List<SharedMediaFile>> getMediaStream() => const Stream.empty();

  @override
  Future<dynamic> reset() async {}
}

void main() {
  late StreamController<List<SharedMediaFile>> platform;
  late SystemSharedContentSource source;
  late _RecordingHost host;

  /// Builds the source over a plugin whose launch payload is [launch].
  void start({List<SharedMediaFile> launch = const []}) {
    platform = StreamController<List<SharedMediaFile>>.broadcast();
    ReceiveSharingIntent.setMockValues(
      initialMedia: launch,
      mediaStream: platform.stream,
    );
    host = _RecordingHost();
    source = SystemSharedContentSource(host: host);

    // Registered here and not in a tearDown for the whole file: a test that
    // never starts a source has none to dispose of.
    addTearDown(() async {
      await source.dispose();
      await platform.close();
    });
  }

  /// Delivers [files] as the platform would, and lets the event land.
  Future<void> share(List<SharedMediaFile> files) async {
    platform.add(files);
    await Future<void>.delayed(Duration.zero);
  }

  Future<List<String>> pending() async =>
      (await source.pending() as Success<List<String>>).value;

  group('a share that arrives while nobody is listening', () {
    test('is kept, and handed over by the next pending()', () async {
      // The regression: with the app lock on, Home is replaced by the unlock
      // screen whenever the app is backgrounded, so the share arrived with no
      // listener, was dropped by the broadcast stream and never imported.
      start();

      await share([_shared('/inbox/1/a.pdf')]);

      expect(await pending(), ['/inbox/1/a.pdf']);
    });

    test('is handed over once only', () async {
      start();
      await share([_shared('/inbox/1/a.pdf')]);

      await pending();

      expect(await pending(), isEmpty);
    });

    test('is kept after a listener has come and gone', () async {
      start();
      final subscription = source.incoming.listen((_) {});
      await subscription.cancel();

      await share([_shared('/inbox/1/a.pdf')]);

      expect(await pending(), ['/inbox/1/a.pdf']);
    });

    test('comes after the launch payload, oldest first', () async {
      start(launch: [_shared('/inbox/0/launch.pdf')]);

      await share([_shared('/inbox/1/a.pdf')]);
      await share([_shared('/inbox/2/b.pdf')]);

      expect(await pending(), [
        '/inbox/0/launch.pdf',
        '/inbox/1/a.pdf',
        '/inbox/2/b.pdf',
      ]);
    });
  });

  group('a share that arrives while somebody is listening', () {
    test('is delivered at once and not kept as well', () async {
      start();
      final received = <List<String>>[];
      final subscription = source.incoming.listen(received.add);
      addTearDown(subscription.cancel);

      await share([_shared('/inbox/1/a.pdf')]);

      expect(received, [
        ['/inbox/1/a.pdf'],
      ]);
      // Kept as well, it would be imported a second time on the next launch
      // of the Home screen.
      expect(await pending(), isEmpty);
    });

    test('with nothing usable in it is not delivered at all', () async {
      start();
      final received = <List<String>>[];
      final subscription = source.incoming.listen(received.add);
      addTearDown(subscription.cancel);

      await share([_shared('')]);
      await share(const []);

      expect(received, isEmpty);
    });
  });

  group('the launch payload', () {
    test('is returned by pending()', () async {
      start(launch: [_shared('/inbox/0/launch.pdf')]);

      expect(await pending(), ['/inbox/0/launch.pdf']);
    });

    test('is consumed, so a later call does not import it again', () async {
      start(launch: [_shared('/inbox/0/launch.pdf')]);

      await pending();
      await Future<void>.delayed(Duration.zero);

      expect(await pending(), isEmpty);
    });

    test('is reported to the host once its file is given back', () async {
      // Android gives a rebuilt activity its first intent again, and the host
      // drops a share from it only after hearing this. Reported on reading,
      // a PDF still waiting for its password when the process was reclaimed
      // was neither imported nor offered again.
      start(launch: [_shared('/inbox/0/launch.pdf')]);

      await pending();
      expect(host.taken, 0);

      await source.release('/inbox/0/launch.pdf');
      expect(host.taken, 1);
    });

    test('is reported once, after the last of several files', () async {
      start(launch: [_shared('/inbox/0/a.pdf'), _shared('/inbox/1/b.pdf')]);
      await pending();

      await source.release('/inbox/0/a.pdf');
      expect(host.taken, 0);

      await source.release('/inbox/1/b.pdf');
      await source.release('/inbox/1/b.pdf');
      expect(host.taken, 1);
    });

    test('is reported file by file until the last one', () async {
      // The host offers an unfinished share again after the process was
      // killed. Not told about the first file, it brings back that one too,
      // and it is imported a second time under a new name.
      start(launch: [_shared('/inbox/0/a.pdf'), _shared('/inbox/1/b.pdf')]);
      await pending();

      await source.release('/inbox/0/a.pdf');
      expect(host.finished, ['/inbox/0/a.pdf']);

      // The last one ends the share, which says all there is to say.
      await source.release('/inbox/1/b.pdf');
      expect(host.finished, ['/inbox/0/a.pdf']);
      expect(host.taken, 1);
    });

    test('is not reported by a later pending() while unfinished', () async {
      // Home asks again after every unlock, and by then the payload has been
      // read, so there is nothing new in it.
      start(launch: [_shared('/inbox/0/launch.pdf')]);
      await pending();
      await Future<void>.delayed(Duration.zero);

      expect(await pending(), isEmpty);

      expect(host.taken, 0);
    });

    test('is not reported when another share is given back', () async {
      start(launch: [_shared('/inbox/0/launch.pdf')]);
      await share([_shared('/inbox/1/later.pdf')]);
      await pending();

      await source.release('/inbox/1/later.pdf');

      expect(host.taken, 0);
      expect(host.finished, isEmpty);
    });

    test('is reported as taken on a launch with nothing shared', () async {
      // Read is read: there is nothing in the intent left to hand over.
      start();

      await pending();

      expect(host.taken, 1);
    });

    test('is not reported as taken when it could not be read', () async {
      start();
      ReceiveSharingIntent.instance = _UnreadableLaunch();
      final unread = SystemSharedContentSource(host: host);
      addTearDown(unread.dispose);

      final result = await unread.pending();

      expect(result.isFailure, isTrue);
      expect(host.taken, 0);
    });
  });

  group('SharedContentHostChannel', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    const channel = MethodChannel(SharedContentHostChannel.channelName);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('uses the names the Android host listens for', () {
      // MainActivity is written against these exact names. A rename here that
      // is not made there fails silently.
      expect(
        SharedContentHostChannel.channelName,
        'com.bruxkey.docscanly/shared_content',
      );
      expect(
        SharedContentHostChannel.launchShareTakenMethod,
        'launchShareTaken',
      );
      expect(
        SharedContentHostChannel.launchFileFinishedMethod,
        'launchFileFinished',
      );
    });

    test('tells the host', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });

      await const SharedContentHostChannel().launchShareTaken();

      expect(calls, ['launchShareTaken']);
    });

    test('names the file that is finished', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });

      await const SharedContentHostChannel().launchFileFinished('/inbox/0/a');

      expect(calls.single.method, 'launchFileFinished');
      expect(calls.single.arguments, '/inbox/0/a');
    });

    test('does not fail on a host with nothing listening', () async {
      await expectLater(
        const SharedContentHostChannel().launchShareTaken(),
        completes,
      );
    });

    test('does not fail when the host reports an error', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(code: 'unavailable'),
      );

      await expectLater(
        const SharedContentHostChannel().launchShareTaken(),
        completes,
      );
    });
  });

  group('what the sender said a file is', () {
    test('is remembered for a launch payload', () async {
      start(
        launch: [_shared('/inbox/0/Statement', mimeType: 'application/pdf')],
      );

      await pending();

      expect(source.mimeTypeOf('/inbox/0/Statement'), 'application/pdf');
    });

    test('is remembered for a share while running', () async {
      start();

      await share([_shared('/inbox/1/IMG_1', mimeType: 'image/jpeg')]);

      expect(source.mimeTypeOf('/inbox/1/IMG_1'), 'image/jpeg');
    });

    test('is unknown for a path that was never shared', () {
      start();

      expect(source.mimeTypeOf('/somewhere/else.pdf'), isNull);
    });

    test('is forgotten once the file has been given back', () async {
      start();
      await share([_shared('/inbox/1/IMG_1', mimeType: 'image/jpeg')]);

      await source.release('/inbox/1/IMG_1');

      expect(source.mimeTypeOf('/inbox/1/IMG_1'), isNull);
    });
  });

  group('giving a file back', () {
    late Directory cache;

    setUp(() => cache = Directory.systemTemp.createTempSync('inbox_test'));
    tearDown(() {
      if (cache.existsSync()) cache.deleteSync(recursive: true);
    });

    File write(String relativePath) => File('${cache.path}/$relativePath')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('%PDF');

    test('deletes an inbox copy together with its own directory', () async {
      start();
      const inbox = ImportRules.sharedInboxDirectoryName;
      final copy = write('$inbox/5f0c/Statement.pdf');
      final neighbour = write('$inbox/77aa/Other.pdf');

      await source.release(copy.path);

      expect(copy.parent.existsSync(), isFalse);
      // Only that item: another share's copy may still be mid-import.
      expect(neighbour.existsSync(), isTrue);
    });

    test('leaves alone a file that is not an inbox copy', () async {
      // Called for every path an import was handed. On iOS, or for a path
      // that came from anywhere else, that is a file we have no business
      // deleting.
      start();
      final elsewhere = write('Documents/Statement.pdf');
      final sibling = write('Documents/Keep.pdf');

      await source.release(elsewhere.path);

      expect(elsewhere.existsSync(), isTrue);
      expect(sibling.existsSync(), isTrue);
    });

    test('leaves alone a file sitting directly in the inbox folder', () async {
      // Deleting "its directory" here would delete the inbox itself, and
      // every other share's copy with it.
      start();
      const inbox = ImportRules.sharedInboxDirectoryName;
      final loose = write('$inbox/loose.pdf');
      final copy = write('$inbox/5f0c/Statement.pdf');

      await source.release(loose.path);

      expect(loose.existsSync(), isTrue);
      expect(copy.existsSync(), isTrue);
    });

    test('does nothing for a copy that is already gone', () async {
      start();
      const inbox = ImportRules.sharedInboxDirectoryName;

      await expectLater(
        source.release('${cache.path}/$inbox/gone/Statement.pdf'),
        completes,
      );
    });
  });
}
