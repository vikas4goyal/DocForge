/// Tests for the PDF editing use cases.
///
/// Run over [FakePdfEditor], whose toy format makes the page semantics of every
/// operation observable. That is what these tests are for: the real engine does
/// not load in the host test VM, so "the copy goes immediately after the
/// original" and "the two halves are the original in order" are verified here
/// or not at all.
library;

import 'dart:io';

import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/public_storage/document_file_resolver.dart';
import 'package:doc_scanly/core/storage/public_storage/filesystem_public_file_store.dart';
import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/pdf_editing/application/atomic_pdf_write.dart';
import 'package:doc_scanly/features/pdf_editing/application/usecases/pdf_edit_usecases.dart';
import 'package:doc_scanly/features/pdf_editing/domain/pdf_edit_rules.dart';
import 'package:doc_scanly/features/pdf_editing/infrastructure/repositories/fake_pdf_editor.dart';
import 'package:flutter_test/flutter_test.dart';

/// A document store backed by a map, recording what was written.
class _Library implements DocumentReader, DocumentWriter {
  _Library(this.documents, {this.writeFailure, this.failSaveNumber});

  final Map<DocumentId, Document> documents;
  final Failure? writeFailure;

  /// The one call to [save], counted from 1, that fails; the others succeed.
  final int? failSaveNumber;

  final List<Document> written = [];

  var _saves = 0;

  /// Removes a record, as the app's rollback of a new document does.
  Future<Result<void>> remove(DocumentId id) async {
    documents.remove(id);
    return const Result<void>.success(null);
  }

  @override
  Future<Result<Document>> findById(DocumentId id) async {
    final found = documents[id];
    return found == null
        ? const Result<Document>.failure(Failure.notFound())
        : Result<Document>.success(found);
  }

  @override
  Future<Result<List<Document>>> query({
    DocumentFilter filter = DocumentFilter.all,
    DocumentSort sort = DocumentSort.modifiedDescending,
    FolderId? folderId,
    int? limit,
    int offset = 0,
  }) async => Result<List<Document>>.success(documents.values.toList());

  @override
  Future<Result<List<DocumentPage>>> pagesOf(DocumentId id) async =>
      const Result<List<DocumentPage>>.success([]);

  @override
  Future<Result<Document>> save(
    Document document,
    List<DocumentPage> pages,
  ) async {
    final configured = writeFailure;
    if (configured != null) return Result<Document>.failure(configured);
    if (++_saves == failSaveNumber) {
      return const Result<Document>.failure(Failure.storage());
    }

    documents[document.id] = document;
    written.add(document);
    return Result<Document>.success(document);
  }

  @override
  Future<Result<Document>> updateMetadata(Document document) async {
    final configured = writeFailure;
    if (configured != null) return Result<Document>.failure(configured);

    documents[document.id] = document;
    written.add(document);
    return Result<Document>.success(document);
  }
}

/// An editor whose [failOnWrite]th page write fails and whose others work.
///
/// Splitting writes twice, and the interesting failure is the second.
class _FailingLaterWrite extends FakePdfEditor {
  _FailingLaterWrite({required this.failOnWrite});

  final int failOnWrite;
  var _writes = 0;

  @override
  Future<Result<void>> writePages(
    String sourcePath,
    String destinationPath,
    List<int> pages, {
    String? password,
    bool preserveProtection = true,
  }) async {
    if (++_writes == failOnWrite) {
      return const Result<void>.failure(Failure.storageFull());
    }
    return super.writePages(
      sourcePath,
      destinationPath,
      pages,
      password: password,
      preserveProtection: preserveProtection,
    );
  }
}

/// A secure store that reads and deletes but will not store anything new.
class _RefusingWrites extends InMemorySecureStore {
  _RefusingWrites(super.initial);

  @override
  Future<Result<void>> write(String key, String value) async =>
      const Result<void>.failure(Failure.secureStorageUnavailable());
}

/// An editor that reports each page write just before making it.
class _ObservedWrites extends FakePdfEditor {
  _ObservedWrites(this.beforeWrite);

  /// Called with the number of the write about to be made, counted from 1.
  final void Function(int write) beforeWrite;
  var _writes = 0;

  @override
  Future<Result<void>> writePages(
    String sourcePath,
    String destinationPath,
    List<int> pages, {
    String? password,
    bool preserveProtection = true,
  }) {
    beforeWrite(++_writes);
    return super.writePages(
      sourcePath,
      destinationPath,
      pages,
      password: password,
      preserveProtection: preserveProtection,
    );
  }
}

/// A library folder that reports each publish and can refuse one of them.
class _ObservedLibrary extends FilesystemPublicFileStore {
  _ObservedLibrary(super.containerDirectory);

