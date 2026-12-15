import 'dart:io';

import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/storage/public_storage/media_store_channel.dart';
import 'package:doc_scanly/core/storage/public_storage/media_store_public_file_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// One call recorded as it crossed the channel.
class RecordedCall {
  RecordedCall(this.method, this.arguments);

  final String method;
  final Map<Object?, Object?> arguments;

  Object? operator [](String key) => arguments[key];
}

/// A [MethodChannel] whose handler is supplied by the test.
///
/// Substituted for the real channel so every MediaStore argument can be
/// asserted without a device, which is the whole reason the channel is injected
/// rather than constructed inside the store.
class FakeMediaStoreChannel extends MediaStoreChannel {
  FakeMediaStoreChannel() : super(const MethodChannel('fake'));

  final List<RecordedCall> calls = [];

  /// Rows the fake pretends MediaStore holds, keyed by relative path.
  final Map<String, List<MediaStoreItem>> items = {};

  /// Folder names the fake reports per relative path.
  final Map<String, List<String>> folders = {};

  /// Methods that should throw, and what they should throw.
  final Map<String, MediaStoreException> failures = {};

  void _record(String method, Map<String, Object?> arguments) {
    calls.add(RecordedCall(method, arguments));
    final failure = failures[method];
    if (failure != null) throw failure;
  }

  RecordedCall callTo(String method) =>
      calls.firstWhere((call) => call.method == method);

  bool hasCallTo(String method) => calls.any((call) => call.method == method);

  @override
  Future<void> migrateLegacyLibrary() async =>
      _record('migrateLegacyLibrary', const {});

  @override
  Future<void> createFolder(String relativePath) async =>
      _record('createFolder', {'relativePath': relativePath});

  @override
  Future<void> deleteFolder(String relativePath) async =>
      _record('deleteFolder', {'relativePath': relativePath});

  @override
  Future<void> renameFolder(String relativePath, String newName) async =>
      _record('renameFolder', {
        'relativePath': relativePath,
        'newName': newName,
      });

  @override
  Future<void> moveFolder(
    String fromRelativePath,
    String toRelativePath,
  ) async => _record('moveFolder', {
    'fromRelativePath': fromRelativePath,
    'toRelativePath': toRelativePath,
  });

  @override
  Future<List<MediaStoreItem>> list(
    String relativePath, {
    bool recursive = false,
  }) async {
    _record('list', {'relativePath': relativePath, 'recursive': recursive});
    if (!recursive) return items[relativePath] ?? const [];
    return [
      for (final entry in items.entries)
        if (entry.key.startsWith(relativePath)) ...entry.value,
    ];
  }

  @override
  Future<List<String>> listFolders(String relativePath) async {
    _record('listFolders', {'relativePath': relativePath});
    return folders[relativePath] ?? const [];
  }

  @override
  Future<void> writeFile({
    required String relativePath,
    required String displayName,
    required String sourcePath,
  }) async {
    _record('writeFile', {
      'relativePath': relativePath,
      'displayName': displayName,
      'sourcePath': sourcePath,
    });
    items
        .putIfAbsent(relativePath, () => [])
        .add(
          MediaStoreItem(
            relativePath: relativePath,
            displayName: displayName,
            sizeBytes: File(sourcePath).lengthSync(),
            modifiedAt: DateTime.utc(2026),
          ),
        );
  }

  @override
  Future<void> copyToCache({
    required String relativePath,
    required String displayName,
    required String destinationPath,
  }) async {
    _record('copyToCache', {
      'relativePath': relativePath,
      'displayName': displayName,
      'destinationPath': destinationPath,
    });
    final file = File(destinationPath);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('materialised:$relativePath$displayName');
  }

  @override
  Future<void> moveFile({
    required String fromRelativePath,
    required String fromDisplayName,
    required String toRelativePath,
    required String toDisplayName,
  }) async => _record('moveFile', {
    'fromRelativePath': fromRelativePath,
    'fromDisplayName': fromDisplayName,
    'toRelativePath': toRelativePath,
    'toDisplayName': toDisplayName,
  });

  /// The name [createFile] reports the item got; the requested one when null.
  String? createdName;

  @override
  Future<({String displayName, String token})> createFile({
    required String relativePath,
    required String displayName,
    required String sourcePath,
  }) async {
    _record('createFile', {
      'relativePath': relativePath,
      'displayName': displayName,
      'sourcePath': sourcePath,
    });
    return (displayName: createdName ?? displayName, token: '42');
  }

