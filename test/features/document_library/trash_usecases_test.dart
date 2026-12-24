import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/previews/fixtures/fixtures.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/application/usecases/trash_usecases.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// A document repository whose writes can fail while its reads still work.
///
/// The shared fake fails every operation at once, which stops a restore at its
/// first read and never reaches the writes that follow the file move.
class _FlakyDocuments extends FakeDocumentRepository {
  _FlakyDocuments([super.initial]);

  /// Decides, for each save, whether it fails.
  bool Function(Document document)? failsSave;

  @override
  Future<Result<Document>> save(Document document) async {
    if (failsSave?.call(document) ?? false) {
      return const Result<Document>.failure(Failure.storage());
    }
    return super.save(document);
  }
}

/// A folder repository whose writes can fail while its reads still work.
class _FlakyFolders extends FakeFolderRepository {
  /// Decides, for each save, whether it fails.
  bool Function(Folder folder)? failsSave;

  @override
  Future<Result<Folder>> save(Folder folder) async {
    if (failsSave?.call(folder) ?? false) {
      return const Result<Folder>.failure(Failure.storage());
    }
    return super.save(folder);
  }
}

/// A Trash repository that can refuse to remove an entry.
class _FlakyTrash extends FakeTrashRepository {
  /// Whether removing an entry fails.
  bool failsDelete = false;

  @override
  Future<Result<void>> delete(TrashId id) async {
    if (failsDelete) return const Result<void>.failure(Failure.storage());
    return super.delete(id);
  }
}

/// A store that says what it could not find, as the device stores do.
///
/// A failure carrying a detail is not equal to a bare one, so this catches a
/// comparison that only the in-memory store's bare failure would satisfy.
class _ExplainingStore extends InMemoryPublicFileStore {
  static Result<T> _explained<T>(Result<T> result) =>
      result.failureOrNull is NotFoundFailure
      ? Result<T>.failure(const Failure.notFound(debugDetail: 'no such file'))
      : result;

  @override
  Future<Result<List<PublicEntry>>> list(List<String> folders) async =>
      _explained(await super.list(folders));

  @override
  Future<Result<void>> restoreFileFromTrash(
    String trashId,
    String originalName,
    LibraryPath destination,
  ) async => _explained(
    await super.restoreFileFromTrash(trashId, originalName, destination),
  );
}

/// Where the store keeps [name] while it is in the Trash entry [trashId].
String _inTrash(String trashId, String name) =>
    '$publicTrashFolderName/$trashId/payload/$name';