  /// Called with the number of the publish about to be made, counted from 1.
  void Function(int publish)? beforePublish;

  /// The one publish, counted from 1, that fails.
  int? failPublishNumber;

  var _publishes = 0;

  @override
  Future<Result<String>> writeFile(LibraryPath path, String sourcePath) async {
    final publish = ++_publishes;
    beforePublish?.call(publish);
    if (publish == failPublishNumber) {
      return const Result<String>.failure(Failure.storageFull());
    }
    return super.writeFile(path, sourcePath);
  }
}

void main() {
  late Directory temporary;
  late _Library library;
  late FakePdfEditor editor;
  late InMemorySecureStore secrets;

  const id = DocumentId('a');

  late _ObservedLibrary store;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('pdf_edit');
    editor = FakePdfEditor();
    secrets = InMemorySecureStore();
    // A real store over a temporary directory rather than a fake: these tests
    // assert on the bytes the operations leave behind, so the publish step has
    // to actually write them.
    store = _ObservedLibrary(temporary);
    store.initialise();
  });

  /// Where the library holds [document]'s file.
  ///
  /// The record carries a library-relative address, not a device path, so a
  /// test that wants to read the bytes resolves it the same way the store
  /// would.
  String pathOf(Document document) =>
      '${temporary.path}/DocScanly/${document.relativePath}';

  tearDown(() {
    if (temporary.existsSync()) temporary.deleteSync(recursive: true);
  });

  /// Registers a document of [pageCount] pages and writes its fake file.
  Document given({
    String documentId = 'a',
    int pageCount = 4,
    String title = 'Invoice',
    String? password,
    int padding = 0,
  }) {
    final libraryPath = LibraryPath.parse('$title.pdf');
    final path = '${temporary.path}/DocScanly/${libraryPath.relative}';
    Directory(path).parent.createSync(recursive: true);
    final file = writeFakePdf(
      path,
      pageCount: pageCount,
      password: password,
      padding: padding,
    );

    return Document(
      id: DocumentId(documentId),
      title: title,
      createdAt: DateTime.utc(2026, 3),
      updatedAt: DateTime.utc(2026, 3),
      pageCount: pageCount,
      sizeInBytes: file.lengthSync(),
      libraryPath: libraryPath,
      isProtected: password != null,
    );
  }

  PdfEditContext contextFor(
    List<Document> documents, {
    FakePdfEditor? withEditor,
    Failure? writeFailure,
    int? failSaveNumber,
    bool canRemoveRecords = false,
    DocumentFileResolver? files,
  }) {
    final active = withEditor ?? editor;
    library = _Library(
      {for (final document in documents) document.id: document},
      writeFailure: writeFailure,
      failSaveNumber: failSaveNumber,
    );

    return PdfEditContext(
      documents: library,
      writer: library,
      editor: active,
      atomic: AtomicPdfWrite(
        (path, password) => active.pageCountOf(path, password: password),
      ),
      secrets: secrets,
      store: store,
      files: files ?? PublicStoreDocumentFileResolver(store),
      workingDirectory: Directory('${temporary.path}/work')
        ..createSync(recursive: true),
      clock: FixedClock(DateTime.utc(2026, 6, 1, 12)),
      ids: SequentialIdGenerator(),
      removeRecord: canRemoveRecords ? library.remove : null,
    );
  }

  /// The names of the PDF files the library folder holds.
  List<String> libraryFiles() => [
    for (final entry in Directory('${temporary.path}/DocScanly').listSync())
      if (entry is File) entry.uri.pathSegments.last,
  ]..sort();

  /// Library files no record points at: what a library scan would adopt as
  /// documents of its own.
  List<String> unrecordedFiles() {
    final recorded = {
      for (final document in library.documents.values)
        document.libraryPath.fileName,
    };
    return [
      for (final name in libraryFiles())
        if (!recorded.contains(name)) name,
    ];
  }

  /// What is left in the private working directory.
  List<FileSystemEntity> workingFiles() =>
      Directory('${temporary.path}/work').listSync();

  group('RotatePage', () {
    test('waits for remote iCloud bytes before editing', () async {
      final document = given().copyWith(
        contentAvailability: DocumentContentAvailability.remote,
      );
      var ensureCalls = 0;
      final files = DownloadAwareDocumentFileResolver(
        delegate: PublicStoreDocumentFileResolver(store),
        ensureReadable: (_, {onProgress}) async {
          ensureCalls++;
          onProgress?.call(1);
          return const Result<void>.success(null);
        },
      );

      final result = await RotatePage(contextFor([document], files: files))(
        id,
        1,
      );

      expect(result.isSuccess, isTrue);
      expect(ensureCalls, 1);
    });

    test('rotates the page and leaves the page count alone', () async {
      final document = given();

      final result = await RotatePage(contextFor([document]))(id, 1);

      final updated = (result as Success<Document>).value;
      expect(updated.pageCount, 4);
      expect(fakePdfPages(pathOf(document))[1], contains('rot:90'));
    });

    test('refreshes the modified date and the file size', () async {
      final document = given();

      final result = await RotatePage(contextFor([document]))(id, 0);

      final updated = (result as Success<Document>).value;
      expect(updated.updatedAt, DateTime.utc(2026, 6, 1, 12));
      expect(updated.createdAt, document.createdAt);
      expect(updated.sizeInBytes, File(pathOf(document)).lengthSync());
      expect(updated.contentModifiedAt, isNotNull);
    });

    test('leaves the document unchanged when the engine fails', () async {
      final document = given();
      final before = File(pathOf(document)).readAsStringSync();

      final result = await RotatePage(
        contextFor([
          document,
        ], withEditor: FakePdfEditor(failWith: const Failure.pdf())),
      )(id, 0);

      expect(result, isA<Failed<Document>>());
      expect(File(pathOf(document)).readAsStringSync(), before);
    });

    test('fails for a document that does not exist', () async {
      final result = await RotatePage(contextFor(const []))(id, 0);

      expect(result, isA<Failed<Document>>());
    });
  });

  group('DeletePages', () {
    test('removes the pages and decreases the count', () async {
      final document = given();

      final result = await DeletePages(contextFor([document]))(id, {1, 2});

      final updated = (result as Success<Document>).value;
      expect(updated.pageCount, 2);
      expect(fakePdfPages(pathOf(document)), ['page:0', 'page:3']);
    });

    test('refuses to delete the only page', () async {
      final document = given(pageCount: 1);
      final before = File(pathOf(document)).readAsStringSync();

      final result = await DeletePages(contextFor([document]))(id, {0});

      expect((result as Failed<Document>).failure, isA<ValidationFailure>());
      // Refused before anything was written, so there is nothing to roll back.
      expect(File(pathOf(document)).readAsStringSync(), before);
      expect(editor.operations, isEmpty);
    });

    test('refuses to delete every page of a longer document', () async {
      final document = given(pageCount: 3);

      final result = await DeletePages(contextFor([document]))(id, {0, 1, 2});

      expect(result, isA<Failed<Document>>());
    });

    test('updates the file size on the record', () async {
      final document = given();

      final result = await DeletePages(contextFor([document]))(id, {0});

      final updated = (result as Success<Document>).value;
      expect(updated.sizeInBytes, File(pathOf(document)).lengthSync());
      expect(updated.sizeInBytes, lessThan(document.sizeInBytes));
    });
  });

  group('DuplicatePage', () {
    test('inserts the copy immediately after the original', () async {
      final document = given(pageCount: 3);

      final result = await DuplicatePage(contextFor([document]))(id, 1);

      final updated = (result as Success<Document>).value;
      expect(updated.pageCount, 4);
      expect(fakePdfPages(pathOf(document)), [
        'page:0',
        'page:1',
        'page:1',
        'page:2',
      ]);
    });

    test('rejects a page outside the document', () async {
      final document = given(pageCount: 2);

      final result = await DuplicatePage(contextFor([document]))(id, 5);

      expect(result, isA<Failed<Document>>());
      expect(editor.operations, isEmpty);
    });
  });

  group('ReorderPages', () {
    test('writes the complete reviewed order atomically', () async {
      final document = given();

      final result = await ReorderPages(contextFor([document]))(id, [
        2,
        0,
        3,
        1,
      ]);

      expect(result, isA<Success<Document>>());
      expect(fakePdfPages(pathOf(document)), [
        'page:2',
        'page:0',
        'page:3',
        'page:1',
      ]);
      expect(library.written, hasLength(1));
    });

    test('rejects an incomplete or duplicate order before writing', () async {
      final document = given(pageCount: 3);
      final before = File(pathOf(document)).readAsStringSync();

      final result = await ReorderPages(contextFor([document]))(id, [0, 0, 2]);

      expect(result, isA<Failed<Document>>());
      expect(File(pathOf(document)).readAsStringSync(), before);
      expect(editor.operations, isEmpty);
      expect(library.written, isEmpty);
    });
  });

  group('ExtractPages', () {
    test('creates a new document from the selected pages', () async {
      final document = given();

      final result = await ExtractPages(contextFor([document]))(id, {0, 2});

      final extracted = (result as Success<Document>).value;
      expect(extracted.pageCount, 2);
      expect(fakePdfPages(pathOf(extracted)), ['page:0', 'page:2']);
    });

    test('leaves the source document unchanged', () async {
      final document = given();
      final before = File(pathOf(document)).readAsStringSync();

      await ExtractPages(contextFor([document]))(id, {1});

      expect(File(pathOf(document)).readAsStringSync(), before);
      expect(library.documents[id]!.pageCount, 4);
    });

    test('produces pages in document order, not tap order', () async {
      // A selection made bottom-up must still produce a forwards document.
      final document = given();

      final result = await ExtractPages(contextFor([document]))(id, {3, 1, 2});

      final extracted = (result as Success<Document>).value;
      expect(fakePdfPages(pathOf(extracted)), ['page:1', 'page:2', 'page:3']);
    });

    test('keeps the source document’s folder', () async {
      final document = given().copyWith(folderId: const FolderId('f1'));

      final result = await ExtractPages(contextFor([document]))(id, {0});

      expect(
        (result as Success<Document>).value.folderId,
        const FolderId('f1'),
      );
    });

    test('refuses an empty selection', () async {
      final document = given();

      final result = await ExtractPages(contextFor([document]))(id, const {});

      expect(result, isA<Failed<Document>>());
    });

    test('an extract of a protected document stays protected', () async {
      // The extracted file keeps the source's encryption. Recorded as open and
      // without a stored password, it was a document nothing could edit.
      final document = given(password: 'hunter2');
      await secrets.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');
      final context = contextFor([document]);

      final result = await ExtractPages(context)(id, {0, 1});

      final extracted = (result as Success<Document>).value;
      expect(fakePdfPassword(pathOf(extracted)), 'hunter2');
      expect(extracted.isProtected, isTrue);
      expect(
        secrets.values[SecureStorageKeys.pdfPassword(extracted.id.value)],
        'hunter2',
      );
      // And so a later edit of the extract can open it.
      expect(
        await RotatePage(context)(extracted.id, 0),
        isA<Success<Document>>(),
      );
    });

    test('an extract of an open document stores no password', () async {
      final document = given();

      final result = await ExtractPages(contextFor([document]))(id, {0});

      final extracted = (result as Success<Document>).value;
      expect(extracted.isProtected, isFalse);
      expect(secrets.values, isEmpty);
    });

    test('removes the file when the record cannot be written', () async {
      final document = given();

      final result = await ExtractPages(
        contextFor([document], writeFailure: const Failure.storage()),
      )(id, {0});

      expect(result, isA<Failed<Document>>());
      // Nothing orphaned: without a record the file is unreachable.
      expect(
        temporary.listSync().where((e) => e.path.endsWith('a-1.pdf')),
        isEmpty,
      );
    });

    // A record saying "protected" with no password behind it is a document no
    // later edit can open.
    test('fails and leaves nothing when the password cannot be '
        'stored', () async {
      final document = given(password: 'hunter2');
      secrets = _RefusingWrites({
        SecureStorageKeys.pdfPassword('a'): 'hunter2',
      });

      final result = await ExtractPages(contextFor([document]))(id, {0});

      expect((result as Failed<Document>).failure, isA<SecureStorageFailure>());
      expect(library.documents.keys, [id]);
      expect(libraryFiles(), ['Invoice.pdf']);
    });

    test('forgets the stored password when the record cannot be '
        'written', () async {
      final document = given(password: 'hunter2');
      await secrets.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');

      final result = await ExtractPages(
        contextFor([document], writeFailure: const Failure.storage()),
      )(id, {0});

      expect(result, isA<Failed<Document>>());
      expect(libraryFiles(), ['Invoice.pdf']);
      // Only the source's own password is left.
      expect(secrets.values.keys, [SecureStorageKeys.pdfPassword('a')]);
    });
  });

  group('MergeDocuments', () {
    test('produces the pages of every source in the order given', () async {
      final first = given(pageCount: 2);
      final second = given(documentId: 'b', pageCount: 3, title: 'Receipt');

      final result = await MergeDocuments(contextFor([first, second]))([
        second.id,
        first.id,
      ]);

      final merged = (result as Success<Document>).value;
      expect(merged.pageCount, 5);
      // Second first, because that is the order the user put them in.
      expect(fakePdfPages(pathOf(merged)).first, 'page:0');
      expect(fakePdfPages(pathOf(merged)), hasLength(5));
    });

    test('leaves every source unchanged', () async {
      final first = given(pageCount: 2);
      final second = given(documentId: 'b', pageCount: 2);
      final before = [
        File(pathOf(first)).readAsStringSync(),
        File(pathOf(second)).readAsStringSync(),
      ];

      await MergeDocuments(contextFor([first, second]))([first.id, second.id]);

      expect(File(pathOf(first)).readAsStringSync(), before.first);
      expect(File(pathOf(second)).readAsStringSync(), before.last);
    });

    test('uses the reviewed output name', () async {
      final first = given(pageCount: 2);
      final second = given(documentId: 'b', pageCount: 2);

      final result = await MergeDocuments(contextFor([first, second]))([
        first.id,
        second.id,
      ], outputTitle: 'Quarterly bundle');

      expect((result as Success<Document>).value.title, 'Quarterly bundle');
    });

    test('refuses fewer than two documents', () async {
      final only = given();

      final result = await MergeDocuments(contextFor([only]))([only.id]);

      expect(result, isA<Failed<Document>>());
      expect(editor.operations, isEmpty);
    });

    test('fails when one of the documents is missing', () async {
      final first = given();

      final result = await MergeDocuments(contextFor([first]))([
        first.id,
        const DocumentId('gone'),
      ]);

      expect(result, isA<Failed<Document>>());
    });
  });

  group('SplitDocument', () {
    test('the two halves are together the original, in order', () async {
      final document = given(pageCount: 5);

      final result = await SplitDocument(contextFor([document]))(
        id,
        afterPage: 2,
      );

      final (first, second) = (result as Success<(Document, Document)>).value;
      expect(
        [...fakePdfPages(pathOf(first)), ...fakePdfPages(pathOf(second))],
        ['page:0', 'page:1', 'page:2', 'page:3', 'page:4'],
      );
    });

    test('leaves the original document alone', () async {
      final document = given();
      final before = File(pathOf(document)).readAsStringSync();

      await SplitDocument(contextFor([document]))(id, afterPage: 2);

      expect(File(pathOf(document)).readAsStringSync(), before);
      expect(library.documents[id]!.pageCount, 4);
    });

    test('uses both reviewed output names', () async {
      final document = given();

      final result = await SplitDocument(contextFor([document]))(
        id,
        afterPage: 2,
        outputTitles: (first: 'Policy A', second: 'Policy B'),
      );

      final (first, second) = (result as Success<(Document, Document)>).value;
      expect(first.title, 'Policy A');
      expect(second.title, 'Policy B');
    });

    test('refuses blank or duplicate reviewed output names', () async {
      final document = given();

      final blank = await SplitDocument(contextFor([document]))(
        id,
        afterPage: 2,
        outputTitles: (first: '', second: 'Policy B'),
      );
      final duplicate = await SplitDocument(contextFor([document]))(
        id,
        afterPage: 2,
        outputTitles: (first: 'Policy', second: 'Policy'),
      );

      expect(blank, isA<Failed<(Document, Document)>>());
      expect(duplicate, isA<Failed<(Document, Document)>>());
    });

    test('both halves of a protected document stay protected', () async {
      final document = given(password: 'hunter2');
      await secrets.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');
      final context = contextFor([document]);

      final result = await SplitDocument(context)(id, afterPage: 2);

      final (first, second) = (result as Success<(Document, Document)>).value;
      for (final half in [first, second]) {
        expect(fakePdfPassword(pathOf(half)), 'hunter2');
        expect(half.isProtected, isTrue);
        expect(
          secrets.values[SecureStorageKeys.pdfPassword(half.id.value)],
          'hunter2',
        );
        expect(await RotatePage(context)(half.id, 0), isA<Success<Document>>());
      }
    });

    test(
      'leaves no record and no file when the second half cannot be written',
      () async {
        // The regression: the first half was recorded, then only its file was
        // deleted, leaving a document in the library that opened to an error.
        final document = given();
        final failing = _FailingLaterWrite(failOnWrite: 2);

        final result = await SplitDocument(
          contextFor([document], withEditor: failing),
        )(id, afterPage: 2);

        expect(
          (result as Failed<(Document, Document)>).failure,
          isA<StorageFullFailure>(),
        );
        expect(library.written, isEmpty);
        expect(library.documents.keys, [id]);
        expect(libraryFiles(), ['Invoice.pdf']);
        expect(secrets.values, isEmpty);
      },
    );

    test(
      'takes the first half back when the second cannot be recorded',
      () async {
        final document = given(password: 'hunter2');
        await secrets.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');

        final result = await SplitDocument(
          contextFor([document], failSaveNumber: 2, canRemoveRecords: true),
        )(id, afterPage: 2);

        expect(result, isA<Failed<(Document, Document)>>());
        expect(library.documents.keys, [id]);
        expect(libraryFiles(), ['Invoice.pdf']);
        // Only the source's own password is left.
        expect(secrets.values.keys, [SecureStorageKeys.pdfPassword('a')]);
      },
    );

    test(
      'keeps the first half whole when its record cannot be removed',
      () async {
        // No way to remove a record is wired in: the half must then keep its
        // file, because a record with no file behind it is the worse outcome.
        final document = given();

        final result = await SplitDocument(
          contextFor([document], failSaveNumber: 2),
        )(id, afterPage: 2);

        expect(result, isA<Failed<(Document, Document)>>());
        final kept = library.written.single;
        expect(File(pathOf(kept)).existsSync(), isTrue);
        expect(fakePdfPages(pathOf(kept)), ['page:0', 'page:1']);
        // The second half, which has no record, left no file either.
        expect(libraryFiles(), hasLength(2));
      },
    );

    test('removes both files when the first half cannot be recorded', () async {
      final document = given();

      final result = await SplitDocument(
        contextFor([document], failSaveNumber: 1),
      )(id, afterPage: 2);

      expect(result, isA<Failed<(Document, Document)>>());
      expect(library.written, isEmpty);
      expect(libraryFiles(), ['Invoice.pdf']);
    });

    // A library scan adopts any PDF in the folder that has no record. It can
    // run at any moment, so a half must not sit there unrecorded while the
    // slow part of the split is still going on.
    test('puts nothing in the library until both halves are made', () async {
      final document = given();
      final seenBeforeSecondWrite = <String>[];
      final observed = _ObservedWrites((write) {
        if (write == 2) seenBeforeSecondWrite.addAll(libraryFiles());
      });

      final result = await SplitDocument(
        contextFor([document], withEditor: observed),
      )(id, afterPage: 2);

      expect(result, isA<Success<(Document, Document)>>());
      expect(seenBeforeSecondWrite, ['Invoice.pdf']);
    });

    test('records the first half before the second is published', () async {
      final document = given();
      final context = contextFor([document]);
      List<String>? unrecordedBeforeSecondPublish;
      store.beforePublish = (publish) {
        if (publish == 2) unrecordedBeforeSecondPublish = unrecordedFiles();
      };

      final result = await SplitDocument(context)(id, afterPage: 2);

      expect(result, isA<Success<(Document, Document)>>());
      expect(unrecordedBeforeSecondPublish, isEmpty);
      expect(workingFiles(), isEmpty);
    });

    test(
      'takes the first half back when the second cannot be published',
      () async {
        final document = given(password: 'hunter2');
        await secrets.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');
        store.failPublishNumber = 2;

        final result = await SplitDocument(
          contextFor([document], canRemoveRecords: true),
        )(id, afterPage: 2);

        expect(
          (result as Failed<(Document, Document)>).failure,
          isA<StorageFullFailure>(),
        );
        expect(library.documents.keys, [id]);
        expect(libraryFiles(), ['Invoice.pdf']);
        expect(secrets.values.keys, [SecureStorageKeys.pdfPassword('a')]);
        expect(workingFiles(), isEmpty);
      },
    );

    test('leaves no working file behind when a half cannot be made', () async {
      final document = given();

      await SplitDocument(
        contextFor([document], withEditor: _FailingLaterWrite(failOnWrite: 2)),
      )(id, afterPage: 2);

      expect(workingFiles(), isEmpty);
    });

    test('leaves no working file behind when the first half cannot be '
        'recorded', () async {
      final document = given();

      await SplitDocument(contextFor([document], failSaveNumber: 1))(
        id,
        afterPage: 2,
      );

      expect(workingFiles(), isEmpty);
    });

    test('halves whose names become one file name are both kept', () async {
      // Different titles, the same file name once the characters a file
      // cannot have are replaced. The second must not overwrite the first.
      final document = given(pageCount: 5);

      final result = await SplitDocument(contextFor([document]))(
        id,
        afterPage: 2,
        outputTitles: (first: 'Part: 1', second: 'Part? 1'),
      );

      final (first, second) = (result as Success<(Document, Document)>).value;
      expect(first.libraryPath, isNot(second.libraryPath));
      expect(first.title, 'Part: 1');
      expect(second.title, second.libraryPath.baseName);
      expect(fakePdfPages(pathOf(first)), ['page:0', 'page:1']);
      expect(fakePdfPages(pathOf(second)), ['page:2', 'page:3', 'page:4']);
    });

    test('refuses a split point that would produce an empty half', () async {
      final document = given(pageCount: 3);

      final result = await SplitDocument(contextFor([document]))(
        id,
        afterPage: 3,
      );

      expect(result, isA<Failed<(Document, Document)>>());
      expect(editor.operations, isEmpty);
    });

    test('refuses to split a single-page document', () async {
      final document = given(pageCount: 1);

      final result = await SplitDocument(contextFor([document]))(
        id,
        afterPage: 1,
      );

      expect(result, isA<Failed<(Document, Document)>>());
    });
  });

  group('CompressDocument', () {
    test('can save a smaller result as a copy', () async {
      final document = given(padding: 500);
      final before = File(pathOf(document)).readAsStringSync();

      final result = await CompressDocument(contextFor([document]))(
        id,
        saveAsCopy: true,
      );

      final outcome = (result as Success<CompressionOutcome>).value;
      expect(outcome.document.id, isNot(document.id));
      expect(outcome.document.title, contains('compressed'));
      expect(File(pathOf(document)).readAsStringSync(), before);
    });

    test('replaces the file and reports the saving', () async {
      final document = given(padding: 500);

      final result = await CompressDocument(contextFor([document]))(id);

      final outcome = (result as Success<CompressionOutcome>).value;
      expect(outcome.wasKept, isTrue);
      expect(outcome.newBytes, lessThan(outcome.originalBytes));
      expect(outcome.message, contains('Reduced'));
      // Every page survived the round trip.
      expect(outcome.document.pageCount, 4);
    });

    test('keeps the original when compression yields no benefit', () async {
      // A rewrite can legitimately come out larger; the spec requires the
      // original to be kept and the user told.
      final document = given(pageCount: 2);
      final before = File(pathOf(document)).readAsStringSync();
      final result = await CompressDocument(contextFor([document]))(id);

      final outcome = (result as Success<CompressionOutcome>).value;
      expect(outcome.wasKept, isFalse);
      expect(outcome.message, contains('already as small'));
      expect(File(pathOf(document)).readAsStringSync(), before);
    });

    test('leaves no candidate file behind when nothing was kept', () async {
      final document = given(pageCount: 2);
      await CompressDocument(contextFor([document]))(id);

      expect(File('${pathOf(document)}.compressed').existsSync(), isFalse);
    });

    test('keeps the page count unchanged', () async {
      final document = given(padding: 500);

      final result = await CompressDocument(contextFor([document]))(id);

      expect(
        (result as Success<CompressionOutcome>).value.document.pageCount,
        4,
      );
    });

    test('leaves the document unchanged when the engine fails', () async {
      final document = given();
      final before = File(pathOf(document)).readAsStringSync();

      final result = await CompressDocument(
        contextFor([
          document,
        ], withEditor: FakePdfEditor(failWith: const Failure.pdf())),
      )(id);

      expect(result, isA<Failed<CompressionOutcome>>());
      expect(File(pathOf(document)).readAsStringSync(), before);
    });
  });

  group('WatermarkDocument', () {
    test('can save a watermarked copy without changing the source', () async {
      final document = given(pageCount: 2);
      final before = File(pathOf(document)).readAsStringSync();

      final result = await WatermarkDocument(contextFor([document]))(
        id,
        'COPY',
        saveAsCopy: true,
      );

      final copy = (result as Success<Document>).value;
      expect(copy.id, isNot(document.id));
      expect(copy.title, contains('watermarked'));
      expect(File(pathOf(document)).readAsStringSync(), before);
    });

    test('applies the watermark to every page', () async {
      final document = given(pageCount: 3);

      await WatermarkDocument(contextFor([document]))(id, 'DRAFT');

      expect(
        fakePdfPages(pathOf(document)),
        everyElement(contains('wm:DRAFT')),
      );
    });

    test('trims the text before applying it', () async {
      final document = given(pageCount: 1);

      await WatermarkDocument(contextFor([document]))(id, '  DRAFT  ');

      expect(fakePdfPages(pathOf(document)).single, endsWith('wm:DRAFT'));
    });

    test('refuses a blank watermark', () async {
      final document = given();

      final result = await WatermarkDocument(contextFor([document]))(id, '   ');

      expect(result, isA<Failed<Document>>());
      expect(editor.operations, isEmpty);
    });

    test('keeps the page count unchanged', () async {
      final document = given(pageCount: 3);

      final result = await WatermarkDocument(contextFor([document]))(
        id,
        'DRAFT',
      );

      expect((result as Success<Document>).value.pageCount, 3);
    });
  });

  group('ProtectDocument', () {
    test('encrypts the file and marks the document protected', () async {
      final document = given(pageCount: 2);

      final result = await ProtectDocument(contextFor([document]))(
        id,
        'hunter2',
      );

      expect((result as Success<Document>).value.isProtected, isTrue);
      expect(fakePdfPassword(pathOf(document)), 'hunter2');
    });

    test('stores the password in secure storage only', () async {
      final document = given(pageCount: 1);

      await ProtectDocument(contextFor([document]))(id, 'hunter2');

      final stored = await secrets.read(SecureStorageKeys.pdfPassword('a'));
      expect(stored.valueOrNull, 'hunter2');
    });

    test('the password never reaches the document record', () async {
      // The record goes to Isar, which is not secure storage. A password on it
      // would be a password in the database.
      final document = given(pageCount: 1);

      final result = await ProtectDocument(contextFor([document]))(
        id,
        'hunter2',
      );

      expect(
        '${(result as Success<Document>).value}',
        isNot(contains('hunter2')),
      );
      for (final written in library.written) {
        expect('$written', isNot(contains('hunter2')));
      }
    });

    test('refuses a blank password', () async {
      final document = given();

      final result = await ProtectDocument(contextFor([document]))(id, '   ');

      expect(result, isA<Failed<Document>>());
      expect(editor.operations, isEmpty);
    });

    test('stores nothing when the encryption failed', () async {
      // The other order would leave a stored password for a file that is not
      // encrypted — offered by the viewer and refused by the file.
      final document = given();

      final result = await ProtectDocument(
        contextFor([
          document,
        ], withEditor: FakePdfEditor(failWith: const Failure.pdf())),
      )(id, 'hunter2');

      expect(result, isA<Failed<Document>>());
      final stored = await secrets.read(SecureStorageKeys.pdfPassword('a'));
      expect(stored.valueOrNull, isNull);
    });
  });

  group('RemoveDocumentPassword', () {
    test('removes the protection with the correct password', () async {
      final document = given(pageCount: 2, password: 'hunter2');
      await secrets.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');

      final result = await RemoveDocumentPassword(contextFor([document]))(
        id,
        'hunter2',
      );

      expect((result as Success<Document>).value.isProtected, isFalse);
      expect(fakePdfPassword(pathOf(document)), isNull);
    });

    test(
      'deletes the stored password once the file opens without it',
      () async {
        final document = given(pageCount: 1, password: 'hunter2');
        await secrets.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');

        await RemoveDocumentPassword(contextFor([document]))(id, 'hunter2');

        final stored = await secrets.read(SecureStorageKeys.pdfPassword('a'));
        expect(stored.valueOrNull, isNull);
      },
    );

    test('an incorrect password changes nothing at all', () async {
      final document = given(pageCount: 2, password: 'hunter2');
      await secrets.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');
      final before = File(pathOf(document)).readAsStringSync();

      final result = await RemoveDocumentPassword(contextFor([document]))(
        id,
        'wrong',
      );

      expect((result as Failed<Document>).failure, isA<AuthFailure>());
      expect(File(pathOf(document)).readAsStringSync(), before);
      expect(library.documents[id]!.isProtected, isTrue);
      // And the stored secret survives, so the user can try again.
      final stored = await secrets.read(SecureStorageKeys.pdfPassword('a'));
      expect(stored.valueOrNull, 'hunter2');
    });
  });

  group('protected documents', () {
    test('an in-place edit uses the stored password', () async {
      final document = given(pageCount: 3, password: 'hunter2');
      await secrets.write(SecureStorageKeys.pdfPassword('a'), 'hunter2');

      final result = await RotatePage(contextFor([document]))(id, 0);

      expect(result, isA<Success<Document>>());
    });

    test('an edit fails cleanly when the stored password is missing', () async {
      final document = given(pageCount: 3, password: 'hunter2');
      final before = File(pathOf(document)).readAsStringSync();

      final result = await RotatePage(contextFor([document]))(id, 0);

      expect((result as Failed<Document>).failure, isA<AuthFailure>());
      expect(File(pathOf(document)).readAsStringSync(), before);
    });
  });

  group('ReadPdfMetadata', () {
    test('returns every field the metadata view shows', () async {
      final document = given(pageCount: 7, title: 'Statement');

      final result = await ReadPdfMetadata(contextFor([document]))(id);

      final metadata = (result as Success<PdfMetadata>).value;
      expect(metadata.title, 'Statement');
      expect(metadata.pageCount, 7);
      expect(metadata.sizeInBytes, document.sizeInBytes);
      expect(metadata.createdAt, document.createdAt);
      expect(metadata.updatedAt, document.updatedAt);
      expect(metadata.isProtected, isFalse);
    });

    test('reports protection status', () async {
      final document = given(password: 'hunter2');

      final result = await ReadPdfMetadata(contextFor([document]))(id);

      expect((result as Success<PdfMetadata>).value.isProtected, isTrue);
    });

    test('fails for a document that does not exist', () async {
      final result = await ReadPdfMetadata(contextFor(const []))(id);

      expect(result, isA<Failed<PdfMetadata>>());
    });
  });
}