  @override
  Future<void> deleteCreatedFile({
    required String relativePath,
    required String displayName,
    required String token,
  }) async => _record('deleteCreatedFile', {
    'relativePath': relativePath,
    'displayName': displayName,
    'token': token,
  });

  @override
  Future<void> deleteFile({
    required String relativePath,
    required String displayName,
  }) async => _record('deleteFile', {
    'relativePath': relativePath,
    'displayName': displayName,
  });

  @override
  Future<bool> exists({
    required String relativePath,
    required String displayName,
  }) async {
    _record('exists', {
      'relativePath': relativePath,
      'displayName': displayName,
    });
    return (items[relativePath] ?? const []).any(
      (item) => item.displayName == displayName,
    );
  }
}

void main() {
  late FakeMediaStoreChannel channel;
  late Directory cache;
  late MediaStorePublicFileStore store;

  setUp(() async {
    channel = FakeMediaStoreChannel();
    cache = await Directory.systemTemp.createTemp('docscanly_mediastore_');
    store = MediaStorePublicFileStore(channel: channel, cacheDirectory: cache);
  });

  tearDown(() async {
    if (cache.existsSync()) await cache.delete(recursive: true);
  });

  Future<String> sourceFile(String name, {String contents = 'pdf'}) async {
    final file = File('${cache.path}/$name');
    await file.writeAsString(contents);
    return file.path;
  }

  group('relative paths', () {
    test('initialise creates the library collection folder', () async {
      await store.initialise();

      expect(channel.calls.first.method, 'migrateLegacyLibrary');
      expect(
        channel.callTo('createFolder')['relativePath'],
        'Documents/DocScanly/',
      );
    });

    test(
      'a nested folder becomes a trailing-separator RELATIVE_PATH',
      () async {
        await store.createFolder(const ['Invoices', '2026']);

        expect(
          channel.callTo('createFolder')['relativePath'],
          'Documents/DocScanly/Invoices/2026/',
        );
      },
    );

    test('writeFile sends the folder and the display name apart', () async {
      await store.writeFile(
        LibraryPath.parse('Invoices/Receipt.pdf'),
        await sourceFile('in.pdf'),
      );

      final call = channel.callTo('writeFile');
      expect(call['relativePath'], 'Documents/DocScanly/Invoices/');
      expect(call['displayName'], 'Receipt.pdf');
    });
  });

  group('createFile', () {
    final path = LibraryPath.parse('Invoices/Receipt.pdf');

    test('reports the name the item really got', () async {
      // A file this application may not see already had the requested one.
      channel.createdName = 'Receipt (1).pdf';

      final result = await store.createFile(path, await sourceFile('in.pdf'));

      expect(
        channel.callTo('createFile')['relativePath'],
        'Documents/DocScanly/Invoices/',
      );
      expect(result.valueOrNull!.path.relative, 'Invoices/Receipt (1).pdf');
    });

    test('an occupied name is a duplicate, not a storage fault', () async {
      channel.failures['createFile'] = const MediaStoreException(
        MediaStoreException.codeAlreadyExists,
        null,
      );

      final result = await store.createFile(path, await sourceFile('in.pdf'));

      expect(
        (result.failureOrNull! as ValidationFailure).issue,
        ValidationIssue.duplicateDocumentName,
      );
    });

    test('deleteCreated names the item by its token', () async {
      final created = await store.createFile(path, await sourceFile('in.pdf'));

      await store.deleteCreated(created.valueOrNull!);

      expect(channel.callTo('deleteCreatedFile')['token'], '42');
      expect(channel.hasCallTo('deleteFile'), isFalse);
    });
  });

  group('createFolder', () {
    test('refuses an illegal segment without calling the platform', () async {
      final result = await store.createFolder(const ['..']);

      expect(result.failureOrNull, isA<ValidationFailure>());
      expect(channel.hasCallTo('createFolder'), isFalse);
    });
  });

  group('nested-folder fallback', () {
    setUp(() {
      channel.failures['createFolder'] = const MediaStoreException(
        MediaStoreException.codeNestedUnsupported,
        'RELATIVE_PATH below the collection is not supported',
      );
    });

    test('a refused nested folder still succeeds', () async {
      final result = await store.createFolder(const ['Invoices']);

      expect(result.isSuccess, isTrue);
      expect(store.nestedFoldersUnsupported, isTrue);
    });

    test('later writes land flat in the library root', () async {
      await store.createFolder(const ['Invoices']);

      await store.writeFile(
        LibraryPath.parse('Invoices/Receipt.pdf'),
        await sourceFile('in.pdf'),
      );

      final call = channel.callTo('writeFile');
      expect(call['relativePath'], 'Documents/DocScanly/');
      expect(call['displayName'], 'Receipt.pdf');
    });

    test('create and undo use the flat location and platform name', () async {
      await store.createFolder(const ['Invoices']);
      channel.createdName = 'Receipt (1).pdf';

      final created = (await store.createFile(
        LibraryPath.parse('Invoices/Receipt.pdf'),
        await sourceFile('in.pdf'),
      )).valueOrNull!;
      final undone = await store.deleteCreated(created);

      expect(undone.isSuccess, isTrue);
      expect(created.path.relative, 'Invoices/Receipt (1).pdf');
      expect(
        channel.callTo('createFile')['relativePath'],
        'Documents/DocScanly/',
      );
      final undo = channel.callTo('deleteCreatedFile');
      expect(undo['relativePath'], 'Documents/DocScanly/');
      expect(undo['displayName'], 'Receipt (1).pdf');
      expect(undo['token'], created.token);
    });

    test('a refusal at the root is a real failure', () async {
      // Nothing to fall back to: the library folder itself could not be made.
      final result = await store.createFolder(const []);

      expect(result.failureOrNull, isA<StorageFailure>());
      expect(store.nestedFoldersUnsupported, isFalse);
    });
  });

  group('list', () {
    test('combines folders and files at one level', () async {
      channel.folders['Documents/DocScanly/'] = ['Invoices'];
      await store.writeFile(
        LibraryPath.parse('Top.pdf'),
        await sourceFile('in.pdf', contents: '12345'),
      );

      final entries = (await store.list(const [])).valueOrNull!;

      expect(entries.map((e) => e.name).toSet(), {'Invoices', 'Top.pdf'});
      final file = entries.firstWhere((e) => !e.isFolder);
      expect(file.sizeBytes, 5);
      expect(file.modifiedAt, isNotNull);
    });

    test('skips dot-files', () async {
      channel.items['Documents/DocScanly/'] = [
        const MediaStoreItem(
          relativePath: 'Documents/DocScanly/',
          displayName: '.nomedia',
          sizeBytes: 0,
          modifiedAt: null,
        ),
      ];

      expect((await store.list(const [])).valueOrNull, isEmpty);
    });
  });

  group('listRecursive', () {
    test('infers folders from the paths of the files inside them', () async {
      channel.items['Documents/DocScanly/Invoices/2026/'] = [
        const MediaStoreItem(
          relativePath: 'Documents/DocScanly/Invoices/2026/',
          displayName: 'Receipt.pdf',
          sizeBytes: 10,
          modifiedAt: null,
        ),
      ];

      final entries = (await store.listRecursive(const [])).valueOrNull!;

      expect(
        entries.where((e) => !e.isFolder).single.path!.relative,
        'Invoices/2026/Receipt.pdf',
      );
      // MediaStore has no folder rows; both ancestors must still be reported.
      expect(entries.where((e) => e.isFolder).map((e) => e.name).toSet(), {
        'Invoices',
        '2026',
      });
    });

    test('excludes the reserved Trash namespace', () async {
      channel.items['Documents/DocScanly/.docscanly-trash/trash-1/payload/'] = [
        const MediaStoreItem(
          relativePath: 'Documents/DocScanly/.docscanly-trash/trash-1/payload/',
          displayName: 'Receipt.pdf',
          sizeBytes: 10,
          modifiedAt: null,
        ),
      ];
      channel.folders['Documents/DocScanly/'] = [
        '.docscanly-trash',
        'Invoices',
      ];

      // Only the (empty) Invoices folder: nothing from the Trash namespace.
      expect(
        (await store.listRecursive(
          const [],
        )).valueOrNull!.map((entry) => (entry.name, entry.isFolder)),
        [('Invoices', true)],
      );
      expect(
        (await store.list(const [])).valueOrNull!.map((entry) => entry.name),
        ['Invoices'],
      );
    });

    test('includes empty folders at every depth, once each', () async {
      channel.items['Documents/DocScanly/Tax/'] = [
        const MediaStoreItem(
          relativePath: 'Documents/DocScanly/Tax/',
          displayName: 'Receipt.pdf',
          sizeBytes: 10,
          modifiedAt: null,
        ),
      ];
      channel.folders['Documents/DocScanly/'] = ['Tax', 'Archive'];
      channel.folders['Documents/DocScanly/Archive/'] = ['2025'];

      final folders = (await store.listRecursive(
        const [],
      )).valueOrNull!.where((entry) => entry.isFolder);

      expect(
        folders.map((entry) => [...entry.folders, entry.name].join('/')),
        unorderedEquals(['Tax', 'Archive', 'Archive/2025']),
      );
    });
  });

  group('Trash lifecycle', () {
    test('moves and restores a file through reserved RELATIVE_PATHs', () async {
      final path = LibraryPath.parse('Invoices/Receipt.pdf');

      await store.moveFileToTrash('trash-1', path);
      final moved = channel.calls.lastWhere(
        (call) => call.method == 'moveFile',
      );
      expect(moved['fromRelativePath'], 'Documents/DocScanly/Invoices/');
      expect(
        moved['toRelativePath'],
        'Documents/DocScanly/.docscanly-trash/trash-1/payload/',
      );

      await store.restoreFileFromTrash(
        'trash-1',
        'Receipt.pdf',
        LibraryPath.parse('Invoices/Receipt (Recovered 1).pdf'),
      );
      final restored = channel.calls.lastWhere(
        (call) => call.method == 'moveFile',
      );
      expect(restored['toDisplayName'], 'Receipt (Recovered 1).pdf');
    });

    test('moveFolder relocates a folder beneath its new parent', () async {
      final result = await store.moveFolder(const ['Tax'], const ['Archive']);

      expect(result.isSuccess, isTrue);
      final call = channel.callTo('moveFolder');
      expect(call['fromRelativePath'], 'Documents/DocScanly/Tax/');
      expect(call['toRelativePath'], 'Documents/DocScanly/Archive/Tax/');
    });

    test('moveFolder to the root and refusal of the root', () async {
      await store.moveFolder(const ['Archive', 'Tax'], const []);
      expect(
        channel.callTo('moveFolder')['toRelativePath'],
        'Documents/DocScanly/Tax/',
      );
      expect(
        (await store.moveFolder(const [], const ['X'])).failureOrNull,
        isA<ValidationFailure>(),
      );
    });

    test('moves and restores a complete folder tree', () async {
      await store.moveFolderToTrash('trash-2', const ['Projects']);
      var call = channel.callTo('moveFolder');
      expect(call['fromRelativePath'], 'Documents/DocScanly/Projects/');
      expect(
        call['toRelativePath'],
        'Documents/DocScanly/.docscanly-trash/trash-2/payload/Projects/',
      );

      await store.restoreFolderFromTrash('trash-2', 'Projects', const [
        'Recovered Projects',
      ]);
      call = channel.calls.lastWhere((value) => value.method == 'moveFolder');
      expect(call['toRelativePath'], 'Documents/DocScanly/Recovered Projects/');
    });

    test('purge delegates to idempotent folder deletion', () async {
      await store.purgeTrashPayload('trash-1');
      expect(
        channel.callTo('deleteFolder')['relativePath'],
        'Documents/DocScanly/.docscanly-trash/trash-1/',
      );
    });
  });

  group('materialise', () {
    test('copies the item to the cache and returns that path', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      await store.writeFile(path, await sourceFile('in.pdf'));

      final result = await store.materialise(path);

      expect(result.valueOrNull, contains('materialised'));
      expect(File(result.valueOrNull!).existsSync(), isTrue);
    });

    test(
      'names the copy from the whole path so folders cannot collide',
      () async {
        await store.materialise(LibraryPath.parse('A/Receipt.pdf'));
        await store.materialise(LibraryPath.parse('B/Receipt.pdf'));

        final destinations = channel.calls
            .where((call) => call.method == 'copyToCache')
            .map((call) => call['destinationPath'])
            .toSet();

        expect(destinations.length, 2);
      },
    );

    test('evicts the oldest copy beyond the limit', () async {
      final small = MediaStorePublicFileStore(
        channel: channel,
        cacheDirectory: cache,
        materialisedCacheLimit: 2,
      );

      final first = await small.materialise(LibraryPath.parse('A.pdf'));
      await small.materialise(LibraryPath.parse('B.pdf'));
      await small.materialise(LibraryPath.parse('C.pdf'));

      expect(File(first.valueOrNull!).existsSync(), isFalse);
    });

    test(
      're-materialising refreshes recency rather than duplicating',
      () async {
        final small = MediaStorePublicFileStore(
          channel: channel,
          cacheDirectory: cache,
          materialisedCacheLimit: 2,
        );

        final a = await small.materialise(LibraryPath.parse('A.pdf'));
        await small.materialise(LibraryPath.parse('B.pdf'));
        // Touching A makes B the oldest, so C should evict B and spare A.
        await small.materialise(LibraryPath.parse('A.pdf'));
        await small.materialise(LibraryPath.parse('C.pdf'));

        expect(File(a.valueOrNull!).existsSync(), isTrue);
      },
    );

    test('releasing deletes the cached copy', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      final materialised = await store.materialise(path);

      await store.releaseMaterialised(path);

      expect(File(materialised.valueOrNull!).existsSync(), isFalse);
    });

    test('a missing item maps to notFound', () async {
      channel.failures['copyToCache'] = const MediaStoreException(
        MediaStoreException.codeNotFound,
        'absent',
      );

      final result = await store.materialise(LibraryPath.parse('Absent.pdf'));

      expect(result.failureOrNull, isA<NotFoundFailure>());
    });
  });

  group('rename and delete', () {
    test('rename sends both halves of each path', () async {
      await store.rename(
        LibraryPath.parse('A/Receipt.pdf'),
        LibraryPath.parse('B/Invoice.pdf'),
      );

      final call = channel.callTo('moveFile');
      expect(call['fromRelativePath'], 'Documents/DocScanly/A/');
      expect(call['fromDisplayName'], 'Receipt.pdf');
      expect(call['toRelativePath'], 'Documents/DocScanly/B/');
      expect(call['toDisplayName'], 'Invoice.pdf');
    });

    test('rename drops the stale cached copy', () async {
      final from = LibraryPath.parse('Receipt.pdf');
      final materialised = await store.materialise(from);

      await store.rename(from, LibraryPath.parse('Invoice.pdf'));

      expect(File(materialised.valueOrNull!).existsSync(), isFalse);
    });

    test('delete removes the item and its cached copy', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      final materialised = await store.materialise(path);

      final result = await store.delete(path);

      expect(result.isSuccess, isTrue);
      expect(channel.callTo('deleteFile')['displayName'], 'Receipt.pdf');
      expect(File(materialised.valueOrNull!).existsSync(), isFalse);
    });
  });

  group('totalBytes', () {
    test('sums every item in the tree', () async {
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
  });

  group('failure mapping', () {
    test('a full disk maps to storageFull', () async {
      channel.failures['writeFile'] = const MediaStoreException(
        MediaStoreException.codeStorageFull,
        'ENOSPC',
      );

      final result = await store.writeFile(
        LibraryPath.parse('A.pdf'),
        await sourceFile('a'),
      );

      expect(result.failureOrNull, isA<StorageFullFailure>());
    });

    test('an unknown platform code maps to storage', () {
      expect(
        mapMediaStoreError(const MediaStoreException('io_error', 'x')),
        isA<StorageFailure>(),
      );
    });

    test('anything else maps to unexpected', () {
      expect(mapMediaStoreError(StateError('x')), isA<UnexpectedFailure>());
    });
  });

  group('MediaStoreItem.fromMap', () {
    test('reads the channel form', () {
      final item = MediaStoreItem.fromMap(const {
        'relativePath': 'Documents/DocScanly/',
        'displayName': 'A.pdf',
        'size': 12,
        'modified': 1750000000,
      });

      expect(item.displayName, 'A.pdf');
      expect(item.sizeBytes, 12);
      // MediaStore reports seconds; a millisecond reading would land in 1970.
      expect(item.modifiedAt!.year, greaterThan(2020));
    });

    test('tolerates a missing size and timestamp', () {
      final item = MediaStoreItem.fromMap(const {'displayName': 'A.pdf'});

      expect(item.sizeBytes, 0);
      expect(item.modifiedAt, isNull);
    });
  });
}
