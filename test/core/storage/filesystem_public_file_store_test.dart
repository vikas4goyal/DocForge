import 'dart:io';

import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/storage/public_storage/filesystem_public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory container;
  late FilesystemPublicFileStore store;

  setUp(() async {
    container = await Directory.systemTemp.createTemp('docscanly_public_');
    store = FilesystemPublicFileStore(container);
    await store.initialise();
  });

  tearDown(() async {
    if (container.existsSync()) await container.delete(recursive: true);
  });

  Directory root() => Directory('${container.path}/DocScanly');

  /// Writes a throwaway source file the store can copy in.
  Future<String> sourceFile(
    String name, {
    String contents = 'pdf-bytes',
  }) async {
    final file = File('${container.path}/$name');
    await file.writeAsString(contents);
    return file.path;
  }

  group('initialise', () {
    test('creates the library folder', () {
      expect(root().existsSync(), isTrue);
    });

    test('succeeds when the folder already exists', () async {
      final result = await store.initialise();

      expect(result.isSuccess, isTrue);
      expect(root().existsSync(), isTrue);
    });
  });

  test('atRoot uses the supplied directory directly', () async {
    final cloudRoot = Directory('${container.path}/iCloud/Documents');
    final cloudStore = FilesystemPublicFileStore.atRoot(cloudRoot);

    await cloudStore.initialise();

    expect(cloudRoot.existsSync(), isTrue);
    expect(Directory('${cloudRoot.path}/DocScanly').existsSync(), isFalse);
  });

  group('createFile', () {
    final path = LibraryPath.parse('Tax/Receipt.pdf');
    File onDisk() => File('${root().path}/Tax/Receipt.pdf');

    test('copies the source, creating missing parents', () async {
      final result = await store.createFile(path, await sourceFile('in.pdf'));

      expect(result.valueOrNull!.path, path);
      expect(onDisk().readAsStringSync(), 'pdf-bytes');
    });

    test('keeps whatever already has the name', () async {
      onDisk()
        ..createSync(recursive: true)
        ..writeAsStringSync('theirs');

      final result = await store.createFile(path, await sourceFile('in.pdf'));

      expect(
        (result.failureOrNull! as ValidationFailure).issue,
        ValidationIssue.duplicateDocumentName,
      );
      expect(onDisk().readAsStringSync(), 'theirs');
    });

    test('a folder of that name counts as occupied', () async {
      Directory(onDisk().path).createSync(recursive: true);

      final result = await store.createFile(path, await sourceFile('in.pdf'));

      expect(result.failureOrNull, isA<ValidationFailure>());
    });

    test('a missing source leaves nothing behind', () async {
      final result = await store.createFile(path, '${container.path}/gone');

      expect(result.failureOrNull, isA<NotFoundFailure>());
      expect(onDisk().existsSync(), isFalse);
    });

    test('a copy that fails gives the name back', () async {
      final source = await sourceFile('locked.pdf');
      await Process.run('chmod', ['000', source]);

      final result = await store.createFile(path, source);

      expect(result.isFailure, isTrue);
      expect(onDisk().existsSync(), isFalse);
    });
  });

  group('deleteCreated', () {
    final path = LibraryPath.parse('Receipt.pdf');
    File onDisk() => File('${root().path}/Receipt.pdf');

    test('deletes the file it created', () async {
      final created = await store.createFile(path, await sourceFile('in.pdf'));

      final result = await store.deleteCreated(created.valueOrNull!);

      expect(result.isSuccess, isTrue);
      expect(onDisk().existsSync(), isFalse);
    });

    test('keeps a file that has taken its place', () async {
      final created = await store.createFile(path, await sourceFile('in.pdf'));
      onDisk()
        ..deleteSync()
        // The same length, so only its age tells it apart.
        ..writeAsStringSync('new-bytes')
        ..setLastModifiedSync(DateTime.utc(2030));

      final result = await store.deleteCreated(created.valueOrNull!);

      expect(result.isSuccess, isTrue);
      expect(onDisk().readAsStringSync(), 'new-bytes');
    });

    test('succeeds when the file is already gone', () async {
      final created = await store.createFile(path, await sourceFile('in.pdf'));
      onDisk().deleteSync();

      final result = await store.deleteCreated(created.valueOrNull!);

      expect(result.isSuccess, isTrue);
    });
  });

  group('writeFile', () {
    test('copies the source into the library root', () async {
      final path = LibraryPath.parse('Receipt.pdf');

      final result = await store.writeFile(path, await sourceFile('in.pdf'));

      expect(result.isSuccess, isTrue);
      expect(
        File('${root().path}/Receipt.pdf').readAsStringSync(),
        'pdf-bytes',
      );
    });

    test('creates missing parent folders', () async {
      final path = LibraryPath.parse('Invoices/2026/Receipt.pdf');

      await store.writeFile(path, await sourceFile('in.pdf'));

      expect(
        File('${root().path}/Invoices/2026/Receipt.pdf').existsSync(),
        isTrue,
      );
    });

    test('leaves the source untouched', () async {
      final source = await sourceFile('in.pdf');

      await store.writeFile(LibraryPath.parse('Receipt.pdf'), source);

      expect(File(source).existsSync(), isTrue);
    });

    test('returns notFound when the source is missing', () async {
      final result = await store.writeFile(
        LibraryPath.parse('Receipt.pdf'),
        '${container.path}/absent.pdf',
      );

      expect(result.failureOrNull, isA<NotFoundFailure>());
    });

    test('overwrites an existing file', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      await store.writeFile(path, await sourceFile('a.pdf', contents: 'first'));

      await store.writeFile(
        path,
        await sourceFile('b.pdf', contents: 'second'),
      );

      expect(File('${root().path}/Receipt.pdf').readAsStringSync(), 'second');
    });

    test('replacing a file leaves no working copy beside it', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      await store.writeFile(path, await sourceFile('a.pdf', contents: 'first'));

      await store.writeFile(
        path,
        await sourceFile('b.pdf', contents: 'second'),
      );

      expect(root().listSync().map((entity) => entity.uri.pathSegments.last), [
        'Receipt.pdf',
      ]);
    });
  });

  group('list', () {
    test('returns files and folders of one level only', () async {
      await store.createFolder(const ['Invoices']);
      await store.writeFile(
        LibraryPath.parse('Top.pdf'),
        await sourceFile('in.pdf'),
      );
      await store.writeFile(
        LibraryPath.parse('Invoices/Nested.pdf'),
        await sourceFile('in2.pdf'),
      );

      final entries = (await store.list(const [])).valueOrNull!;

      expect(entries.map((e) => e.name).toSet(), {'Invoices', 'Top.pdf'});
      expect(
        entries.firstWhere((e) => e.name == 'Invoices').kind,
        PublicEntryKind.folder,
      );
    });

    test('reports size and modified time for files', () async {
      await store.writeFile(
        LibraryPath.parse('Receipt.pdf'),
        await sourceFile('in.pdf', contents: '12345'),
      );

      final entry = (await store.list(const [])).valueOrNull!.single;

      expect(entry.sizeBytes, 5);
      expect(entry.modifiedAt, isNotNull);
    });

    test('carries the folder segments on nested entries', () async {
      await store.writeFile(
        LibraryPath.parse('Invoices/2026/Receipt.pdf'),
        await sourceFile('in.pdf'),
      );

      final entry = (await store.list(const [
        'Invoices',
        '2026',
      ])).valueOrNull!.single;

      expect(entry.folders, ['Invoices', '2026']);
      expect(entry.path!.relative, 'Invoices/2026/Receipt.pdf');
    });

    test('skips dot-files the platform leaves behind', () async {
      File('${root().path}/.DS_Store').writeAsStringSync('junk');

      expect((await store.list(const [])).valueOrNull, isEmpty);
    });

    test('returns notFound for a folder that does not exist', () async {
      final result = await store.list(const ['Absent']);

      expect(result.failureOrNull, isA<NotFoundFailure>());
    });

    test('returns an empty list for an existing empty folder', () async {
      await store.createFolder(const ['Empty']);

      expect((await store.list(const ['Empty'])).valueOrNull, isEmpty);
    });
  });

  group('listRecursive', () {
    test('walks the whole tree with correct segments', () async {
      await store.writeFile(
        LibraryPath.parse('Top.pdf'),
        await sourceFile('a.pdf'),
      );
      await store.writeFile(
        LibraryPath.parse('Invoices/2026/Receipt.pdf'),
        await sourceFile('b.pdf'),
      );

      final entries = (await store.listRecursive(const [])).valueOrNull!;
      final files = entries.where((e) => !e.isFolder).toList();

      expect(files.map((e) => e.path!.relative).toSet(), {
        'Top.pdf',
        'Invoices/2026/Receipt.pdf',
      });
      expect(entries.where((e) => e.isFolder).map((e) => e.name).toSet(), {
        'Invoices',
        '2026',
      });
    });

    test('never exposes reserved Trash payloads', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      await store.writeFile(path, await sourceFile('trash.pdf'));
      await store.moveFileToTrash('trash-1', path);

      expect((await store.list(const [])).valueOrNull, isEmpty);
      expect((await store.listRecursive(const [])).valueOrNull, isEmpty);
      expect((await store.totalBytes()).valueOrNull, greaterThan(0));
    });
  });

  group('Trash lifecycle', () {
    test(
      'inventories and restores a recursive tree including unknown files',
      () async {
        await store.createFolder(const ['Projects', 'Empty']);
        await store.writeFile(
          LibraryPath.parse('Projects/Scan.pdf'),
          await sourceFile('scan.pdf', contents: '123'),
        );
        File('${root().path}/Projects/readme.txt').writeAsStringSync('abcd');

        final inventory = await store.inventory(folder: const ['Projects']);
        expect(inventory.valueOrNull!.documentCount, 1);
        expect(inventory.valueOrNull!.otherFileCount, 1);
        expect(inventory.valueOrNull!.folderCount, 1);
        expect(inventory.valueOrNull!.sizeInBytes, 7);

        await store.moveFolderToTrash('tree-1', const ['Projects']);
        expect(Directory('${root().path}/Projects').existsSync(), isFalse);
        expect((await store.trashPayloadExists('tree-1')).valueOrNull, isTrue);

        await store.restoreFolderFromTrash('tree-1', 'Projects', const [
          'Recovered Projects',
        ]);
        expect(
          File('${root().path}/Recovered Projects/readme.txt').existsSync(),
          isTrue,
        );
        expect(
          Directory('${root().path}/Recovered Projects/Empty').existsSync(),
          isTrue,
        );
      },
    );

    test('purge is idempotent', () async {
      await store.purgeTrashPayload('absent');
      expect((await store.purgeTrashPayload('absent')).isSuccess, isTrue);
    });
  });

  group('createFolder', () {
    test('creates nested folders', () async {
      final result = await store.createFolder(const ['Invoices', '2026']);

      expect(result.isSuccess, isTrue);
      expect(Directory('${root().path}/Invoices/2026').existsSync(), isTrue);
    });

    test('succeeds when the folder already exists', () async {
      await store.createFolder(const ['Invoices']);

      expect((await store.createFolder(const ['Invoices'])).isSuccess, isTrue);
    });

    test('refuses a segment that would escape the library', () async {
      final result = await store.createFolder(const ['..']);

      expect(result.failureOrNull, isA<ValidationFailure>());
      expect(Directory('${container.path}/..').listSync(), isNotEmpty);
    });

    test('refuses a segment containing a separator', () async {
      expect(
        (await store.createFolder(const ['a/b'])).failureOrNull,
        isA<ValidationFailure>(),
      );
    });
  });

  group('moveFolder', () {
    test('moves a folder tree beneath another folder', () async {
      await store.writeFile(
        LibraryPath.parse('Tax/2026/Receipt.pdf'),
        await sourceFile('in.pdf'),
      );
      await store.createFolder(const ['Tax', 'Empty']);
      await store.createFolder(const ['Archive']);

      final result = await store.moveFolder(const ['Tax'], const ['Archive']);

      expect(result.isSuccess, isTrue);
      expect(
        File('${root().path}/Archive/Tax/2026/Receipt.pdf').existsSync(),
        isTrue,
      );
      // Empty subfolders travel too: a move is one directory rename.
      expect(
        Directory('${root().path}/Archive/Tax/Empty').existsSync(),
        isTrue,
      );
      expect(Directory('${root().path}/Tax').existsSync(), isFalse);
    });

    test('moves a nested folder to the library root', () async {
      await store.createFolder(const ['Archive', 'Tax']);

      final result = await store.moveFolder(const ['Archive', 'Tax'], const []);

      expect(result.isSuccess, isTrue);
      expect(Directory('${root().path}/Tax').existsSync(), isTrue);
      expect(Directory('${root().path}/Archive/Tax').existsSync(), isFalse);
    });

    test('refuses an existing destination, even an empty one', () async {
      await store.createFolder(const ['Tax']);
      await store.createFolder(const ['Archive', 'Tax']);

      final result = await store.moveFolder(const ['Tax'], const ['Archive']);

      expect(result.failureOrNull, isA<ValidationFailure>());
      expect(Directory('${root().path}/Tax').existsSync(), isTrue);
    });

    test('refuses the library root and a missing source', () async {
      expect(
        (await store.moveFolder(const [], const ['X'])).failureOrNull,
        isA<ValidationFailure>(),
      );
      expect(
        (await store.moveFolder(const ['Absent'], const [])).failureOrNull,
        isA<NotFoundFailure>(),
      );
    });
  });

  group('renameFolder', () {
    test('renames and keeps the contents', () async {
      await store.writeFile(
        LibraryPath.parse('Invoices/Receipt.pdf'),
        await sourceFile('in.pdf'),
      );

      final result = await store.renameFolder(const ['Invoices'], 'Bills');

      expect(result.isSuccess, isTrue);
      expect(File('${root().path}/Bills/Receipt.pdf').existsSync(), isTrue);
      expect(Directory('${root().path}/Invoices').existsSync(), isFalse);
    });

    test('refuses an illegal new name', () async {
      await store.createFolder(const ['Invoices']);

      expect(
        (await store.renameFolder(const ['Invoices'], '..')).failureOrNull,
        isA<ValidationFailure>(),
      );
    });

    test('refuses to rename the library root', () async {
      expect(
        (await store.renameFolder(const [], 'Other')).failureOrNull,
        isA<ValidationFailure>(),
      );
    });

    test('returns notFound for a missing folder', () async {
      expect(
        (await store.renameFolder(const ['Absent'], 'Other')).failureOrNull,
        isA<NotFoundFailure>(),
      );
    });
  });

  group('deleteFolder', () {
    test('removes the folder and its contents', () async {
      await store.writeFile(
        LibraryPath.parse('Invoices/Receipt.pdf'),
        await sourceFile('in.pdf'),
      );

      final result = await store.deleteFolder(const ['Invoices']);

      expect(result.isSuccess, isTrue);
      expect(Directory('${root().path}/Invoices').existsSync(), isFalse);
    });

    test('succeeds when already absent', () async {
      expect((await store.deleteFolder(const ['Absent'])).isSuccess, isTrue);
    });
  });

  group('materialise', () {
    test('returns the real path', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      await store.writeFile(path, await sourceFile('in.pdf'));

      final result = await store.materialise(path);

      expect(result.valueOrNull, '${root().path}/Receipt.pdf');
      expect(File(result.valueOrNull!).readAsStringSync(), 'pdf-bytes');
    });

    test('returns notFound for a missing file', () async {
      final result = await store.materialise(LibraryPath.parse('Absent.pdf'));

      expect(result.failureOrNull, isA<NotFoundFailure>());
    });

    test('releasing is a no-op that leaves the file in place', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      await store.writeFile(path, await sourceFile('in.pdf'));

      expect((await store.releaseMaterialised(path)).isSuccess, isTrue);
      expect(File('${root().path}/Receipt.pdf').existsSync(), isTrue);
    });
  });

  group('rename', () {
    test('moves a file between folders', () async {
      final from = LibraryPath.parse('Receipt.pdf');
      await store.writeFile(from, await sourceFile('in.pdf'));

      final result = await store.rename(
        from,
        LibraryPath.parse('Invoices/2026/Receipt.pdf'),
      );

      expect(result.isSuccess, isTrue);
      expect(
        File('${root().path}/Invoices/2026/Receipt.pdf').existsSync(),
        isTrue,
      );
      expect(File('${root().path}/Receipt.pdf').existsSync(), isFalse);
    });

    test('returns notFound for a missing source', () async {
      final result = await store.rename(
        LibraryPath.parse('Absent.pdf'),
        LibraryPath.parse('Other.pdf'),
      );

      expect(result.failureOrNull, isA<NotFoundFailure>());
    });
  });

  group('delete and exists', () {
    test('deletes a file', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      await store.writeFile(path, await sourceFile('in.pdf'));

      expect((await store.exists(path)).valueOrNull, isTrue);
      expect((await store.delete(path)).isSuccess, isTrue);
      expect((await store.exists(path)).valueOrNull, isFalse);
    });

    test('deleting an absent file succeeds', () async {
      expect(
        (await store.delete(LibraryPath.parse('Absent.pdf'))).isSuccess,
        isTrue,
      );
    });
  });

  group('totalBytes', () {
    test('sums every file in the tree', () async {
      await store.writeFile(
        LibraryPath.parse('A.pdf'),
        await sourceFile('a', contents: '12345'),
      );
      await store.writeFile(
        LibraryPath.parse('Invoices/B.pdf'),
        await sourceFile('b', contents: '123'),
      );

      expect((await store.totalBytes()).valueOrNull, 8);
    });

    test('is zero before anything is written', () async {
      expect((await store.totalBytes()).valueOrNull, 0);
    });

    test('is zero when the root does not exist', () async {
      await root().delete(recursive: true);

      expect((await store.totalBytes()).valueOrNull, 0);
    });
  });

  group('mapFileSystemError', () {
    test('maps a full disk to storageFull', () {
      final failure = mapFileSystemError(
        const FileSystemException('write', '/x', OSError('ENOSPC', 28)),
      );

      expect(failure, isA<StorageFullFailure>());
    });

    test('maps a missing file to notFound', () {
      final failure = mapFileSystemError(
        const FileSystemException('read', '/x', OSError('ENOENT', 2)),
      );

      expect(failure, isA<NotFoundFailure>());
    });

    test('maps other I/O faults to storage', () {
      final failure = mapFileSystemError(
        const FileSystemException('read', '/x', OSError('EACCES', 13)),
      );

      expect(failure, isA<StorageFailure>());
    });

    test('maps an illegal path to validation', () {
      final failure = mapFileSystemError(
        const InvalidLibraryPath('..', 'traversal'),
      );

      expect(failure, isA<ValidationFailure>());
    });

    test('maps anything else to unexpected', () {
      expect(mapFileSystemError(StateError('x')), isA<UnexpectedFailure>());
    });
  });

  // A write copies beside its destination and renames the copy into place. One
  // killed in between used to leave that hidden copy in the library for good.
  group('abandoned working copies', () {
    final longAgo = DateTime.now().subtract(const Duration(days: 3));

    File leftover(String relative, {DateTime? modified}) {
      final file = File('${root().path}/$relative')
        ..createSync(recursive: true)
        ..writeAsStringSync('half a document');
      if (modified != null) file.setLastModifiedSync(modified);
      return file;
    }

    test('initialise removes old ones, wherever they are', () async {
      final atRoot = leftover('.docscanly-1700000000000000.part');
      final nested = leftover('Tax/2025/.docscanly-17.part');
      final inTrash = leftover(
        '$publicTrashFolderName/t1/payload/.docscanly-42.part',
      );
      for (final file in [atRoot, nested, inTrash]) {
        file.setLastModifiedSync(longAgo);
      }

      final result = await store.initialise();

      expect(result.isSuccess, isTrue);
      expect(atRoot.existsSync(), isFalse);
      expect(nested.existsSync(), isFalse);
      expect(inTrash.existsSync(), isFalse);
    });

    test('a recent one may be a write still in progress', () async {
      final recent = leftover('.docscanly-1700000000000001.part');

      await store.initialise();

      expect(recent.existsSync(), isTrue);
    });

    test('nothing else is touched', () async {
      final document = leftover('Receipt.pdf', modified: longAgo);
      final trashed = leftover(
        '$publicTrashFolderName/t1/payload/Old.pdf',
        modified: longAgo,
      );
      // Near misses of the working-copy name: not digits, or not the whole
      // name. None of them was written by this store.
      final lookalikes = [
        leftover('.docscanly-notes.part', modified: longAgo),
        leftover('.docscanly-12.part.pdf', modified: longAgo),
        leftover('x.docscanly-12.part', modified: longAgo),
        leftover('.DS_Store', modified: longAgo),
      ];
      // A folder that happens to carry the name is not a working copy.
      final folder = Directory('${root().path}/.docscanly-99.part')
        ..createSync();

      await store.initialise();

      expect(document.existsSync(), isTrue);
      expect(trashed.existsSync(), isTrue);
      for (final file in lookalikes) {
        expect(file.existsSync(), isTrue, reason: file.path);
      }
      expect(folder.existsSync(), isTrue);
    });

    test('createFile leaves no working copy beside the document', () async {
      final path = LibraryPath.parse('Receipt.pdf');

      await store.createFile(path, await sourceFile('in.pdf'));

      expect(root().listSync().map((entity) => entity.uri.pathSegments.last), [
        'Receipt.pdf',
      ]);
    });

    test('a refused createFile leaves no working copy either', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      File('${root().path}/Receipt.pdf').writeAsStringSync('theirs');

      final result = await store.createFile(path, await sourceFile('in.pdf'));

      expect(result.isFailure, isTrue);
      expect(root().listSync().map((entity) => entity.uri.pathSegments.last), [
        'Receipt.pdf',
      ]);
    });
  });

  // PR #13 review: a file checked and then deleted by name loses whatever
  // another device wrote to that name in between.
  group('deleteIfUnchanged', () {
    final path = LibraryPath.parse('Tax/Receipt.pdf');
    File onDisk() => File('${root().path}/Tax/Receipt.pdf');

    Future<bool> holds(File file, String contents) async =>
        file.readAsStringSync() == contents;

    List<String> names() => [
      for (final entity in Directory('${root().path}/Tax').listSync())
        entity.uri.pathSegments.last,
    ]..sort();

    setUp(() {
      onDisk()
        ..createSync(recursive: true)
        ..writeAsStringSync('mine');
    });

    test('deletes a file that still holds what is expected', () async {
      final result = await store.deleteIfUnchanged(
        path,
        isUnchanged: (file) => holds(file, 'mine'),
      );

      expect(result.valueOrNull, isTrue);
      expect(names(), isEmpty);
    });

    test('keeps a file that holds something else, under its name', () async {
      onDisk().writeAsStringSync('edited elsewhere');

      final result = await store.deleteIfUnchanged(
        path,
        isUnchanged: (file) => holds(file, 'mine'),
      );

      expect(result.valueOrNull, isFalse);
      expect(onDisk().readAsStringSync(), 'edited elsewhere');
      expect(names(), ['Receipt.pdf']);
    });

    test('keeps a file that could not be examined', () async {
      final result = await store.deleteIfUnchanged(
        path,
        isUnchanged: (file) => throw const FileSystemException('unreadable'),
      );

      expect(result.valueOrNull, isFalse);
      expect(onDisk().readAsStringSync(), 'mine');
      expect(names(), ['Receipt.pdf']);
    });

    test('an absent file is not deleted and is no error', () async {
      onDisk().deleteSync();
      var asked = false;

      final result = await store.deleteIfUnchanged(
        path,
        isUnchanged: (file) async => asked = true,
      );

      expect(result.valueOrNull, isFalse);
      expect(asked, isFalse);
    });

    test('a file that takes the name while the old one is examined is not '
        'the one deleted', () async {
      final result = await store.deleteIfUnchanged(
        path,
        isUnchanged: (file) async {
          // The name is free from the moment the examination starts, and
          // what is examined is no longer reachable through it.
          expect(onDisk().existsSync(), isFalse);
          onDisk().writeAsStringSync('arrived meanwhile');
          return holds(file, 'mine');
        },
      );

      expect(result.valueOrNull, isTrue);
      expect(onDisk().readAsStringSync(), 'arrived meanwhile');
      expect(names(), ['Receipt.pdf']);
    });

    test('a refused file whose name was taken meanwhile is kept beside the '
        'newcomer', () async {
      onDisk().writeAsStringSync('edited elsewhere');

      final result = await store.deleteIfUnchanged(
        path,
        isUnchanged: (file) async {
          onDisk().writeAsStringSync('arrived meanwhile');
          return holds(file, 'mine');
        },
      );

      expect(result.valueOrNull, isFalse);
      expect(onDisk().readAsStringSync(), 'arrived meanwhile');
      expect(
        File('${root().path}/Tax/Receipt (2).pdf').readAsStringSync(),
        'edited elsewhere',
      );
      expect(names(), ['Receipt (2).pdf', 'Receipt.pdf']);
    });

    // Holding a file aside lengthens its name. One with no room for that is
    // kept: an error here stopped a resumed move at the same file every time.
    for (final (description, name) in [
      ('long', '${'n' * 240}.pdf'),
      // Far fewer characters, but three bytes each.
      ('long in bytes', '${'文' * 76}.pdf'),
    ]) {
      test('a file whose name is too $description to be set aside is '
          'kept', () async {
        final long = LibraryPath.parse('Tax/$name');
        final file = File('${root().path}/Tax/$name')
          ..writeAsStringSync('mine');
        var asked = false;

        final result = await store.deleteIfUnchanged(
          long,
          isUnchanged: (file) async => asked = true,
        );

        expect(result.valueOrNull, isFalse);
        expect(asked, isFalse);
        expect(file.readAsStringSync(), 'mine');
      });
    }

    test('a file that can be neither deleted nor put back is returned by '
        'the next start', () async {
      final folder = Directory('${root().path}/Tax');
      addTearDown(() => Process.runSync('chmod', ['755', folder.path]));

      final result = await store.deleteIfUnchanged(
        path,
        isUnchanged: (file) async {
          // Nothing in the folder can be removed or renamed from here on.
          Process.runSync('chmod', ['555', folder.path]);
          return true;
        },
      );

      expect(result.isFailure, isTrue);
      expect(onDisk().existsSync(), isFalse);

      Process.runSync('chmod', ['755', folder.path]);
      await store.initialise();

      expect(onDisk().readAsStringSync(), 'mine');
      expect(names(), ['Receipt.pdf']);
    });

    test('the file is not listed while it is examined', () async {
      late List<PublicEntry> listed;

      await store.deleteIfUnchanged(
        path,
        isUnchanged: (file) async {
          listed = (await store.listRecursive(const [])).valueOrNull!;
          return false;
        },
      );

      expect(listed.where((entry) => !entry.isFolder), isEmpty);
      expect(onDisk().readAsStringSync(), 'mine');
    });

    group('interrupted while the file was set aside', () {
      final longAgo = DateTime.now().subtract(const Duration(days: 3));

      /// What a run killed mid-examination leaves: the document itself, under
      /// the name it was held by.
      File setAside(String contents) {
        onDisk().deleteSync();
        return File(
            '${root().path}/Tax/.docscanly-held-1700000000000000-Receipt.pdf',
          )
          ..writeAsStringSync(contents)
          ..setLastModifiedSync(longAgo);
      }

      test('initialise puts the document back under its name', () async {
        final held = setAside('mine');

        final result = await store.initialise();

        expect(result.isSuccess, isTrue);
        expect(held.existsSync(), isFalse);
        expect(onDisk().readAsStringSync(), 'mine');
        expect(names(), ['Receipt.pdf']);
      });

      test('initialise puts it beside a document that has taken the '
          'name', () async {
        setAside('mine');
        onDisk().writeAsStringSync('arrived meanwhile');

        await store.initialise();

        expect(onDisk().readAsStringSync(), 'arrived meanwhile');
        expect(
          File('${root().path}/Tax/Receipt (2).pdf').readAsStringSync(),
          'mine',
        );
        expect(names(), ['Receipt (2).pdf', 'Receipt.pdf']);
      });
    });
  });

  // Moving a library copies folders under the names they already have, which
  // the Files app lets be things DocScanly would not accept for a new folder.
  group('createMirroredFolder', () {
    test('accepts names a new folder could not have', () async {
      for (final name in ['Bills?', 'Notes: old', 'Co.', '"2025"']) {
        expect(
          (await store.createFolder([name])).failureOrNull,
          isA<ValidationFailure>(),
          reason: 'createFolder still refuses $name',
        );

        final result = await store.createMirroredFolder(['Tax', name]);

        expect(result.isSuccess, isTrue, reason: name);
        expect(Directory('${root().path}/Tax/$name').existsSync(), isTrue);
      }
    });

    test('still refuses anything that leaves the library', () async {
      for (final segments in [
        ['..'],
        ['Tax', '..', '..', 'Elsewhere'],
        ['.'],
        [''],
        ['a/b'],
        [r'a\b'],
      ]) {
        final result = await store.createMirroredFolder(segments);

        expect(
          result.failureOrNull,
          isA<ValidationFailure>(),
          reason: '$segments',
        );
      }
      expect(container.listSync().map((entity) => entity.path), [root().path]);
    });
  });

  group('deleteFolderIfEmpty', () {
    test('removes an empty folder', () async {
      await store.createFolder(const ['Tax']);

      final result = await store.deleteFolderIfEmpty(const ['Tax']);

      expect(result.valueOrNull, isTrue);
      expect(Directory('${root().path}/Tax').existsSync(), isFalse);
    });

    test('an absent folder is already gone', () async {
      final result = await store.deleteFolderIfEmpty(const ['Tax']);

      expect(result.valueOrNull, isTrue);
    });

    // What a not-yet-downloaded iCloud document looks like on disk: a dot-name
    // no listing shows. A recursive delete of the "empty" folder took it too.
    test('keeps a folder that only holds entries listings hide', () async {
      await store.createFolder(const ['Tax']);
      final placeholder = File('${root().path}/Tax/.Receipt.pdf.icloud')
        ..writeAsStringSync('placeholder');
      expect((await store.listRecursive(const ['Tax'])).valueOrNull, isEmpty);

      final result = await store.deleteFolderIfEmpty(const ['Tax']);

      expect(result.valueOrNull, isFalse);
      expect(placeholder.existsSync(), isTrue);
    });

    test('keeps a folder with a document or a subfolder', () async {
      await store.createFolder(const ['Tax', '2025']);

      expect(
        (await store.deleteFolderIfEmpty(const ['Tax'])).valueOrNull,
        isFalse,
      );
      expect(Directory('${root().path}/Tax/2025').existsSync(), isTrue);
    });

    test('never removes the library root', () async {
      final result = await store.deleteFolderIfEmpty(const []);

      expect(result.valueOrNull, isFalse);
      expect(root().existsSync(), isTrue);
    });
  });
}
