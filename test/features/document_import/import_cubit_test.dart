/// Cubit tests for the import flow.
library;

import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/isolates/background_worker.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_import/application/usecases/import_usecases.dart';
import 'package:doc_scanly/features/document_import/domain/import_rules.dart';
import 'package:doc_scanly/features/document_import/domain/repositories/import_repository.dart';
import 'package:doc_scanly/features/document_import/infrastructure/import_job.dart';
import 'package:doc_scanly/features/document_import/infrastructure/repositories/fake_import_sources.dart';
import 'package:doc_scanly/features/document_import/presentation/cubit/import_cubit.dart';
import 'package:doc_scanly/features/document_import/presentation/cubit/import_state.dart';
import 'package:flutter_test/flutter_test.dart';

class _Writer implements DocumentWriter {
  @override
  Future<Result<Document>> save(
    Document document,
    List<DocumentPage> pages,
  ) async => Result<Document>.success(document);

  @override
  Future<Result<Document>> updateMetadata(Document document) async =>
      Result<Document>.success(document);
}

void main() {
  late Directory temporary;

  setUp(() => temporary = Directory.systemTemp.createTempSync('import_cubit'));
  tearDown(() {
    if (temporary.existsSync()) temporary.deleteSync(recursive: true);
  });

  String writeSource(String name, {String contents = 'content'}) {
    final file = File('${temporary.path}/$name')..writeAsStringSync(contents);
    return file.path;
  }

  /// Whether the staged copy at [path] stands for a protected PDF.
  ///
  /// The inspector is shown the staged copy, never the original, so a test
  /// that mixes protected and plain files marks them by what they contain.
  bool isLocked(String path) => File(path).readAsStringSync() == 'locked';

  /// Why the staged copy at [path] cannot be read, when it stands for a
  /// damaged PDF.
  Failure? damage(String path) => File(path).readAsStringSync() == 'damaged'
      ? const Failure.corruptFile()
      : null;

  ImportCubit build({
    FakeGalleryPicker? gallery,
    FakeFileBrowser? files,
    FakePdfInspector? inspector,
    List<String> folders = const [],
    ReleaseImportSource? releaseSource,
  }) {
    Directory staging() =>
        Directory('${temporary.path}/staging')..createSync(recursive: true);

    return ImportCubit(
      gallery ?? FakeGalleryPicker(),
      files ?? FakeFileBrowser(),
      ImportFiles(
        ImportImages(
          const InlineBackgroundWorker(),
          staging,
          SequentialIdGenerator(),
          copyImportedFileJob,
        ),
        ImportPdf(
          inspector ?? FakePdfInspector(pageCount: 2),
          _Writer(),
          (id) => '${temporary.path}/documents/${id.value}.pdf',
          InMemoryPublicFileStore()..folderPaths.add(folders.join('/')),
          FixedClock(DateTime.utc(2026, 3, 14)),
          SequentialIdGenerator(),
        ),
      ),
      folders: folders,
      releaseSource: releaseSource,
    );
  }

  test('a password retry still imports into the open folder', () async {
    final cubit = build(
      files: FakeFileBrowser(paths: [writeSource('a.pdf')]),
      inspector: FakePdfInspector(pageCount: 2, requiresPassword: true),
      folders: ['Work'],
    );
    addTearDown(cubit.close);

    await cubit.fromFiles();
    expect(cubit.state.status, ImportStatus.awaitingPassword);
    await cubit.submitPassword('secret');

    expect(cubit.state.imported.single.relativePath, 'Work/a.pdf');
  });

  group('gallery', () {
    blocTest<ImportCubit, ImportState>(
      'copies the selection and reaches review',
      build: () =>
          build(gallery: FakeGalleryPicker(paths: [writeSource('a.jpg')])),
      act: (cubit) => cubit.fromGallery(),
      expect: () => [
        isA<ImportState>().having(
          (s) => s.status,
          'status',
          ImportStatus.choosing,
        ),
        isA<ImportState>().having(
          (s) => s.status,
          'status',
          ImportStatus.importing,
        ),
        isA<ImportState>().having((s) => s.progress?.completed, 'completed', 1),
        isA<ImportState>()
            .having((s) => s.status, 'status', ImportStatus.readyForReview)
            .having((s) => s.bundle?.pageCount, 'pages', 1),
      ],
    );

    blocTest<ImportCubit, ImportState>(
      'returns to the sources when the picker is cancelled',
      build: build,
      act: (cubit) => cubit.fromGallery(),
      skip: 1,
      expect: () => [
        isA<ImportState>()
            .having((s) => s.status, 'status', ImportStatus.idle)
            .having((s) => s.failure, 'failure', isNull),
      ],
    );

    blocTest<ImportCubit, ImportState>(
      'shows the permission view when photo access is refused',
      build: () => build(
        gallery: FakeGalleryPicker(
          failure: const Failure.permission(
            kind: PermissionKind.photos,
            permanentlyDenied: true,
          ),
        ),
      ),
      act: (cubit) => cubit.fromGallery(),
      skip: 1,
      expect: () => [
        isA<ImportState>()
            .having((s) => s.status, 'status', ImportStatus.permissionDenied)
            .having((s) => s.isPermanentlyDenied, 'permanentlyDenied', isTrue),
      ],
    );

    blocTest<ImportCubit, ImportState>(
      'reports any other picker failure as an error',
      build: () =>
          build(gallery: FakeGalleryPicker(failure: const Failure.import())),
      act: (cubit) => cubit.fromGallery(),
      skip: 1,
      expect: () => [
        isA<ImportState>()
            .having((s) => s.status, 'status', ImportStatus.failure)
            .having((s) => s.message, 'message', isNotNull),
      ],
    );
  });

  group('files', () {
    blocTest<ImportCubit, ImportState>(
      'imports a PDF and reports done',
      build: () => build(files: FakeFileBrowser(paths: [writeSource('a.pdf')])),
      act: (cubit) => cubit.fromFiles(),
      skip: 2,
      expect: () => [
        isA<ImportState>().having((s) => s.imported, 'imported', hasLength(1)),
        isA<ImportState>()
            .having((s) => s.status, 'status', ImportStatus.done)
            .having((s) => s.outcomeMessage, 'outcome', '1 document imported.'),
      ],
    );

    blocTest<ImportCubit, ImportState>(
      'reports how many documents a batch created',
      build: () => build(
        files: FakeFileBrowser(
          paths: [writeSource('a.pdf'), writeSource('b.pdf')],
        ),
      ),
      act: (cubit) => cubit.fromFiles(),
      verify: (cubit) =>
          expect(cubit.state.outcomeMessage, '2 documents imported.'),
    );

    blocTest<ImportCubit, ImportState>(
      'rejects an unsupported selection without importing anything',
      build: () => build(files: FakeFileBrowser(paths: [writeSource('a.txt')])),
      act: (cubit) => cubit.fromFiles(),
      skip: 2,
      expect: () => [
        isA<ImportState>()
            .having((s) => s.status, 'status', ImportStatus.failure)
            .having((s) => s.imported, 'imported', isEmpty),
      ],
    );
  });

  group('protected PDFs', () {
    blocTest<ImportCubit, ImportState>(
      'prompts for a password rather than failing',
      build: () => build(
        files: FakeFileBrowser(paths: [writeSource('locked.pdf')]),
        inspector: FakePdfInspector(requiresPassword: true),
      ),
      act: (cubit) => cubit.fromFiles(),
      skip: 2,
      expect: () => [
        isA<ImportState>()
            .having((s) => s.status, 'status', ImportStatus.awaitingPassword)
            // Not marked rejected on the first prompt: the file is simply
            // asking, and the user has not got anything wrong yet.
            .having((s) => s.passwordRejected, 'passwordRejected', isFalse),
      ],
    );

    blocTest<ImportCubit, ImportState>(
      'imports once the correct password is entered',
      build: () => build(
        files: FakeFileBrowser(paths: [writeSource('locked.pdf')]),
        inspector: FakePdfInspector(requiresPassword: true, pageCount: 4),
      ),
      act: (cubit) async {
        await cubit.fromFiles();
        await cubit.submitPassword('hunter2');
      },
      verify: (cubit) {
        expect(cubit.state.status, ImportStatus.done);
        expect(cubit.state.imported.single.pageCount, 4);
      },
    );

    blocTest<ImportCubit, ImportState>(
      'creates no document when the prompt is abandoned',
      build: () => build(
        files: FakeFileBrowser(paths: [writeSource('locked.pdf')]),
        inspector: FakePdfInspector(requiresPassword: true),
      ),
      act: (cubit) async {
        await cubit.fromFiles();
        await cubit.cancelPassword();
      },
      verify: (cubit) {
        expect(cubit.state.status, ImportStatus.idle);
        expect(cubit.state.imported, isEmpty);
      },
    );

    test('a retry resumes at the file that asked', () async {
      // The regression: the retry used to run the whole selection again, so
      // the plain file was imported twice, the second time as "a (2)".
      final inspector = FakePdfInspector(isProtectedFile: isLocked);
      final cubit = build(
        files: FakeFileBrowser(
          paths: [
            writeSource('a.pdf'),
            writeSource('b.pdf', contents: 'locked'),
            writeSource('c.pdf'),
          ],
        ),
        inspector: inspector,
      );
      addTearDown(cubit.close);

      await cubit.fromFiles();
      expect(cubit.state.status, ImportStatus.awaitingPassword);
      expect(cubit.state.protectedFilePath, endsWith('b.pdf'));
      expect(cubit.state.imported.map((d) => d.title), ['a']);

      await cubit.submitPassword('hunter2');

      expect(cubit.state.status, ImportStatus.done);
      expect(cubit.state.imported.map((d) => d.title), ['a', 'b', 'c']);
      expect(cubit.state.imported.map((d) => d.relativePath), [
        'a.pdf',
        'b.pdf',
        'c.pdf',
      ]);
    });

    test('the password is offered only to the file that asked', () async {
      // The regression: one password was handed to every PDF in the batch and
      // every one of them was then recorded as protected.
      final inspector = FakePdfInspector(isProtectedFile: isLocked);
      final cubit = build(
        files: FakeFileBrowser(
          paths: [
            writeSource('a.pdf'),
            writeSource('b.pdf', contents: 'locked'),
            writeSource('c.pdf'),
          ],
        ),
        inspector: inspector,
      );
      addTearDown(cubit.close);

      await cubit.fromFiles();
      await cubit.submitPassword('hunter2');

      // a, then b refused, then b again with the password, then c.
      expect(inspector.offered, [null, null, 'hunter2', null]);
      expect(
        {for (final d in cubit.state.imported) d.title: d.isProtected},
        {'a': false, 'b': true, 'c': false},
      );
    });

    test('a wrong password keeps the prompt up and imports nothing', () async {
      final cubit = build(
        files: FakeFileBrowser(
          paths: [
            writeSource('a.pdf'),
            writeSource('b.pdf', contents: 'locked'),
          ],
        ),
        inspector: FakePdfInspector(
          isProtectedFile: isLocked,
          password: 'hunter2',
        ),
      );
      addTearDown(cubit.close);

      await cubit.fromFiles();
      await cubit.submitPassword('wrong');

      expect(cubit.state.status, ImportStatus.awaitingPassword);
      expect(cubit.state.passwordRejected, isTrue);
      // Each wrong attempt used to add another copy of the file before it.
      expect(cubit.state.imported.map((d) => d.title), ['a']);

      await cubit.submitPassword('hunter2');

      expect(cubit.state.status, ImportStatus.done);
      expect(cubit.state.imported.map((d) => d.title), ['a', 'b']);
    });

    test('a second protected file is asked about, not accused', () async {
      final cubit = build(
        files: FakeFileBrowser(
          paths: [
            writeSource('a.pdf', contents: 'locked'),
            writeSource('b.pdf', contents: 'locked'),
          ],
        ),
        inspector: FakePdfInspector(isProtectedFile: isLocked),
      );
      addTearDown(cubit.close);

      await cubit.fromFiles();
      await cubit.submitPassword('first');

      // The password for a.pdf was right. b.pdf is simply the next file
      // asking, so its prompt must not open by saying the entry was wrong.
      expect(cubit.state.status, ImportStatus.awaitingPassword);
      expect(cubit.state.protectedFilePath, endsWith('b.pdf'));
      expect(cubit.state.passwordRejected, isFalse);
    });

    test('declining one file still imports the files after it', () async {
      final cubit = build(
        files: FakeFileBrowser(
          paths: [
            writeSource('a.pdf', contents: 'locked'),
            writeSource('b.pdf'),
          ],
        ),
        inspector: FakePdfInspector(isProtectedFile: isLocked),
      );
      addTearDown(cubit.close);

      await cubit.fromFiles();
      await cubit.cancelPassword();

      expect(cubit.state.status, ImportStatus.done);
      expect(cubit.state.imported.map((d) => d.title), ['b']);
    });
  });

  group('a batch with a file that cannot be imported', () {
    test('imports the rest and says how many failed', () async {
      // The regression: the import stopped at the first bad file, so every
      // file after it was dropped and the failure was never mentioned.
      final cubit = build(
        files: FakeFileBrowser(
          paths: [
            writeSource('a.pdf'),
            writeSource('b.pdf', contents: 'damaged'),
            writeSource('c.pdf'),
          ],
        ),
        inspector: FakePdfInspector(failureFor: damage),
      );
      addTearDown(cubit.close);

      await cubit.fromFiles();

      expect(cubit.state.status, ImportStatus.done);
      expect(cubit.state.imported.map((d) => d.title), ['a', 'c']);
      expect(cubit.state.failedCount, 1);
      expect(cubit.state.outcomeMessage, '2 imported, 1 failed.');
    });

    test('counts a file of an unsupported type as failed', () async {
      final cubit = build(
        files: FakeFileBrowser(
          paths: [writeSource('a.pdf'), writeSource('notes.txt')],
        ),
      );
      addTearDown(cubit.close);

      await cubit.fromFiles();

      expect(cubit.state.status, ImportStatus.done);
      expect(cubit.state.outcomeMessage, '1 imported, 1 failed.');
    });

    test('shows the reason when nothing at all was imported', () async {
      final cubit = build(
        files: FakeFileBrowser(
          paths: [writeSource('a.pdf', contents: 'damaged')],
        ),
        inspector: FakePdfInspector(failureFor: damage),
      );
      addTearDown(cubit.close);

      await cubit.fromFiles();

      // One file, one failure: the error view, with that file's own reason.
      expect(cubit.state.status, ImportStatus.failure);
      expect(cubit.state.failure, isA<CorruptFileFailure>());
      expect(cubit.state.imported, isEmpty);
    });

    test('still reaches review, and keeps the count for it', () async {
      final cubit = build(
        files: FakeFileBrowser(
          paths: [
            writeSource('a.pdf', contents: 'damaged'),
            writeSource('b.jpg'),
          ],
        ),
        inspector: FakePdfInspector(failureFor: damage),
      );
      addTearDown(cubit.close);

      await cubit.fromFiles();

      expect(cubit.state.status, ImportStatus.readyForReview);
      expect(cubit.state.bundle?.pageCount, 1);
      expect(cubit.state.hasOutcomeToReport, isTrue);
      expect(cubit.state.outcomeMessage, '1 file could not be imported.');
    });
  });

  group('share sheet', () {
    blocTest<ImportCubit, ImportState>(
      'imports content handed over by another application',
      build: build,
      act: (cubit) =>
          cubit.fromShareSheet([SharedFile(writeSource('shared.pdf'))]),
      verify: (cubit) {
        expect(cubit.state.status, ImportStatus.done);
        expect(cubit.state.source, ImportSource.shareSheet);
      },
    );

    test('imports a PDF whose name does not say it is one', () async {
      // Shared as "Statement", with the sender saying it is a PDF. Judged by
      // its name alone this was refused as an unsupported type.
      final cubit = build();
      addTearDown(cubit.close);

      await cubit.fromShareSheet([
        SharedFile(writeSource('Statement'), mimeType: 'application/pdf'),
      ]);

      expect(cubit.state.status, ImportStatus.done);
      expect(cubit.state.imported.single.title, 'Statement');
    });

    test(
      'stages an image by its declared type when it has no extension',
      () async {
        final cubit = build();
        addTearDown(cubit.close);

        await cubit.fromShareSheet([
          SharedFile(writeSource('IMG_0042'), mimeType: 'image/jpeg'),
        ]);

        expect(cubit.state.status, ImportStatus.readyForReview);
        expect(cubit.state.bundle!.pages.single.imagePath, endsWith('.jpg'));
      },
    );
  });

  group('giving shared files back', () {
    test('every file is given back once the import has finished', () async {
      final released = <String>[];
      final good = writeSource('a.pdf');
      final bad = writeSource('b.pdf', contents: 'damaged');
      final cubit = build(
        inspector: FakePdfInspector(failureFor: damage),
        releaseSource: (path) async => released.add(path),
      );
      addTearDown(cubit.close);

      await cubit.fromShareSheet([SharedFile(good), SharedFile(bad)]);

      // Success or failure makes no difference: neither copy has any further
      // use, and nothing else will ever delete it.
      expect(released, unorderedEquals([good, bad]));
    });

    test(
      'a file waiting for its password is kept until it is answered',
      () async {
        final released = <String>[];
        final locked = writeSource('locked.pdf');
        final cubit = build(
          inspector: FakePdfInspector(requiresPassword: true),
          releaseSource: (path) async => released.add(path),
        );
        addTearDown(cubit.close);

        await cubit.fromShareSheet([SharedFile(locked)]);

        // Given back now, the retry would have nothing left to open.
        expect(cubit.state.status, ImportStatus.awaitingPassword);
        expect(released, isEmpty);

        await cubit.submitPassword('hunter2');

        expect(cubit.state.status, ImportStatus.done);
        expect(released, [locked]);
      },
    );

    test('a finished file is given back before the next one asks', () async {
      // The process can be killed while the prompt is up, and the share is
      // then read again. Whatever was not given back by then is imported a
      // second time.
      final released = <String>[];
      final open = writeSource('open.pdf');
      final bad = writeSource('bad.pdf', contents: 'damaged');
      final locked = writeSource('locked.pdf', contents: 'locked');
      final last = writeSource('last.pdf');
      final cubit = build(
        inspector: FakePdfInspector(
          isProtectedFile: isLocked,
          failureFor: damage,
        ),
        releaseSource: (path) async => released.add(path),
      );
      addTearDown(cubit.close);

      await cubit.fromShareSheet([
        for (final path in [open, bad, locked, last]) SharedFile(path),
      ]);

      expect(cubit.state.status, ImportStatus.awaitingPassword);
      expect(released, [open, bad]);

      await cubit.submitPassword('hunter2');

      expect(cubit.state.status, ImportStatus.done);
      expect(released, [open, bad, locked, last]);
    });

    test('a declined file is given back before the next one asks', () async {
      final released = <String>[];
      final first = writeSource('first.pdf', contents: 'locked');
      final second = writeSource('second.pdf', contents: 'locked');
      final cubit = build(
        inspector: FakePdfInspector(isProtectedFile: isLocked),
        releaseSource: (path) async => released.add(path),
      );
      addTearDown(cubit.close);

      await cubit.fromShareSheet([SharedFile(first), SharedFile(second)]);
      await cubit.cancelPassword();

      expect(cubit.state.status, ImportStatus.awaitingPassword);
      expect(cubit.state.protectedFilePath, second);
      expect(released, [first]);
    });

    test('declining twice at once imports the rest once', () async {
      final locked = writeSource('locked.pdf', contents: 'locked');
      final open = writeSource('open.pdf');
      final cubit = build(
        inspector: FakePdfInspector(isProtectedFile: isLocked),
        releaseSource: (_) => Future<void>.delayed(Duration.zero),
      );
      addTearDown(cubit.close);

      await cubit.fromShareSheet([SharedFile(locked), SharedFile(open)]);
      await Future.wait([cubit.cancelPassword(), cubit.cancelPassword()]);

      expect(cubit.state.status, ImportStatus.done);
      expect(cubit.state.imported, hasLength(1));
    });

    test('a declined file is given back', () async {
      final released = <String>[];
      final locked = writeSource('locked.pdf');
      final cubit = build(
        inspector: FakePdfInspector(requiresPassword: true),
        releaseSource: (path) async => released.add(path),
      );
      addTearDown(cubit.close);

      await cubit.fromShareSheet([SharedFile(locked)]);
      await cubit.cancelPassword();

      expect(released, [locked]);
    });

    test('closing with the prompt still up gives the file back', () async {
      final released = <String>[];
      final locked = writeSource('locked.pdf');
      final cubit = build(
        inspector: FakePdfInspector(requiresPassword: true),
        releaseSource: (path) async => released.add(path),
      );

      await cubit.fromShareSheet([SharedFile(locked)]);
      await cubit.close();

      expect(released, [locked]);
    });

    test('a release that fails does not fail the import', () async {
      final cubit = build(
        releaseSource: (path) async => throw const FileSystemException('busy'),
      );
      addTearDown(cubit.close);

      await cubit.fromShareSheet([SharedFile(writeSource('a.pdf'))]);

      expect(cubit.state.status, ImportStatus.done);
    });
  });

  group('dismissError', () {
    blocTest<ImportCubit, ImportState>(
      'returns to the sources',
      build: () =>
          build(gallery: FakeGalleryPicker(failure: const Failure.import())),
      act: (cubit) async {
        await cubit.fromGallery();
        cubit.dismissError();
      },
      skip: 2,
      expect: () => [
        isA<ImportState>()
            .having((s) => s.status, 'status', ImportStatus.idle)
            .having((s) => s.failure, 'failure', isNull),
      ],
    );
  });
}
