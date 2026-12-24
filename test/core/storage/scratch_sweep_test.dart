import 'dart:io';

import 'package:doc_scanly/core/storage/scratch_sweep.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory cache;

  setUp(() {
    cache = Directory.systemTemp.createTempSync('scratch_sweep');
  });

  tearDown(() {
    if (cache.existsSync()) cache.deleteSync(recursive: true);
  });

  test('removes files and folders left by an interrupted run', () async {
    final working = Directory('${cache.path}/working')..createSync();
    File('${working.path}/decrypted-page.pdf').writeAsStringSync('page');
    File('${working.path}/nested/candidate.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('candidate');

    final removed = await emptyScratchDirectories([working]);

    expect(removed, 2);
    expect(working.existsSync(), isTrue);
    expect(working.listSync(), isEmpty);
  });

  test('leaves everything outside the named folders alone', () async {
    final working = Directory('${cache.path}/working')..createSync();
    File('${working.path}/left-over.pdf').writeAsStringSync('x');
    final kept = File('${cache.path}/thumbnails/a.png')
      ..createSync(recursive: true)
      ..writeAsStringSync('thumbnail');

    await emptyScratchDirectories([working]);

    expect(kept.existsSync(), isTrue);
  });

  test('a folder that does not exist yet is not an error', () async {
    final removed = await emptyScratchDirectories([
      Directory('${cache.path}/never-created'),
    ]);

    expect(removed, 0);
  });

  group('removeStaleScratchEntries', () {
    test('the age limit decides what counts as left over', () async {
      final inbox = Directory('${cache.path}/shared_inbox')..createSync();
      final old = Directory('${inbox.path}/old')..createSync();
      File('${old.path}/Statement.pdf').writeAsStringSync('old');
      final fresh = Directory('${inbox.path}/fresh')..createSync();
      File('${fresh.path}/Invoice.pdf').writeAsStringSync('fresh');

      // Judged from two days ahead with a three-day limit, both are recent.
      final ahead = DateTime.now().add(const Duration(days: 2));
      expect(
        await removeStaleScratchEntries(
          [inbox],
          olderThan: const Duration(days: 3),
          now: ahead,
        ),
        0,
      );
      expect(old.existsSync(), isTrue);

      // With a one-day limit both are now older than it, so both go.
      final removed = await removeStaleScratchEntries(
        [inbox],
        olderThan: const Duration(days: 1),
        now: ahead,
      );

      expect(removed, 2);
      expect(inbox.existsSync(), isTrue);
    });

    test('a share that has only just been copied in is left alone', () async {
      final inbox = Directory('${cache.path}/shared_inbox')..createSync();
      final fresh = File('${inbox.path}/fresh/Invoice.pdf')
        ..createSync(recursive: true)
        ..writeAsStringSync('fresh');

      final removed = await removeStaleScratchEntries([
        inbox,
      ], olderThan: const Duration(days: 1));

      expect(removed, 0);
      expect(fresh.existsSync(), isTrue);
    });

    test('a folder that does not exist yet is not an error', () async {
      final removed = await removeStaleScratchEntries([
        Directory('${cache.path}/never-created'),
      ], olderThan: const Duration(days: 1));

      expect(removed, 0);
    });
  });
}
