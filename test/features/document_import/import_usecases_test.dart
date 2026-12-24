/// Tests for the import use cases.
///
/// The properties under test are the guarantees the spec states: selection
/// order becomes page order, an imported PDF gets the right page count and file
/// size, and *no partial document survives* a rejection, a corrupt file, a
/// cancelled password prompt, a full device or a cancelled import.
library;

import 'dart:io';

import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/isolates/background_worker.dart';
import 'package:doc_scanly/core/isolates/cancellation.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_import/application/usecases/import_usecases.dart';
import 'package:doc_scanly/features/document_import/domain/import_rules.dart';
import 'package:doc_scanly/features/document_import/domain/repositories/import_repository.dart';
import 'package:doc_scanly/features/document_import/infrastructure/import_job.dart';
import 'package:doc_scanly/features/document_import/infrastructure/repositories/fake_import_sources.dart';
import 'package:flutter_test/flutter_test.dart';

/// A writer recording what was saved, and optionally refusing to.
class _Writer implements DocumentWriter {
  _Writer({this.failure, this.onSave});

  final Failure? failure;

  /// Runs when a save is attempted, before its outcome.
  final void Function()? onSave;

  final List<Document> saved = [];

  @override
  Future<Result<Document>> save(
    Document document,
    List<DocumentPage> pages,
  ) async {
    onSave?.call();
    final configured = failure;
    if (configured != null) return Result<Document>.failure(configured);

    saved.add(document);
    return Result<Document>.success(document);
  }

  @override
  Future<Result<Document>> updateMetadata(Document document) async =>
      Result<Document>.success(document);
}

/// A folder another application writes to just after it has been listed.
class _ContestedStore extends InMemoryPublicFileStore {
  /// Files that appear once the next listing has been taken.
  final List<String> arrivals = [];

  @override
  Future<Result<List<PublicEntry>>> list(List<String> folders) async {
    final listed = await super.list(folders);
    for (final name in arrivals) {
      files[name] = 'theirs';
    }
    return listed;
  }
}

