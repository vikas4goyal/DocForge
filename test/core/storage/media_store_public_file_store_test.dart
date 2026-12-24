import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/storage/public_storage/media_store_channel.dart';
import 'package:doc_scanly/core/storage/public_storage/media_store_public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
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

  /// Whether the fake reports storage access as missing, as a device on
  /// Android 9 or earlier does until the user grants it.
  bool storagePermissionMissing = false;

  /// How many times the store asked whether storage access is missing.
  ///
  /// Counted apart from [calls]: the question precedes every initialise, and
  /// recording it there would make each test that looks at the first call
  /// depend on it.
  int storagePermissionChecks = 0;

  @override
  Future<bool> needsStoragePermission() async {
    storagePermissionChecks++;
    final failure = failures['needsStoragePermission'];
    if (failure != null) throw failure;
    return storagePermissionMissing;
  }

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
  Future<({int sizeBytes, DateTime? modifiedAt})?> stat({
    required String relativePath,
    required String displayName,
  }) async {
    _record('stat', {'relativePath': relativePath, 'displayName': displayName});
    final item = (items[relativePath] ?? const <MediaStoreItem>[])
        .where((row) => row.displayName == displayName)
        .firstOrNull;
    return item == null
        ? null
        : (sizeBytes: item.sizeBytes, modifiedAt: item.modifiedAt);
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

    test('names that differ only in punctuation or script get their own '
        'copies', () async {
      final copies = <String>{};
      for (final relative in [
        'A B.pdf',
        'A_B.pdf',
        'A/B.pdf',
        'रसीद.pdf',
        'चालान.pdf',
      ]) {
        final result = await store.materialise(LibraryPath.parse(relative));
        copies.add(result.valueOrNull!);
      }

      expect(copies, hasLength(5));
      // Each copy sits in a folder named by sixteen hex digits and nothing
      // else: half of all keys once came out with a leading minus sign.
      for (final copy in copies) {
        final folder = File(
          copy,
        ).parent.uri.pathSegments.where((segment) => segment.isNotEmpty).last;
        expect(folder, matches(RegExp(r'^[0-9a-f]{16}$')));
      }
    });

    test('the copy keeps the document\'s own file name', () async {
      final result = await store.materialise(
        LibraryPath.parse('Invoices/Água & luz.pdf'),
      );

      expect(result.valueOrNull, endsWith('/Água & luz.pdf'));
    });

    test('releasing a copy leaves nothing behind in the cache', () async {
      final path = LibraryPath.parse('Receipt.pdf');
      final result = await store.materialise(path);
      final cache = File(result.valueOrNull!).parent.parent;

      await store.releaseMaterialised(path);

      expect(cache.listSync(), isEmpty);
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

  // One document has one cached copy, and several things read it at once.
  // The first to finish used to delete it under the others, and every request
  // rewrote it in place under whoever had it open.
  group('shared materialised copies', () {
    final path = LibraryPath.parse('Receipt.pdf');

    int copies() =>
        channel.calls.where((call) => call.method == 'copyToCache').length;

    test('a second holder shares the copy instead of rewriting it', () async {
      final viewer = await store.materialise(path);
      final before = File(viewer.valueOrNull!).statSync();

      final thumbnail = await store.materialise(path);

      expect(thumbnail.valueOrNull, viewer.valueOrNull);
      expect(copies(), 1);
      expect(File(viewer.valueOrNull!).statSync().modified, before.modified);
    });

    test('one holder releasing leaves the copy for the other', () async {
      final viewer = await store.materialise(path);
      await store.materialise(path);

      await store.releaseMaterialised(path);

      expect(File(viewer.valueOrNull!).existsSync(), isTrue);

      await store.releaseMaterialised(path);

      expect(File(viewer.valueOrNull!).existsSync(), isFalse);
    });

    test('two requests made together make one copy', () async {
      final results = await Future.wait([
        store.materialise(path),
        store.materialise(path),
      ]);

      expect(results.map((result) => result.valueOrNull).toSet(), hasLength(1));
      expect(copies(), 1);

      await store.releaseMaterialised(path);
      expect(File(results.first.valueOrNull!).existsSync(), isTrue);
    });

    test('a release by something that holds no copy deletes nothing', () async {
      final other = MediaStorePublicFileStore(
        channel: channel,
        cacheDirectory: cache,
      );
      final held = await other.materialise(path);

      // This store never materialised the path, so the copy is not its own.
      final result = await store.releaseMaterialised(path);

      expect(result.isSuccess, isTrue);
      expect(File(held.valueOrNull!).existsSync(), isTrue);
    });

    test('a failed copy leaves no hold behind', () async {
      channel.failures['copyToCache'] = const MediaStoreException(
        MediaStoreException.codeNotFound,
        'absent',
      );
      expect((await store.materialise(path)).isFailure, isTrue);
      channel.failures.clear();

      final held = await store.materialise(path);
      await store.releaseMaterialised(path);

      // One hold, one release: had the failed attempt been counted, the copy
      // would still be there.
      expect(File(held.valueOrNull!).existsSync(), isFalse);
      expect(Directory('${cache.path}/materialised').listSync(), isEmpty);
    });

    test('a held copy is replaced after the document is rewritten', () async {
      final viewer = await store.materialise(path);
      final copiesBefore = copies();

      final written = await store.writeFile(path, await sourceFile('new.pdf'));

      expect(written.valueOrNull, viewer.valueOrNull);
      expect(
        copies(),
        copiesBefore + 1,
        reason: 'the old bytes are not reused',
      );
      // And the fresh copy is shared from then on.
      await store.materialise(path);
      expect(copies(), copiesBefore + 1);
    });

    test('a reader that has the copy open keeps the bytes it opened', () async {
      final versioned = _SlowCopyChannel()..release.complete();
      final versionedStore = MediaStorePublicFileStore(
        channel: versioned,
        cacheDirectory: cache,
      );
      final viewer = await versionedStore.materialise(path);
      final open = File(viewer.valueOrNull!).openSync();
      addTearDown(open.closeSync);

      versioned.contents = 'a second and rather longer version';
      await versionedStore.writeFile(path, await sourceFile('new.pdf'));

      // Replaced in one step: the open file is still the whole first copy,
      // and the path now leads to the whole second one.
      expect(String.fromCharCodes(open.readSync(100)), 'first version');
      expect(
        File(viewer.valueOrNull!).readAsStringSync(),
        'a second and rather longer version',
      );
      expect(
        File(
          viewer.valueOrNull!,
        ).parent.listSync().map((entity) => entity.uri.pathSegments.last),
        ['Receipt.pdf'],
        reason: 'no working file is left beside the copy',
      );
    });

    // Saving hands back a readable path but nobody releases it. Were that
    // counted as a reader, every later reader would be given the saved bytes
    // for as long as the copy stayed cached, even after another app changed
    // the document.
    test('the copy a write leaves is not shared with later readers', () async {
      await store.writeFile(path, await sourceFile('in.pdf'));
      final afterWrite = copies();

      final reader = await store.materialise(path);

      expect(copies(), afterWrite + 1);

      await store.releaseMaterialised(path);
      expect(File(reader.valueOrNull!).existsSync(), isFalse);
    });

    // What compressing a document in place does while the Compress screen
    // holds the source: borrow it to back it up, publish the result, borrow it
    // again to read that back, and give both borrows back.
    test('a screen\'s copy outlives an overwrite that borrows and returns '
        'it', () async {
      final screen = await store.materialise(path);

      await store.materialise(path);
      await store.writeFile(path, await sourceFile('smaller.pdf'));
      await store.materialise(path);
      await store.releaseMaterialised(path);
      await store.releaseMaterialised(path);

      expect(File(screen.valueOrNull!).existsSync(), isTrue);

      // And once the screen lets go, nothing is left counted as held.
      await store.releaseMaterialised(path);
      expect(File(screen.valueOrNull!).existsSync(), isFalse);
    });

    test('releasing after a write alone still clears its copy', () async {
      final written = await store.writeFile(path, await sourceFile('in.pdf'));

      await store.releaseMaterialised(path);

      expect(File(written.valueOrNull!).existsSync(), isFalse);
    });

    // The viewer holds its copy for as long as the document stays cached.
    // Moving the folder away and saving a new document under the old path
    // used to be safe only because every request copied again.
    test('a held copy is not reused after its folder is changed', () async {
      final nested = LibraryPath.parse('Bills/Receipt.pdf');
      for (final change in <Future<Object?> Function()>[
        () => store.renameFolder(['Bills'], 'Old bills'),
        () => store.moveFolder(['Bills'], ['Archive']),
        () => store.deleteFolder(['Bills']),
        () => store.moveFolderToTrash('t1', ['Bills']),
        () => store.restoreFolderFromTrash('t1', 'Bills', ['Bills']),
        () => store.restoreFileFromTrash('t2', 'Receipt.pdf', nested),
      ]) {
        await store.materialise(nested);
        final before = copies();

        await change();
        await store.materialise(nested);

        expect(copies(), before + 1);
      }
    });

    // Nothing tells this app when another one saves over a PDF in the shared
    // folder, so a copy somebody is holding is checked against the document
    // before it is handed to anyone else.
    group('a document changed by another app', () {
      const folder = 'Documents/DocScanly/';

      void publicFileIs({required int sizeBytes, required DateTime modified}) {
        channel.items[folder] = [
          MediaStoreItem(
            relativePath: folder,
            displayName: 'Receipt.pdf',
            sizeBytes: sizeBytes,
            modifiedAt: modified,
          ),
        ];
      }

      test('is copied again for the next reader', () async {
        publicFileIs(sizeBytes: 10, modified: DateTime.utc(2026));
        final viewer = await store.materialise(path);
        expect(copies(), 1);

        publicFileIs(sizeBytes: 12, modified: DateTime.utc(2026, 1, 2));
        final reader = await store.materialise(path);

        expect(reader.valueOrNull, viewer.valueOrNull);
        expect(copies(), 2);
        // And the fresh copy is shared from then on.
        await store.materialise(path);
        expect(copies(), 2);
      });

      test('with the same size is still noticed by its date', () async {
        publicFileIs(sizeBytes: 10, modified: DateTime.utc(2026));
        await store.materialise(path);

        publicFileIs(sizeBytes: 10, modified: DateTime.utc(2026, 1, 2));
        await store.materialise(path);

        expect(copies(), 2);
      });

      test('keeps every reader\'s hold on the replaced copy', () async {
        publicFileIs(sizeBytes: 10, modified: DateTime.utc(2026));
        final viewer = await store.materialise(path);
        publicFileIs(sizeBytes: 12, modified: DateTime.utc(2026, 1, 2));
        await store.materialise(path);

        await store.releaseMaterialised(path);
        expect(File(viewer.valueOrNull!).existsSync(), isTrue);

        await store.releaseMaterialised(path);
        expect(File(viewer.valueOrNull!).existsSync(), isFalse);
      });

      test('an unchanged document is shared without another copy', () async {
        publicFileIs(sizeBytes: 10, modified: DateTime.utc(2026));
        await store.materialise(path);

        await store.materialise(path);

        expect(copies(), 1);
      });

      test('a document that cannot be checked is copied again', () async {
        publicFileIs(sizeBytes: 10, modified: DateTime.utc(2026));
        await store.materialise(path);
        channel.failures['stat'] = const MediaStoreException('io_error', 'x');

        final reader = await store.materialise(path);

        expect(reader.isSuccess, isTrue);
        expect(copies(), 2);
      });

      test('two requests made together after the change make one '
          'copy', () async {
        publicFileIs(sizeBytes: 10, modified: DateTime.utc(2026));
        await store.materialise(path);
        publicFileIs(sizeBytes: 12, modified: DateTime.utc(2026, 1, 2));

        await Future.wait([store.materialise(path), store.materialise(path)]);

        expect(copies(), 2);
      });
    });

    test('a copy the system cleared from the cache is made again', () async {
      final first = await store.materialise(path);
      File(first.valueOrNull!).deleteSync();

      final second = await store.materialise(path);

      expect(File(second.valueOrNull!).existsSync(), isTrue);
      expect(copies(), 2);
    });

    test('a held copy is still evicted beyond the limit', () async {
      final small = MediaStorePublicFileStore(
        channel: channel,
        cacheDirectory: cache,
        materialisedCacheLimit: 2,
      );
      // Opened and never released, as the viewer does.
      final a = await small.materialise(LibraryPath.parse('A.pdf'));
      await small.materialise(LibraryPath.parse('B.pdf'));
      await small.materialise(LibraryPath.parse('C.pdf'));
      expect(File(a.valueOrNull!).existsSync(), isFalse);

      // Someone else opens A again; the evicted holder then lets go. The
      // copy is the newer reader's and has to outlive that late release.
      final again = await small.materialise(LibraryPath.parse('A.pdf'));
      await small.releaseMaterialised(LibraryPath.parse('A.pdf'));

      expect(File(again.valueOrNull!).existsSync(), isTrue);

      await small.releaseMaterialised(LibraryPath.parse('A.pdf'));

      expect(File(again.valueOrNull!).existsSync(), isFalse);
    });

    test('an evicted holder letting go with no newer copy deletes '
        'nothing', () async {
      final small = MediaStorePublicFileStore(
        channel: channel,
        cacheDirectory: cache,
        materialisedCacheLimit: 1,
      );
      await small.materialise(LibraryPath.parse('A.pdf'));
      final b = await small.materialise(LibraryPath.parse('B.pdf'));

      final result = await small.releaseMaterialised(
        LibraryPath.parse('A.pdf'),
      );

      expect(result.isSuccess, isTrue);
      expect(File(b.valueOrNull!).existsSync(), isTrue);
    });

    test('rename, delete and Trash drop the copy however many hold '
        'it', () async {
      for (final remove in <Future<Object?> Function(LibraryPath)>[
        (from) => store.rename(from, LibraryPath.parse('Renamed.pdf')),
        (from) => store.delete(from),
        (from) => store.moveFileToTrash('t1', from),
        (from) =>
            store.deleteCreated(CreatedFile(path: from, token: 'content://1')),
      ]) {
        final first = await store.materialise(path);
        await store.materialise(path);

        await remove(path);

        expect(File(first.valueOrNull!).existsSync(), isFalse);
        // The two holders from before let go later, after someone else has
        // opened what is at the path now. They take nothing with them.
        final next = await store.materialise(path);
        await store.releaseMaterialised(path);
        await store.releaseMaterialised(path);
        expect(File(next.valueOrNull!).existsSync(), isTrue);

        await store.releaseMaterialised(path);
        expect(File(next.valueOrNull!).existsSync(), isFalse);
      }
    });

    test('a document rewritten while its copy is being made is copied '
        'again', () async {
      final slow = _SlowCopyChannel();
      final slowStore = MediaStorePublicFileStore(
        channel: slow,
        cacheDirectory: cache,
      );
      final early = slowStore.materialise(path);
      await slow.started.future;

      // The document changes while the first copy is still being written,
      // and a second caller asks for it after the change.
      slow.contents = 'second version';
      final written = slowStore.writeFile(path, await sourceFile('new.pdf'));
      slow.release.complete();
      await early;

      expect(
        File((await written).valueOrNull!).readAsStringSync(),
        'second version',
      );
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

/// A channel whose first copy waits until the test lets it finish.
class _SlowCopyChannel extends FakeMediaStoreChannel {
  final Completer<void> started = Completer<void>();
  final Completer<void> release = Completer<void>();
  String contents = 'first version';
  bool _held = false;

  @override
  Future<void> copyToCache({
    required String relativePath,
    required String displayName,
    required String destinationPath,
  }) async {
    final snapshot = contents;
    if (!_held) {
      _held = true;
      started.complete();
      await release.future;
    }
    File(destinationPath)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(snapshot);
  }
}