void main() {
  late _FlakyDocuments documents;
  late _FlakyTrash trash;
  late _FlakyFolders folders;
  late InMemoryPublicFileStore store;
  late FixedClock clock;
  late SequentialIdGenerator ids;

  setUp(() {
    documents = _FlakyDocuments([sampleDocument]);
    trash = _FlakyTrash();
    folders = _FlakyFolders();
    store = InMemoryPublicFileStore();
    store.files[sampleDocument.relativePath] = 'pdf';
    clock = FixedClock(DateTime.utc(2026, 8, 3));
    ids = SequentialIdGenerator(prefix: 'trash');
  });

  test(
    'moves a document out of active queries and keeps it recoverable',
    () async {
      final result = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(sampleDocument.id);

      expect(result.isSuccess, isTrue);
      expect((await documents.query()).valueOrNull, isEmpty);
      expect(
        documents.documents[sampleDocument.id]!.trashId,
        const TrashId('trash-1'),
      );
      expect((await store.list(const [])).valueOrNull, isEmpty);
      expect((await store.trashPayloadExists('trash-1')).valueOrNull, isTrue);
    },
  );

  test(
    'moves unknown files and nested empty folders with a folder tree',
    () async {
      store.folderPaths.addAll({
        'Projects',
        'Projects/Nested',
        'Projects/Empty',
      });
      store.files['Projects/Nested/readme.txt'] = 'unknown';
      await folders.save(
        Folder(
          id: const FolderId('projects'),
          name: 'Projects',
          relativePath: 'Projects',
          createdAt: DateTime.utc(2026),
        ),
      );
      await folders.save(
        Folder(
          id: const FolderId('nested-folder'),
          name: 'Nested',
          relativePath: 'Projects/Nested',
          createdAt: DateTime.utc(2026),
        ),
      );
      final nestedDocument = sampleDocument.copyWith(
        id: const DocumentId('nested'),
        libraryPath: LibraryPath.parse('Projects/Nested/Scan.pdf'),
      );
      documents.documents[nestedDocument.id] = nestedDocument;
      store.files[nestedDocument.relativePath] = 'pdf';

      final result = await MoveFolderTreeToTrash(
        documents,
        folders,
        trash,
        store,
        clock,
        ids,
      )(const ['Projects']);

      expect(result.valueOrNull!.inventory.documentCount, 1);
      expect(result.valueOrNull!.inventory.otherFileCount, 1);
      expect(result.valueOrNull!.inventory.folderCount, 2);
      expect(result.valueOrNull!.folderIds, hasLength(2));
      expect((await folders.all()).valueOrNull, isEmpty);
      expect(
        (await store.list(const [])).valueOrNull!.map((entry) => entry.name),
        [sampleDocument.fileName],
      );
      expect(documents.documents[nestedDocument.id]!.trashId, isNotNull);

      await RestoreTrashEntry(trash, documents, folders, store)(
        result.valueOrNull!.id,
      );
      expect((await folders.all()).valueOrNull, hasLength(2));
      expect(
        (await folders.findByRelativePath('Projects/Nested')).valueOrNull,
        isNotNull,
      );
    },
  );

  test(
    'restore uses a recovered suffix on conflict and preserves metadata',
    () async {
      final moved = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(sampleDocument.id);
      store.files[sampleDocument.relativePath] = 'replacement';

      final restored = await RestoreTrashEntry(
        trash,
        documents,
        folders,
        store,
      )(moved.valueOrNull!.id);

      expect(restored.valueOrNull, 'Invoice — Acme Ltd (Recovered 1).pdf');
      final document = documents.documents[sampleDocument.id]!;
      expect(document.trashId, isNull);
      expect(document.isFavourite, sampleDocument.isFavourite);
      expect(document.isArchived, sampleDocument.isArchived);
      expect(
        document.libraryPath.fileName,
        'Invoice — Acme Ltd (Recovered 1).pdf',
      );
      expect(document.title, 'Invoice — Acme Ltd (Recovered 1)');
      expect(trash.entries, isEmpty);
    },
  );

  test('restore recreates a folder that has gone since', () async {
    final filed = sampleDocument.copyWith(
      id: const DocumentId('filed'),
      libraryPath: LibraryPath.parse('Bills/Water.pdf'),
    );
    documents.documents[filed.id] = filed;
    store.folderPaths.add('Bills');
    store.files[filed.relativePath] = 'water';
    final moved = await MoveDocumentToTrash(
      documents,
      trash,
      store,
      clock,
      ids,
    )(filed.id);
    store.folderPaths.remove('Bills');

    final restored = await RestoreTrashEntry(trash, documents, folders, store)(
      moved.valueOrNull!.id,
    );

    expect(restored.valueOrNull, 'Bills/Water.pdf');
    expect(store.files['Bills/Water.pdf'], 'water');
    expect(documents.documents[filed.id]!.trashId, isNull);
  });

  test('restore keeps the entry when the record cannot be updated', () async {
    final moved = await MoveDocumentToTrash(
      documents,
      trash,
      store,
      clock,
      ids,
    )(sampleDocument.id);
    documents.failure = const Failure.storage();

    final restored = await RestoreTrashEntry(trash, documents, folders, store)(
      moved.valueOrNull!.id,
    );

    expect(restored.failureOrNull, const Failure.storage());
    expect(trash.entries, hasLength(1));
  });

  group('a restore that cannot finish', () {
    RestoreTrashEntry restore() =>
        RestoreTrashEntry(trash, documents, folders, store);

    PurgeTrashEntry purge() => PurgeTrashEntry(
      trash,
      folders,
      store,
      PurgeDocument(
        documents,
        FakePageRepository(),
        store,
        FakeDocumentFileStore(),
        InMemorySecureStore(),
      ),
      documents,
    );

    /// Trashes a `Projects` folder holding two documents and a folder record.
    ///
    /// Nothing else is left in the library, so a test can assert on all of it.
    Future<TrashId> trashProjects() async {
      documents.documents.clear();
      store.files.clear();
      store.folderPaths.add('Projects');
      await folders.save(
        Folder(
          id: const FolderId('projects'),
          name: 'Projects',
          relativePath: 'Projects',
          createdAt: DateTime.utc(2026),
        ),
      );
      for (final name in ['One', 'Two']) {
        final document = sampleDocument.copyWith(
          id: DocumentId(name),
          title: name,
          libraryPath: LibraryPath.parse('Projects/$name.pdf'),
        );
        documents.documents[document.id] = document;
        store.files[document.relativePath] = name;
      }
      final moved = await MoveFolderTreeToTrash(
        documents,
        folders,
        trash,
        store,
        clock,
        ids,
      )(const ['Projects']);
      return moved.valueOrNull!.id;
    }

    test('goes back to Trash when the document cannot be updated, and a '
        'second try restores it', () async {
      final moved = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(sampleDocument.id);
      final id = moved.valueOrNull!.id;
      documents.failsSave = (document) => document.trashId == null;

      final failed = await restore()(id);

      expect(failed.failureOrNull, const Failure.storage());
      expect(trash.entries, hasLength(1));
      expect(store.files.keys, [_inTrash(id.value, sampleDocument.fileName)]);
      expect(documents.documents[sampleDocument.id]!.trashId, id);

      documents.failsSave = null;
      final retried = await restore()(id);

      expect(retried.valueOrNull, sampleDocument.relativePath);
      expect(store.files.keys, [sampleDocument.relativePath]);
      expect(documents.documents[sampleDocument.id]!.trashId, isNull);
      expect(trash.entries, isEmpty);
    });

    test('a second try still finds a document whose first try had to pick '
        'another name', () async {
      final moved = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(sampleDocument.id);
      final id = moved.valueOrNull!.id;
      store.files[sampleDocument.relativePath] = 'replacement';
      documents.failsSave = (document) => document.trashId == null;

      final failed = await restore()(id);

      expect(failed.failureOrNull, const Failure.storage());
      expect(store.files[sampleDocument.relativePath], 'replacement');
      expect(store.files, hasLength(2));

      documents.failsSave = null;
      final retried = await restore()(id);

      expect(retried.valueOrNull, 'Invoice — Acme Ltd (Recovered 1).pdf');
      expect(store.files['Invoice — Acme Ltd (Recovered 1).pdf'], 'pdf');
      expect(store.files[sampleDocument.relativePath], 'replacement');
      expect(
        documents.documents[sampleDocument.id]!.title,
        'Invoice — Acme Ltd (Recovered 1)',
      );
      expect(trash.entries, isEmpty);
    });

    group('after a first try that had to pick another name', () {
      late TrashId id;

      setUp(() async {
        final moved = await MoveDocumentToTrash(
          documents,
          trash,
          store,
          clock,
          ids,
        )(sampleDocument.id);
        id = moved.valueOrNull!.id;
        store.files[sampleDocument.relativePath] = 'replacement';
        documents.failsSave = (document) => document.trashId == null;
        await restore()(id);
        documents.failsSave = null;
      });

      test('a second try takes the original name once it is free', () async {
        store.files.remove(sampleDocument.relativePath);

        final retried = await restore()(id);

        expect(retried.valueOrNull, sampleDocument.relativePath);
        expect(store.files.keys, [sampleDocument.relativePath]);
        expect(store.files[sampleDocument.relativePath], 'pdf');
        final document = documents.documents[sampleDocument.id]!;
        expect(document.title, sampleDocument.title);
        expect(document.trashId, isNull);
        expect(trash.entries, isEmpty);
      });

      test('a second try moves on when that name has been taken too', () async {
        store.files['Invoice — Acme Ltd (Recovered 1).pdf'] = 'another';

        final retried = await restore()(id);

        expect(retried.valueOrNull, 'Invoice — Acme Ltd (Recovered 2).pdf');
        expect(store.files['Invoice — Acme Ltd (Recovered 2).pdf'], 'pdf');
        expect(store.files['Invoice — Acme Ltd (Recovered 1).pdf'], 'another');
        expect(
          documents.documents[sampleDocument.id]!.title,
          'Invoice — Acme Ltd (Recovered 2)',
        );
        expect(trash.entries, isEmpty);
      });
    });

    test('a second try finds it on a store that explains what is missing, in '
        'a folder that has gone', () async {
      store = _ExplainingStore();
      final filed = sampleDocument.copyWith(
        id: const DocumentId('filed'),
        libraryPath: LibraryPath.parse('Bills/Water.pdf'),
      );
      documents.documents[filed.id] = filed;
      store.folderPaths.add('Bills');
      store.files[filed.relativePath] = 'water';
      final moved = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(filed.id);
      final id = moved.valueOrNull!.id;
      store.files[filed.relativePath] = 'replacement';
      documents.failsSave = (document) => document.trashId == null;
      await restore()(id);
      documents.failsSave = null;

      final retried = await restore()(id);

      expect(retried.valueOrNull, 'Bills/Water (Recovered 1).pdf');
      expect(store.files['Bills/Water (Recovered 1).pdf'], 'water');

      // The same store, asked to restore into a folder that no longer exists.
      final again = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(filed.id);
      store.files.remove('Bills/Water.pdf');
      store.folderPaths.remove('Bills');

      final recreated = await restore()(again.valueOrNull!.id);

      expect(recreated.valueOrNull, 'Bills/Water (Recovered 1).pdf');
    });

    test('puts a whole folder back when one of its documents cannot be '
        'updated', () async {
      final id = await trashProjects();
      var madeLive = 0;
      documents.failsSave = (document) =>
          document.trashId == null && ++madeLive == 2;

      final failed = await restore()(id);

      expect(failed.failureOrNull, const Failure.storage());
      expect(trash.entries, hasLength(1));
      expect(store.folderPaths, isNot(contains('Projects')));
      expect(store.files[_inTrash(id.value, 'Projects/One.pdf')], 'One');
      expect(store.files[_inTrash(id.value, 'Projects/Two.pdf')], 'Two');
      for (final name in ['One', 'Two']) {
        final document = documents.documents[DocumentId(name)]!;
        expect(document.trashId, id);
        expect(document.relativePath, 'Projects/$name.pdf');
      }

      documents.failsSave = null;
      final retried = await restore()(id);

      expect(retried.valueOrNull, 'Projects');
      expect(store.files['Projects/One.pdf'], 'One');
      expect(store.files['Projects/Two.pdf'], 'Two');
      expect(
        documents.documents.values.map((document) => document.trashId),
        everyElement(isNull),
      );
      expect((await folders.all()).valueOrNull, hasLength(1));
      expect(trash.entries, isEmpty);
    });

    test('puts a whole folder back when its folder record cannot be '
        'updated', () async {
      final id = await trashProjects();
      folders.failsSave = (folder) => folder.trashId == null;

      final failed = await restore()(id);

      expect(failed.failureOrNull, const Failure.storage());
      expect(store.files[_inTrash(id.value, 'Projects/One.pdf')], 'One');
      expect(
        documents.documents[const DocumentId('One')]!.trashId,
        id,
        reason: 'a document saved before the failure is trashed again',
      );
      expect(documents.documents[const DocumentId('Two')]!.trashId, id);

      folders.failsSave = null;
      final retried = await restore()(id);

      expect(retried.valueOrNull, 'Projects');
      expect(store.files['Projects/Two.pdf'], 'Two');
      expect(folders.folders[const FolderId('projects')]!.trashId, isNull);
      expect(trash.entries, isEmpty);
    });

    test('moves nothing when a record cannot be read', () async {
      final id = await trashProjects();
      folders.failure = const Failure.storage();

      final failed = await restore()(id);

      expect(failed.failureOrNull, const Failure.storage());
      expect(trash.entries, hasLength(1));
      expect(store.files[_inTrash(id.value, 'Projects/One.pdf')], 'One');
      expect(documents.documents[const DocumentId('One')]!.trashId, id);

      folders.failure = null;
      final retried = await restore()(id);

      expect(retried.valueOrNull, 'Projects');
      expect(folders.folders[const FolderId('projects')]!.trashId, isNull);
    });

    test('a second try finishes a folder that could not be put back', () async {
      final id = await trashProjects();
      var madeLive = 0;
      // The second document cannot be made live, and the first cannot be
      // trashed again, so the folder stays restored with one record behind.
      documents.failsSave = (document) =>
          document.trashId != null || ++madeLive == 2;

      final failed = await restore()(id);

      expect(failed.failureOrNull, const Failure.storage());
      expect(store.files['Projects/One.pdf'], 'One');
      expect(store.files['Projects/Two.pdf'], 'Two');
      expect(
        documents.documents.values.where((d) => d.trashId == null),
        hasLength(1),
      );

      documents.failsSave = null;
      final retried = await restore()(id);

      expect(retried.valueOrNull, 'Projects');
      expect(store.files.keys, ['Projects/One.pdf', 'Projects/Two.pdf']);
      expect(
        documents.documents.values.map((document) => document.relativePath),
        unorderedEquals(['Projects/One.pdf', 'Projects/Two.pdf']),
      );
      expect(
        documents.documents.values.map((document) => document.trashId),
        everyElement(isNull),
      );
      expect(folders.folders[const FolderId('projects')]!.trashId, isNull);
      expect(trash.entries, isEmpty);
    });

    test('goes back to Trash when the entry cannot be removed', () async {
      final moved = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(sampleDocument.id);
      final id = moved.valueOrNull!.id;
      trash.failsDelete = true;

      final failed = await restore()(id);

      expect(failed.failureOrNull, const Failure.storage());
      expect(store.files.keys, [_inTrash(id.value, sampleDocument.fileName)]);
      expect(documents.documents[sampleDocument.id]!.trashId, id);

      trash.failsDelete = false;
      final retried = await restore()(id);

      expect(retried.valueOrNull, sampleDocument.relativePath);
      expect(store.files.keys, [sampleDocument.relativePath]);
      expect(trash.entries, isEmpty);
    });

    /// Restores the sample document but leaves its entry behind: the entry
    /// cannot be removed, and the document cannot be marked as trashed again.
    Future<TrashId> restoreLeavingEntry() async {
      final moved = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(sampleDocument.id);
      final id = moved.valueOrNull!.id;
      trash.failsDelete = true;
      documents.failsSave = (document) => document.trashId != null;
      final failed = await restore()(id);
      expect(failed.failureOrNull, const Failure.storage());
      expect(documents.documents[sampleDocument.id]!.trashId, isNull);
      trash.failsDelete = false;
      documents.failsSave = null;
      return id;
    }

    test('a second try only removes the entry when everything else was '
        'restored', () async {
      final id = await restoreLeavingEntry();

      final retried = await restore()(id);

      expect(retried.valueOrNull, sampleDocument.relativePath);
      expect(store.files.keys, [sampleDocument.relativePath]);
      expect(documents.documents[sampleDocument.id]!.trashId, isNull);
      expect(trash.entries, isEmpty);
    });

    test(
      'emptying Trash keeps a document a restore already made live',
      () async {
        await restoreLeavingEntry();

        final emptied = await EmptyTrash(trash, purge())();

        expect(emptied.isSuccess, isTrue);
        expect(store.files[sampleDocument.relativePath], 'pdf');
        expect(documents.documents[sampleDocument.id]!.trashId, isNull);
        expect(trash.entries, isEmpty);
      },
    );

    test('emptying Trash keeps the files of a folder that could not be put '
        'back', () async {
      final id = await trashProjects();
      var madeLive = 0;
      documents.failsSave = (document) =>
          document.trashId != null || ++madeLive == 2;
      await restore()(id);
      documents.failsSave = null;

      final emptied = await EmptyTrash(trash, purge())();

      expect(emptied.isSuccess, isTrue);
      expect(store.files['Projects/One.pdf'], 'One');
      expect(store.files['Projects/Two.pdf'], 'Two');
      // The record that was live again is kept; the one still marked as
      // trashed goes with the entry, and its file is left for the next scan of
      // the folder to pick up.
      expect(documents.documents.values.single.trashId, isNull);
      expect(trash.entries, isEmpty);
    });
  });

  group('restoring a document into its folder', () {
    late Document filed;

    setUp(() {
      filed = sampleDocument.copyWith(
        id: const DocumentId('filed'),
        libraryPath: LibraryPath.parse('Receipts/a.pdf'),
        folderId: const FolderId('receipts'),
      );
      documents.documents[filed.id] = filed;
      store.folderPaths.add('Receipts');
      store.files[filed.relativePath] = 'a';
    });

    /// Trashes the document, then renames its folder to `Invoices`.
    Future<TrashId> trashThenRenameFolder() async {
      await folders.save(
        Folder(
          id: const FolderId('receipts'),
          name: 'Receipts',
          relativePath: 'Receipts',
          createdAt: DateTime.utc(2026),
        ),
      );
      final moved = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(filed.id);
      await store.renameFolder(const ['Receipts'], 'Invoices');
      await folders.save(
        folders.folders[const FolderId('receipts')]!.copyWith(
          name: 'Invoices',
          relativePath: 'Invoices',
        ),
      );
      return moved.valueOrNull!.id;
    }

    test(
      'drops the assignment to a folder that has since been renamed',
      () async {
        final id = await trashThenRenameFolder();

        final restored = await RestoreTrashEntry(
          trash,
          documents,
          folders,
          store,
        )(id);

        expect(restored.valueOrNull, 'Receipts/a.pdf');
        expect(documents.documents[filed.id]!.folderId, isNull);
      },
    );

    test('takes the folder now recorded at that path', () async {
      final id = await trashThenRenameFolder();
      await folders.save(
        Folder(
          id: const FolderId('new-receipts'),
          name: 'Receipts',
          relativePath: 'Receipts',
          createdAt: DateTime.utc(2026),
        ),
      );

      await RestoreTrashEntry(trash, documents, folders, store)(id);

      expect(
        documents.documents[filed.id]!.folderId,
        const FolderId('new-receipts'),
      );
    });

    test('keeps the assignment when the folder is unchanged', () async {
      await folders.save(
        Folder(
          id: const FolderId('receipts'),
          name: 'Receipts',
          relativePath: 'Receipts',
          createdAt: DateTime.utc(2026),
        ),
      );
      final moved = await MoveDocumentToTrash(
        documents,
        trash,
        store,
        clock,
        ids,
      )(filed.id);

      await RestoreTrashEntry(trash, documents, folders, store)(
        moved.valueOrNull!.id,
      );

      expect(
        documents.documents[filed.id]!.folderId,
        const FolderId('receipts'),
      );
    });
  });

  test('deleting a trashed document for good leaves a newer file of the same '
      'name alone', () async {
    final moved = await MoveDocumentToTrash(
      documents,
      trash,
      store,
      clock,
      ids,
    )(sampleDocument.id);
    // The name is free once the first document is in Trash, so another
    // document can take it.
    final replacement = sampleDocument.copyWith(
      id: const DocumentId('replacement'),
    );
    documents.documents[replacement.id] = replacement;
    store.files[replacement.relativePath] = 'replacement';
    final purge = PurgeTrashEntry(
      trash,
      folders,
      store,
      PurgeDocument(
        documents,
        FakePageRepository(),
        store,
        FakeDocumentFileStore(),
        InMemorySecureStore(),
      ),
      documents,
    );

    final result = await purge(moved.valueOrNull!.id);

    expect(result.isSuccess, isTrue);
    expect(store.files[replacement.relativePath], 'replacement');
    expect(documents.documents.keys, [replacement.id]);
    expect(trash.entries, isEmpty);
  });

  test('expiry includes the exact thirty-day boundary', () async {
    final moved = await MoveDocumentToTrash(
      documents,
      trash,
      store,
      clock,
      ids,
    )(sampleDocument.id);
    final expired = await trash.expiredAt(moved.valueOrNull!.expiresAt);
    expect(expired.valueOrNull, [moved.valueOrNull]);
  });

  test(
    'document move refuses read, inventory and storage failures safely',
    () async {
      final move = MoveDocumentToTrash(documents, trash, store, clock, ids);

      documents.failure = const Failure.storage();
      expect(
        (await move(sampleDocument.id)).failureOrNull,
        const Failure.storage(),
      );
      documents.failure = null;

      store.failures['inventory'] = const Failure.storage();
      expect(
        (await move(sampleDocument.id)).failureOrNull,
        const Failure.storage(),
      );
      store.failures.remove('inventory');

      store.failures['moveFileToTrash'] = const Failure.storage();
      expect(
        (await move(sampleDocument.id)).failureOrNull,
        const Failure.storage(),
      );
      expect(documents.documents[sampleDocument.id]!.trashId, isNull);
    },
  );

  test(
    'moving an already trashed document returns its existing entry',
    () async {
      final move = MoveDocumentToTrash(documents, trash, store, clock, ids);
      final first = await move(sampleDocument.id);

      final second = await move(sampleDocument.id);

      expect(second.valueOrNull, first.valueOrNull);
      expect(trash.entries, hasLength(1));
    },
  );

  test('empty Trash permanently removes every payload and record', () async {
    final secondDocument = sampleDocument.copyWith(
      id: const DocumentId('second'),
      libraryPath: LibraryPath.parse('Second.pdf'),
    );
    documents.documents[secondDocument.id] = secondDocument;
    store.files[secondDocument.relativePath] = 'second-pdf';
    final move = MoveDocumentToTrash(documents, trash, store, clock, ids);
    await move(sampleDocument.id);
    await move(secondDocument.id);
    final purge = PurgeTrashEntry(
      trash,
      folders,
      store,
      PurgeDocument(
        documents,
        FakePageRepository(),
        store,
        FakeDocumentFileStore(),
        InMemorySecureStore(),
      ),
      documents,
    );

    final result = await EmptyTrash(trash, purge)();

    expect(result.isSuccess, isTrue);
    expect(trash.entries, isEmpty);
    expect(documents.documents, isEmpty);
    expect((await store.totalBytes()).valueOrNull, 0);
  });

  test('expiry purges an entry at the boundary and is idempotent', () async {
    final moved = await MoveDocumentToTrash(
      documents,
      trash,
      store,
      clock,
      ids,
    )(sampleDocument.id);
    final purge = PurgeTrashEntry(
      trash,
      folders,
      store,
      PurgeDocument(
        documents,
        FakePageRepository(),
        store,
        FakeDocumentFileStore(),
        InMemorySecureStore(),
      ),
      documents,
    );
    final expire = ExpireTrash(
      trash,
      purge,
      FixedClock(moved.valueOrNull!.expiresAt),
    );

    expect((await expire()).isSuccess, isTrue);
    expect((await expire()).isSuccess, isTrue);
    expect(trash.entries, isEmpty);
  });

  test('bulk cleanup propagates a Trash repository read failure', () async {
    final purge = PurgeTrashEntry(
      trash,
      folders,
      store,
      PurgeDocument(
        documents,
        FakePageRepository(),
        store,
        FakeDocumentFileStore(),
        InMemorySecureStore(),
      ),
      documents,
    );
    expect((await purge(const TrashId('already-removed'))).isSuccess, isTrue);
    trash.failure = const Failure.storage();

    expect(
      (await EmptyTrash(trash, purge)()).failureOrNull,
      const Failure.storage(),
    );
    expect(
      (await ExpireTrash(trash, purge, clock)()).failureOrNull,
      const Failure.storage(),
    );
  });
}
