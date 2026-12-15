/// Folder operations against the user-visible library folder.
///
/// The point of every test here is the pairing: a folder is a real directory
/// *and* an index record, and an operation that updates one without the other
/// leaves the user looking at a folder that does not open, or a directory the
/// application cannot see.
library;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_library/application/usecases/library_folder_usecases.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// Refuses the first save and accepts every later one.
class _FailsFirstSave extends FakeDocumentRepository {
  bool _failed = false;

  @override
  Future<Result<Document>> save(Document document) async {
    if (_failed) return super.save(document);
    _failed = true;
    return const Result<Document>.failure(Failure.storage());
  }
}

void main() {
  late InMemoryPublicFileStore store;
  late FakeFolderRepository folders;
  late FakeDocumentRepository documents;

  final clock = FixedClock(DateTime.utc(2026, 3, 14, 9, 30));
  final contentRevision = DateTime.utc(2026, 3, 2);

  setUp(() {
    store = InMemoryPublicFileStore();
    folders = FakeFolderRepository();
    documents = FakeDocumentRepository();
  });

  CreateLibraryFolder create() =>
      CreateLibraryFolder(store, folders, clock, SequentialIdGenerator());

  RenameLibraryFolder rename() =>
      RenameLibraryFolder(store, folders, documents);

  DeleteLibraryFolder remove() =>
      DeleteLibraryFolder(store, folders, documents);

  /// Puts a document at [path] in both the folder and the index.
  Document given(String path) {
    final libraryPath = LibraryPath.parse(path);
    final document = Document(
      id: DocumentId('doc-$path'),
      title: libraryPath.fileName.replaceAll('.pdf', ''),
      createdAt: DateTime.utc(2026, 3),
      updatedAt: DateTime.utc(2026, 3),
      pageCount: 1,
      sizeInBytes: 1024,
      libraryPath: libraryPath,
      contentModifiedAt: contentRevision,
    );

    store.files[libraryPath.relative] = 'x';
    for (var depth = 1; depth <= libraryPath.folders.length; depth++) {
      store.folderPaths.add(libraryPath.folders.take(depth).join('/'));
    }
    documents.documents[document.id] = document;

    return document;
  }

  group('creating a folder', () {
    test('makes the directory and records it', () async {
      final result = await create()('Invoices');

      expect(result, isA<Success<Folder>>());
      expect(store.folderPaths, contains('Invoices'));
      expect(folders.folders.values.single.name, 'Invoices');
      expect(folders.folders.values.single.relativePath, 'Invoices');
    });

    test('creates inside the folder currently open', () async {
      await create()('Invoices');

      await create()('2026', parent: const ['Invoices']);

      expect(store.folderPaths, contains('Invoices/2026'));
      expect(folders.folders.values.last.relativePath, 'Invoices/2026');
    });

    test('trims the name the user typed', () async {
      await create()('  Invoices  ');

      expect(folders.folders.values.single.name, 'Invoices');
    });

    test('refuses an empty name', () async {
      final result = await create()('   ');

      expect(
        result,
        const Result<Folder>.failure(
          Failure.validation(issue: ValidationIssue.emptyName),
        ),
      );
      expect(store.folderPaths, isNot(contains('Invoices')));
    });

    test('refuses a name the filesystem would not accept', () async {
      // A separator would silently create a *nested* folder rather than the
      // one the user asked for, which is why it is refused rather than
      // sanitised.
      final result = await create()('Invoices/2026');

      expect(
        result,
        const Result<Folder>.failure(
          Failure.validation(issue: ValidationIssue.illegalName),
        ),
      );
    });

    test('refuses a name already taken, whatever its case', () async {
      await create()('Invoices');

      final result = await create()('invoices');

      expect(
        result,
        const Result<Folder>.failure(
          Failure.validation(issue: ValidationIssue.duplicateFolderName),
        ),
      );
      expect(folders.folders, hasLength(1));
    });

    test('a file of the same name does not block a folder', () async {
      given('Invoices.pdf');

      final result = await create()('Invoices.pdf');

      expect(result, isA<Success<Folder>>());
    });

    test('an unreadable parent is reported rather than overwritten', () async {
      // Without the listing there is no way to know whether the name is free,
      // and creating anyway could collide with a folder that is already there.
      store.failures['list'] = const Failure.storage();

      final result = await create()('Invoices');

      expect(result, isA<Failed<Folder>>());
      expect(folders.folders, isEmpty);
    });

    test('a directory that could not be made records nothing', () async {
      store.failures['createFolder'] = const Failure.storage();

      final result = await create()('Invoices');

      expect(result, isA<Failed<Folder>>());
      expect(folders.folders, isEmpty);
    });
  });

  group('renaming a folder', () {
    test('renames the directory and its record', () async {
      await create()('Invoices');

      final result = await rename()(const ['Invoices'], 'Bills');

      expect(result, isA<Success<void>>());
      expect(store.folderPaths, contains('Bills'));
      expect(folders.folders.values.single.name, 'Bills');
      expect(folders.folders.values.single.relativePath, 'Bills');
    });

    test('re-paths the documents inside it', () async {
      final document = given('Invoices/March.pdf');

      await rename()(const ['Invoices'], 'Bills');

      expect(documents.documents[document.id]!.relativePath, 'Bills/March.pdf');
    });

    test('leaves documents outside it alone', () async {
      final other = given('Receipts/March.pdf');

      await rename()(const ['Invoices'], 'Bills');

      expect(documents.documents[other.id]!.relativePath, 'Receipts/March.pdf');
    });

    test('renames a nested folder without disturbing its parent', () async {
      final document = given('Invoices/2026/March.pdf');

      await rename()(const ['Invoices', '2026'], '2027');

      expect(
        documents.documents[document.id]!.relativePath,
        'Invoices/2027/March.pdf',
      );
    });

    test('refuses an empty name', () async {
      final result = await rename()(const ['Invoices'], '  ');

      expect(
        result,
        const Result<void>.failure(
          Failure.validation(issue: ValidationIssue.emptyName),
        ),
      );
    });

    test('refuses a name the filesystem would not accept', () async {
      final result = await rename()(const ['Invoices'], 'a/b');

      expect(
        result,
        const Result<void>.failure(
          Failure.validation(issue: ValidationIssue.illegalName),
        ),
      );
    });

    test('a directory that could not be renamed re-paths nothing', () async {
      final document = given('Invoices/March.pdf');
      store.failures['renameFolder'] = const Failure.storage();

      final result = await rename()(const ['Invoices'], 'Bills');

      expect(result, isA<Failed<void>>());
      expect(
        documents.documents[document.id]!.relativePath,
        'Invoices/March.pdf',
      );
    });
  });

  group('deleting a folder', () {
    test('removes the directory and its record', () async {
      await create()('Invoices');

      final result = await remove()(const ['Invoices']);

      expect(result, isA<Success<void>>());
      expect(store.folderPaths, isNot(contains('Invoices')));
      expect(folders.folders, isEmpty);
    });

    test('deletes the documents inside it by default', () async {
      final document = given('Invoices/March.pdf');

      await remove()(const ['Invoices']);

      expect(documents.documents, isNot(contains(document.id)));
    });

    test('keeps documents by moving them to the root when asked', () async {
      final document = given('Invoices/March.pdf');

      await remove()(const ['Invoices'], keepDocuments: true);

      expect(documents.documents[document.id]!.relativePath, 'March.pdf');
      expect(store.files, contains('March.pdf'));
    });

    test('leaves documents outside it alone', () async {
      final other = given('Receipts/March.pdf');

      await remove()(const ['Invoices']);

      expect(documents.documents, contains(other.id));
    });

    test('a file that could not be moved stops the deletion', () async {
      // Half-moved is the worst outcome: documents in two places, and the
      // folder gone so the user cannot see what was left behind.
      final document = given('Invoices/March.pdf');
      store.failures['rename'] = const Failure.storage();

      final result = await remove()(const ['Invoices'], keepDocuments: true);

      expect(result, isA<Failed<void>>());
      expect(store.folderPaths, contains('Invoices'));
      expect(
        documents.documents[document.id]!.relativePath,
        'Invoices/March.pdf',
      );
    });

    test('a directory that could not be removed is reported', () async {
      await create()('Invoices');
      store.failures['deleteFolder'] = const Failure.storage();

      final result = await remove()(const ['Invoices']);

      expect(result, isA<Failed<void>>());
      expect(folders.folders, hasLength(1));
    });
  });

  test('renaming a folder keeps each document content revision', () async {
    final document = given('Tax/2026/Receipt.pdf');

    await rename()(const ['Tax'], 'Taxes');

    final stored = documents.documents[document.id]!;
    expect(stored.relativePath, 'Taxes/2026/Receipt.pdf');
    expect(stored.contentModifiedAt, contentRevision);
  });

  test('a failed platform rename repairs the index', () async {
    var repairs = 0;
    store.folderPaths.add('Tax');
    store.failures['renameFolder'] = const Failure.storage();

    final result = await RenameLibraryFolder(
      store,
      folders,
      documents,
      repairIndex: () async => repairs++,
    )(const ['Tax'], 'Taxes');

    expect(result.failureOrNull, isA<StorageFailure>());
    expect(repairs, 1);
  });

  test('a rename the index cannot follow fails and repairs', () async {
    given('Tax/Receipt.pdf');
    documents.failure = const Failure.storage();
    var repairs = 0;

    final result = await RenameLibraryFolder(
      store,
      folders,
      documents,
      repairIndex: () async => repairs++,
    )(const ['Tax'], 'Taxes');

    expect(result.failureOrNull, isA<StorageFailure>());
    expect(repairs, 1);
    expect(store.files.keys, contains('Taxes/Receipt.pdf'));
  });

  test('a document failure still moves the folder record', () async {
    await create()('Tax');
    given('Tax/Receipt.pdf');
    documents.failure = const Failure.storage();

    final result = await rename()(const ['Tax'], 'Taxes');

    expect(result.failureOrNull, isA<StorageFailure>());
    expect(folders.folders.values.single.relativePath, 'Taxes');
  });

  test('a save that fails once is retried rather than repaired', () async {
    final flaky = _FailsFirstSave();
    final first = given('Tax/Jan/Scan.pdf');
    final second = given('Tax/Feb/Scan.pdf');
    flaky.documents.addAll(documents.documents);
    var repairs = 0;

    final result = await RenameLibraryFolder(
      store,
      folders,
      flaky,
      repairIndex: () async => repairs++,
    )(const ['Tax'], 'Taxes');

    expect(result.isSuccess, isTrue);
    expect(repairs, 0);
    expect(flaky.documents[first.id]!.relativePath, 'Taxes/Jan/Scan.pdf');
    expect(flaky.documents[second.id]!.relativePath, 'Taxes/Feb/Scan.pdf');
  });

  test('a rename carries archived documents and nested folders', () async {
    final createFolder = create();
    await createFolder('Tax');
    await createFolder('2026', parent: const ['Tax']);
    final archived = given('Tax/2026/Old.pdf');
    documents.documents[archived.id] = archived.copyWith(
      isArchived: true,
      cloudRelativePath: 'Tax/2026/Old.pdf',
    );
    final result = await rename()(const ['Tax'], 'Taxes');

    expect(result.isSuccess, isTrue);
    final moved = documents.documents[archived.id]!;
    expect(moved.relativePath, 'Taxes/2026/Old.pdf');
    expect(moved.cloudRelativePath, 'Taxes/2026/Old.pdf');
    expect(
      folders.folders.values.map(
        (folder) => (folder.name, folder.relativePath),
      ),
      unorderedEquals([('Taxes', 'Taxes'), ('2026', 'Taxes/2026')]),
    );
  });

  test('a rename preserves an independent iCloud byte path', () async {
    final document = given('Tax/Receipt.pdf');
    const cloudPath = 'Cloud archive/Original.pdf';
    documents.documents[document.id] = document.copyWith(
      cloudRelativePath: cloudPath,
    );

    final result = await rename()(const ['Tax'], 'Taxes');

    expect(result.isSuccess, isTrue);
    final moved = documents.documents[document.id]!;
    expect(moved.relativePath, 'Taxes/Receipt.pdf');
    expect(moved.cloudRelativePath, cloudPath);
  });

  test('a refused rename does not repair anything', () async {
    var repairs = 0;

    final result = await RenameLibraryFolder(
      store,
      folders,
      documents,
      repairIndex: () async => repairs++,
    )(const ['Tax'], '  ');

    expect(result.failureOrNull, isA<ValidationFailure>());
    expect(repairs, 0);
  });

  group('MoveLibraryFolder', () {
    late int repairs;

    MoveLibraryFolder move() => MoveLibraryFolder(
      store,
      folders,
      documents,
      repairIndex: () async => repairs++,
    );

    Folder record(String id, String relativePath) {
      final folder = Folder(
        id: FolderId(id),
        name: relativePath.split('/').last,
        relativePath: relativePath,
        createdAt: DateTime.utc(2026),
      );
      folders.folders[folder.id] = folder;
      return folder;
    }

    setUp(() => repairs = 0);

    test('moves the tree and re-paths documents and folder records', () async {
      final receipt = given('Tax/2026/Receipt.pdf');
      final archived = given('Tax/Old.pdf');
      documents.documents[archived.id] = archived.copyWith(isArchived: true);
      final unrelated = given('Taxes/Other.pdf');
      store.folderPaths.add('Archive');
      record('f-tax', 'Tax');
      record('f-2026', 'Tax/2026');
      record('f-taxes', 'Taxes');

      final result = await move()(const ['Tax'], const ['Archive']);

      expect(result.valueOrNull, ['Archive', 'Tax']);
      final moved = documents.documents[receipt.id]!;
      expect(moved.relativePath, 'Archive/Tax/2026/Receipt.pdf');
      expect(moved.contentModifiedAt, contentRevision);
      expect(moved.id, receipt.id);
      expect(
        documents.documents[archived.id]!.relativePath,
        'Archive/Tax/Old.pdf',
      );
      expect(
        documents.documents[unrelated.id]!.relativePath,
        'Taxes/Other.pdf',
      );
      expect(
        folders.folders[const FolderId('f-tax')]!.relativePath,
        'Archive/Tax',
      );
      expect(
        folders.folders[const FolderId('f-2026')]!.relativePath,
        'Archive/Tax/2026',
      );
      expect(folders.folders[const FolderId('f-taxes')]!.relativePath, 'Taxes');
      expect(store.files.keys, contains('Archive/Tax/2026/Receipt.pdf'));
    });

    test(
      'a folder record that cannot be re-pointed fails the move and repairs',
      () async {
        final receipt = given('Tax/Receipt.pdf');
        store.folderPaths.add('Archive');
        record('f-tax', 'Tax');
        folders.failure = const Failure.storage();

        final result = await move()(const ['Tax'], const ['Archive']);

        expect(result.failureOrNull, isA<StorageFailure>());
        expect(repairs, 1);
        // The files moved, and the documents followed them.
        expect(store.files.keys, contains('Archive/Tax/Receipt.pdf'));
        expect(
          documents.documents[receipt.id]!.relativePath,
          'Archive/Tax/Receipt.pdf',
        );
      },
    );

    test('an unreadable index after the move fails it and repairs', () async {
      given('Tax/Receipt.pdf');
      store.folderPaths.add('Archive');
      record('f-tax', 'Tax');
      documents.failure = const Failure.storage();

      final result = await move()(const ['Tax'], const ['Archive']);

      expect(result.failureOrNull, isA<StorageFailure>());
      expect(repairs, 1);
      expect(store.files.keys, contains('Archive/Tax/Receipt.pdf'));
    });

    test('moves a nested folder to the library root', () async {
      final document = given('Archive/Tax/Receipt.pdf');

      final result = await move()(const ['Archive', 'Tax'], const []);

      expect(result.valueOrNull, ['Tax']);
      expect(documents.documents[document.id]!.relativePath, 'Tax/Receipt.pdf');
    });

    test('keeps a mirrored iCloud byte path in step', () async {
      final document = given('Tax/Receipt.pdf');
      documents.documents[document.id] = document.copyWith(
        cloudRelativePath: 'Tax/Receipt.pdf',
      );
      store.folderPaths.add('Archive');

      await move()(const ['Tax'], const ['Archive']);

      expect(
        documents.documents[document.id]!.cloudRelativePath,
        'Archive/Tax/Receipt.pdf',
      );
    });

    test('refuses a cycle, a no-op and a collision before any I/O', () async {
      final document = given('Tax/2026/Receipt.pdf');
      given('Archive/Tax/Existing.pdf');

      final cycle = await move()(const ['Tax'], const ['Tax', '2026']);
      final noop = await move()(const ['Tax', '2026'], const ['Tax']);
      final taken = await move()(const ['Tax'], const ['Archive']);

      expect(
        (cycle.failureOrNull! as ValidationFailure).issue,
        ValidationIssue.folderMoveIntoItself,
      );
      expect(
        (noop.failureOrNull! as ValidationFailure).issue,
        ValidationIssue.alreadyAtDestination,
      );
      expect(
        (taken.failureOrNull! as ValidationFailure).issue,
        ValidationIssue.duplicateFolderName,
      );
      expect(
        documents.documents[document.id]!.relativePath,
        'Tax/2026/Receipt.pdf',
      );
      expect(store.files.keys, contains('Tax/2026/Receipt.pdf'));
    });

    test('refuses the library root', () async {
      final result = await move()(const [], const ['Archive']);

      expect(result.failureOrNull, isA<ValidationFailure>());
    });

    test('a store failure repairs the index and changes no record', () async {
      final document = given('Tax/Receipt.pdf');
      store.folderPaths.add('Archive');
      store.failures['moveFolder'] = const Failure.storage();

      final result = await move()(const ['Tax'], const ['Archive']);

      expect(result.failureOrNull, isA<StorageFailure>());
      expect(repairs, 1);
      expect(documents.documents[document.id]!.relativePath, 'Tax/Receipt.pdf');
      expect(store.files.keys, contains('Tax/Receipt.pdf'));
    });
  });
}
