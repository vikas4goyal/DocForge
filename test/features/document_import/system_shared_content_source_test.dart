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
import 'package:doc_scanly/features/document_import/infrastructure/repositories/platform_import_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

SharedMediaFile _shared(String path, {String? mimeType}) =>
    SharedMediaFile(path: path, type: SharedMediaType.file, mimeType: mimeType);

void main() {
  late StreamController<List<SharedMediaFile>> platform;
  late SystemSharedContentSource source;

  /// Builds the source over a plugin whose launch payload is [launch].
  void start({List<SharedMediaFile> launch = const []}) {
    platform = StreamController<List<SharedMediaFile>>.broadcast();
    ReceiveSharingIntent.setMockValues(
      initialMedia: launch,
      mediaStream: platform.stream,
    );
    source = SystemSharedContentSource();
  }

  /// Delivers [files] as the platform would, and lets the event land.
  Future<void> share(List<SharedMediaFile> files) async {
    platform.add(files);
    await Future<void>.delayed(Duration.zero);
  }

  Future<List<String>> pending() async =>
      (await source.pending() as Success<List<String>>).value;

  tearDown(() async {
    await source.dispose();
    await platform.close();
  });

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