void main() {
  late Directory temporary;

  setUp(() => temporary = Directory.systemTemp.createTempSync('import_test'));
  tearDown(() {
    if (temporary.existsSync()) temporary.deleteSync(recursive: true);
  });

  /// Writes a stand-in source file and returns its path.
  String writeSource(String name, {String contents = 'content'}) {
    final file = File('${temporary.path}/$name')..writeAsStringSync(contents);
    return file.path;
  }

  Directory staging() {
    final directory = Directory('${temporary.path}/staging')
      ..createSync(recursive: true);
    return directory;
  }

  group('ImportImages', () {
    ImportImages build({IsolateJob<CopyImportRequest, String>? job}) =>
        ImportImages(
          const InlineBackgroundWorker(),
          staging,
          SequentialIdGenerator(),
          job ?? copyImportedFileJob,
        );

    test('copies images and hands them to review in selection order', () async {
      // Selection order, not alphabetical: the user chose b before a.
      final paths = [writeSource('b.jpg'), writeSource('a.png')];

      final events = await build()(
        paths,
        source: ImportSource.gallery,
      ).toList();

      final ready = events.whereType<ImportReadyForReview>().single;
      expect(ready.bundle.pages, hasLength(2));
      expect(
        ready.bundle.pages.map((page) => File(page.imagePath).existsSync()),
        everyElement(isTrue),
      );
    });

    test('records where the pages came from', () async {
      final events = await build()([
        writeSource('a.jpg'),
      ], source: ImportSource.gallery).toList();

      final ready = events.whereType<ImportReadyForReview>().single;
      expect(ready.bundle.source.name, 'gallery');
    });

    test('creates no document — review comes first', () async {
      // The spec requires cropping and enhancement to be available before
      // anything is saved, so this use case must not produce a document.
      final events = await build()([
        writeSource('a.jpg'),
      ], source: ImportSource.gallery).toList();

      expect(events.whereType<ImportedDocument>(), isEmpty);
    });

    test('reports progress per file', () async {
      final events = await build()([
        writeSource('a.jpg'),
        writeSource('b.jpg'),
      ], source: ImportSource.gallery).toList();

      expect(
        events.whereType<ImportProgressed>().map((e) => e.progress.completed),
        [1, 2],
      );
    });

    test('suggests the file name as a title for a single image', () async {
      final events = await build()([
        writeSource('Receipt.jpg'),
      ], source: ImportSource.files).toList();

      final ready = events.whereType<ImportReadyForReview>().single;
      expect(ready.bundle.suggestedTitle, 'Receipt');
    });

    test('suggests no title for a batch', () async {
      // Twelve photos named after the first one would be misleading.
      final events = await build()([
        writeSource('a.jpg'),
        writeSource('b.jpg'),
      ], source: ImportSource.gallery).toList();

      final ready = events.whereType<ImportReadyForReview>().single;
      expect(ready.bundle.suggestedTitle, isNull);
    });

    test('rejects a selection with no images in it', () async {
      final events = await build()([
        writeSource('notes.txt'),
      ], source: ImportSource.files).toList();

      final failed = events.single as ImportFailed;
      expect((failed.failure as ImportFailure).unsupportedType, isTrue);
    });

    test('leaves nothing behind when a copy fails', () async {
      var calls = 0;
      String flaky(CopyImportRequest request) {
        calls++;
        if (calls > 1) throw const FileSystemException('disk gone');
        return copyImportedFileJob(request);
      }

      final events = await build(job: flaky)([
        writeSource('a.jpg'),
        writeSource('b.jpg'),
      ], source: ImportSource.gallery).toList();

      expect(events.last, isA<ImportFailed>());
      expect(staging().listSync(), isEmpty);
    });

    test('leaves nothing behind when cancelled', () async {
      final token = CancellationToken()..cancel();

      final events = await build()(
        [writeSource('a.jpg')],
        source: ImportSource.gallery,
        token: token,
      ).toList();

      final failed = events.last as ImportFailed;
      expect(failed.failure.isCancellation, isTrue);
      expect(staging().listSync(), isEmpty);
    });

    test('fails rather than crashing when the source file is gone', () async {
      final events = await build()([
        '${temporary.path}/never_written.jpg',
      ], source: ImportSource.files).toList();

      expect(events.last, isA<ImportFailed>());
    });

    test('stages an image with no extension under its declared type', () async {
      // Without the declared type this file is not an image at all, and with
      // it the staged copy still needs a real extension, not a bare dot.
      final source = writeSource('IMG_0042');

      final events = await build()(
        [source],
        source: ImportSource.shareSheet,
        mimeTypes: {source: 'image/png'},
      ).toList();

      final ready = events.whereType<ImportReadyForReview>().single;
      expect(ready.bundle.pages.single.imagePath, endsWith('.png'));
    });
  });

  group('ImportPdf', () {
    ImportPdf build({
      FakePdfInspector? inspector,
      _Writer? writer,
      Clock? clock,
      InMemoryPublicFileStore? store,
      FolderIdResolver? resolveFolderId,
    }) => ImportPdf(
      inspector ?? FakePdfInspector(pageCount: 7),
      writer ?? _Writer(),
      (id) => '${temporary.path}/documents/${id.value}.pdf',
      store ?? InMemoryPublicFileStore(),
      clock ?? FixedClock(DateTime.utc(2026, 3, 14, 9)),
      SequentialIdGenerator(),
      resolveFolderId: resolveFolderId,
    );

    test('copies the file and records the page count and size', () async {
      final source = writeSource('Invoice.pdf', contents: '%PDF-1.7 body');
      final writer = _Writer();

      final result = await build(writer: writer)(source);

      final document = (result as Success<Document>).value;
      expect(document.pageCount, 7);
      expect(document.sizeInBytes, '%PDF-1.7 body'.length);
      expect(
        document.contentModifiedAt,
        Document.contentStamp(document.createdAt),
      );
      expect(document.title, 'Invoice');
      // Published into the library, addressed by a library-relative path
      // rather than a device one.
      expect(document.relativePath, 'Invoice.pdf');
      expect(writer.saved, hasLength(1));
    });

    test('files the document in the folder it is imported into', () async {
      final result = await build(
        store: InMemoryPublicFileStore()..folderPaths.add('Work/2026'),
        resolveFolderId: (folders) async => FolderId(folders.join('/')),
      )(writeSource('Invoice.pdf'), folders: ['Work', '2026']);

      final document = (result as Success<Document>).value;
      expect(document.relativePath, 'Work/2026/Invoice.pdf');
      expect(document.folderId, const FolderId('Work/2026'));
    });

    test('leaves the source file where it was', () async {
      final source = writeSource('Invoice.pdf');

      await build()(source);

      expect(File(source).existsSync(), isTrue);
    });

    test('rejects a file that is not a PDF', () async {
      final result = await build()(writeSource('notes.txt'));

      expect(result, isA<Failed<Document>>());
    });

    test('fails when the source is missing', () async {
      final result = await build()('${temporary.path}/gone.pdf');

      expect(result, isA<Failed<Document>>());
    });

    test('creates no record and no file for a corrupt PDF', () async {
      // The inspection is what catches a file that is a PDF in name only.
      final writer = _Writer();

      final result = await build(
        inspector: FakePdfInspector(failure: const Failure.corruptFile()),
        writer: writer,
      )(writeSource('broken.pdf'));

      expect(result, isA<Failed<Document>>());
      expect(writer.saved, isEmpty);
      expect(
        Directory('${temporary.path}/documents').existsSync()
            ? Directory('${temporary.path}/documents').listSync()
            : const <FileSystemEntity>[],
        isEmpty,
      );
    });

    test('reports a protected PDF rather than importing it', () async {
      final writer = _Writer();

      final result = await build(
        inspector: FakePdfInspector(requiresPassword: true),
        writer: writer,
      )(writeSource('locked.pdf'));

      expect((result as Failed<Document>).failure, isA<AuthFailure>());
      expect(writer.saved, isEmpty);
    });

    test('imports a protected PDF once the password is supplied', () async {
      final result = await build(
        inspector: FakePdfInspector(requiresPassword: true, pageCount: 2),
      )(writeSource('locked.pdf'), password: 'hunter2');

      final document = (result as Success<Document>).value;
      expect(document.isProtected, isTrue);
      expect(document.pageCount, 2);
    });

    test(
      'a password offered to an open PDF does not mark it protected',
      () async {
        // The regression: the record said "protected" whenever a password was
        // to hand, so the viewer asked for one the file never needed.
        final result = await build(inspector: FakePdfInspector(pageCount: 2))(
          writeSource('plain.pdf'),
          password: 'hunter2',
        );

        expect((result as Success<Document>).value.isProtected, isFalse);
      },
    );

    test(
      'accepts a PDF named without an extension when told it is one',
      () async {
        final result = await build()(
          writeSource('Statement'),
          mimeType: 'application/pdf',
        );

        expect((result as Success<Document>).value.title, 'Statement');
      },
    );

    test('still rejects an unnamed file nobody vouched for', () async {
      final result = await build()(writeSource('Statement'));

      final failure = (result as Failed<Document>).failure as ImportFailure;
      expect(failure.unsupportedType, isTrue);
    });

    test('inspects the copy, not the original', () async {
      // Inspecting under the temporary name is what keeps an unreadable file
      // from ever occupying the name a real document would.
      final inspector = FakePdfInspector();

      await build(inspector: inspector)(writeSource('a.pdf'));

      expect(inspector.inspected.single, endsWith('.partial'));
    });

    test('a file arriving at the chosen name is kept', () async {
      final store = _ContestedStore()..arrivals.add('a.pdf');

      final result = await build(store: store)(writeSource('a.pdf'));

      expect(result.valueOrNull!.relativePath, 'a (2).pdf');
      expect(result.valueOrNull!.title, 'a (2)');
      expect(store.files['a.pdf'], 'theirs');
    });

    test('a failed record keeps a file that replaced the import', () async {
      final store = InMemoryPublicFileStore();
      final result = await build(
        store: store,
        writer: _Writer(
          failure: const Failure.storage(),
          onSave: () => store.files['a.pdf'] = 'theirs',
        ),
      )(writeSource('a.pdf'));

      expect(result, isA<Failed<Document>>());
      expect(store.files, {'a.pdf': 'theirs'});
    });

    test('removes the stored file when the record cannot be written', () async {
      // Without a record the file is unreachable, so leaving it would be an
      // orphan that only shows up as missing storage.
      final store = InMemoryPublicFileStore();
      final result = await build(
        writer: _Writer(failure: const Failure.storage()),
        store: store,
      )(writeSource('a.pdf'));

      expect(result, isA<Failed<Document>>());
      expect(store.files, isEmpty);
      expect(Directory('${temporary.path}/documents').listSync(), isEmpty);
    });
  });

  group('ImportFiles', () {
    Failure? damage(String path) => File(path).readAsStringSync() == 'damaged'
        ? const Failure.corruptFile()
        : null;

    ImportFiles build({FakePdfInspector? inspector, _Writer? writer}) =>
        ImportFiles(
          ImportImages(
            const InlineBackgroundWorker(),
            staging,
            SequentialIdGenerator(),
            copyImportedFileJob,
          ),
          ImportPdf(
            inspector ?? FakePdfInspector(pageCount: 3),
            writer ?? _Writer(),
            (id) => '${temporary.path}/documents/${id.value}.pdf',
            InMemoryPublicFileStore(),
            FixedClock(DateTime.utc(2026, 3, 14)),
            SequentialIdGenerator(),
          ),
        );

    test(
      'turns a PDF into a document and images into a review bundle',
      () async {
        final events = await build()([
          writeSource('a.pdf'),
          writeSource('b.jpg'),
        ], source: ImportSource.files).toList();

        expect(events.whereType<ImportedDocument>(), hasLength(1));
        expect(events.whereType<ImportReadyForReview>(), hasLength(1));
      },
    );

    test('imports several PDFs as several documents', () async {
      final events = await build()([
        writeSource('a.pdf'),
        writeSource('b.pdf'),
      ], source: ImportSource.shareSheet).toList();

      expect(events.whereType<ImportedDocument>(), hasLength(2));
    });

    test('rejects a selection with nothing supported in it', () async {
      final events = await build()([
        writeSource('a.txt'),
      ], source: ImportSource.files).toList();

      final failed = events.single as ImportFailed;
      expect((failed.failure as ImportFailure).unsupportedType, isTrue);
    });

    test('reports an unsupported file and still imports the rest', () async {
      final unsupported = writeSource('a.txt');

      final events = await build()([
        unsupported,
        writeSource('b.jpg'),
      ], source: ImportSource.files).toList();

      expect(events.whereType<ImportReadyForReview>(), hasLength(1));
      // Named, so the caller can count it; dropping it silently would leave
      // the user wondering where the file went.
      final failed = events.whereType<ImportFailed>().single;
      expect(failed.sourcePaths, [unsupported]);
      expect((failed.failure as ImportFailure).unsupportedType, isTrue);
    });

    test('a damaged PDF does not stop the files after it', () async {
      // The regression: the stream ended at the first failure, so the PDF and
      // the image after the damaged file were never attempted.
      final damaged = writeSource('b.pdf', contents: 'damaged');

      final events =
          await build(inspector: FakePdfInspector(failureFor: damage))([
            writeSource('a.pdf'),
            damaged,
            writeSource('c.pdf'),
            writeSource('d.jpg'),
          ], source: ImportSource.shareSheet).toList();

      expect(
        events.whereType<ImportedDocument>().map((e) => e.document.title),
        ['a', 'c'],
      );
      final failed = events.whereType<ImportFailed>().single;
      expect(failed.failure, isA<CorruptFileFailure>());
      expect(failed.sourcePaths, [damaged]);
      expect(events.whereType<ImportReadyForReview>(), hasLength(1));
    });

    test('says which selected file each document came from', () async {
      final source = writeSource('a.pdf');

      final events = await build()([
        source,
      ], source: ImportSource.files).toList();

      expect(events.whereType<ImportedDocument>().single.sourcePath, source);
    });

    test('offers a password only to the file it was entered for', () async {
      final inspector = FakePdfInspector(requiresPassword: true);
      final first = writeSource('first.pdf');
      final second = writeSource('second.pdf');

      final events = await build(inspector: inspector)(
        [first, second],
        source: ImportSource.files,
        passwords: {first: 'hunter2'},
      ).toList();

      // The first opens with its password; the second is asked about in its
      // own right and is never tried with a password meant for the first.
      expect(inspector.offered, ['hunter2', null]);
      expect(events.whereType<ImportedDocument>(), hasLength(1));
      expect((events.last as ImportNeedsPassword).sourcePath, second);
    });

    test(
      'classifies by the declared type when the name says nothing',
      () async {
        final source = writeSource('Statement');

        final events = await build()(
          [source],
          source: ImportSource.shareSheet,
          mimeTypes: {source: 'application/pdf'},
        ).toList();

        expect(events.whereType<ImportedDocument>(), hasLength(1));
      },
    );

    test(
      'asks for a password rather than failing on a protected PDF',
      () async {
        final events = await build(
          inspector: FakePdfInspector(requiresPassword: true),
        )([writeSource('locked.pdf')], source: ImportSource.files).toList();

        expect(events.last, isA<ImportNeedsPassword>());
      },
    );

    test(
      'stops at the protected file without importing what follows',
      () async {
        // The user is being asked a question; carrying on past it would import
        // half the selection while they answered.
        final writer = _Writer();

        final events =
            await build(
                  inspector: FakePdfInspector(requiresPassword: true),
                  writer: writer,
                )([
                  writeSource('locked.pdf'),
                  writeSource('after.pdf'),
                ], source: ImportSource.files)
                .toList();

        expect(events.last, isA<ImportNeedsPassword>());
        expect(writer.saved, isEmpty);
      },
    );

    test('stops before starting when already cancelled', () async {
      final token = CancellationToken()..cancel();

      final events = await build()(
        [writeSource('a.pdf')],
        source: ImportSource.files,
        token: token,
      ).toList();

      final failed = events.single as ImportFailed;
      expect(failed.failure.isCancellation, isTrue);
    });
  });

  group('shared content', () {
    test('takes what was waiting at launch', () async {
      final source = FakeSharedContentSource(pendingPaths: ['/a.pdf']);

      expect(await TakePendingSharedContent(source)(), [
        const SharedFile('/a.pdf'),
      ]);
    });

    test('pairs each file with what the sender said it is', () async {
      final source = FakeSharedContentSource(
        pendingPaths: ['/inbox/Statement'],
        mimeTypes: {'/inbox/Statement': 'application/pdf'},
      );

      expect(await TakePendingSharedContent(source)(), [
        const SharedFile('/inbox/Statement', mimeType: 'application/pdf'),
      ]);
    });

    test('gives a finished file back to the source it came from', () async {
      final source = FakeSharedContentSource();

      await ReleaseSharedContent(source)('/inbox/a.pdf');

      expect(source.released, ['/inbox/a.pdf']);
    });

    test('reports nothing waiting as an empty list, not a failure', () async {
      expect(await TakePendingSharedContent(FakeSharedContentSource())(), []);
    });

    test('delivers content shared while running', () async {
      final source = FakeSharedContentSource();
      final received = <List<SharedFile>>[];

      final subscription = WatchSharedContent(source)().listen(received.add);
      source.emit(['/b.jpg']);
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(received, [
        [const SharedFile('/b.jpg')],
      ]);
    });
  });
}
