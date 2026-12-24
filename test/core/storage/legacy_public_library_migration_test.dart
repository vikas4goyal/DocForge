import 'dart:io';

import 'package:doc_scanly/core/storage/legacy_public_library_migration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory documents;

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('docscanly_brand_');
  });

  tearDown(() async {
    if (documents.existsSync()) await documents.delete(recursive: true);
  });

  test(
    'copies active and Trash trees, verifies, then removes source',
    () async {
      final oldRoot = Directory('${documents.path}/DocForge');
      File('${oldRoot.path}/Folder/a.pdf')
        ..createSync(recursive: true)
        ..writeAsStringSync('active');
      File('${oldRoot.path}/.docforge-trash/t/a.pdf')
        ..createSync(recursive: true)
        ..writeAsStringSync('trash');

      final report = await LegacyPublicLibraryMigration(documents).run();

      expect(report.copiedFiles, 2);
      expect(report.removedSource, isTrue);
      expect(
        File('${documents.path}/DocScanly/Folder/a.pdf').readAsStringSync(),
        'active',
      );
      expect(
        File(
          '${documents.path}/DocScanly/.docscanly-trash/t/a.pdf',
        ).readAsStringSync(),
        'trash',
      );
    },
  );

  test('restart adopts an already verified copy without duplication', () async {
    final source = File('${documents.path}/DocForge/a.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('same');
    File('${documents.path}/DocScanly/a.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('same');

    final report = await LegacyPublicLibraryMigration(documents).run();

    expect(report.copiedFiles, 0);
    expect(source.existsSync(), isFalse);
    expect(
      Directory('${documents.path}/DocScanly').listSync().whereType<File>(),
      hasLength(1),
    );
  });

  test(
    'different collision payloads are both preserved deterministically',
    () async {
      File('${documents.path}/DocForge/a.pdf')
        ..createSync(recursive: true)
        ..writeAsStringSync('legacy');
      File('${documents.path}/DocScanly/a.pdf')
        ..createSync(recursive: true)
        ..writeAsStringSync('current');

      await LegacyPublicLibraryMigration(documents).run();

      expect(
        File('${documents.path}/DocScanly/a.pdf').readAsStringSync(),
        'current',
      );
      expect(
        File('${documents.path}/DocScanly/a (legacy 1).pdf').readAsStringSync(),
        'legacy',
      );
    },
  );

  test('missing source is a successful no-op', () async {
    final report = await LegacyPublicLibraryMigration(documents).run();

    expect(report.copiedFiles, 0);
    expect(report.removedSource, isTrue);
  });

  test('Trash manifest keeps original path and expiry metadata', () async {
    const manifest =
        '{"originalRelativePath":"Receipts/a.pdf",'
        '"expiresAt":"2026-09-03T00:00:00.000Z"}';
    File('${documents.path}/DocForge/.docforge-trash/trash-1/manifest.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(manifest);

    await LegacyPublicLibraryMigration(documents).run();

    expect(
      File(
        '${documents.path}/DocScanly/.docscanly-trash/trash-1/manifest.json',
      ).readAsStringSync(),
      manifest,
    );
  });

  // The copy used to be written straight onto the document's name, so a run
  // killed part-way left a cut-short file there, and the next run kept it.
  test('nothing appears under a document name before it is whole', () async {
    File('${documents.path}/DocForge/Folder/a.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('legacy');
    // What an interrupted earlier run leaves behind now: a working copy
    // under a dot-name, never a partial `a.pdf`.
    final leftover =
        File('${documents.path}/DocScanly/Folder/.docscanly-5.part')
          ..createSync(recursive: true)
          ..writeAsStringSync('leg');

    final report = await LegacyPublicLibraryMigration(documents).run();

    expect(report.copiedFiles, 1);
    expect(report.failedFiles, 0);
    final folder = Directory('${documents.path}/DocScanly/Folder');
    expect(File('${folder.path}/a.pdf').readAsStringSync(), 'legacy');
    expect(
      folder.listSync().map((entity) => entity.uri.pathSegments.last),
      unorderedEquals(['a.pdf', leftover.uri.pathSegments.last]),
      reason: 'no "(legacy 1)" duplicate and no working copy of this run',
    );
  });

  // Startup awaits this. A throw here showed "couldn't finish starting" on
  // every launch for as long as the cause lasted.
  test('a payload that cannot be moved is left alone and the rest '
      'still move', () async {
    final unreadable = File('${documents.path}/DocForge/locked.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('locked');
    File('${documents.path}/DocForge/open.pdf').writeAsStringSync('open');
    await Process.run('chmod', ['000', unreadable.path]);
    addTearDown(() => Process.run('chmod', ['600', unreadable.path]));

    final report = await LegacyPublicLibraryMigration(documents).run();

    expect(report.copiedFiles, 1);
    expect(report.failedFiles, 1);
    expect(report.removedSource, isFalse);
    expect(unreadable.existsSync(), isTrue);
    expect(
      Directory(
        '${documents.path}/DocScanly',
      ).listSync().map((entity) => entity.uri.pathSegments.last),
      ['open.pdf'],
    );
  });

  test('a run that cannot even begin reports it instead of throwing', () async {
    final source = File('${documents.path}/DocForge/a.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('legacy');
    // Something that is not a folder already has the library's name.
    File('${documents.path}/DocScanly').writeAsStringSync('in the way');

    final report = await LegacyPublicLibraryMigration(documents).run();

    expect(report.copiedFiles, 0);
    expect(report.failedFiles, greaterThan(0));
    expect(report.removedSource, isFalse);
    expect(source.readAsStringSync(), 'legacy');
  });

  test('the retry after a failed run finishes the move', () async {
    final unreadable = File('${documents.path}/DocForge/a.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('legacy');
    await Process.run('chmod', ['000', unreadable.path]);
    await LegacyPublicLibraryMigration(documents).run();
    await Process.run('chmod', ['600', unreadable.path]);

    final report = await LegacyPublicLibraryMigration(documents).run();

    expect(report.copiedFiles, 1);
    expect(report.failedFiles, 0);
    expect(report.removedSource, isTrue);
    expect(
      File('${documents.path}/DocScanly/a.pdf').readAsStringSync(),
      'legacy',
    );
  });
}
