/// Tests the viewer rules, use cases and Cubit.
library;

import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/document_file_resolver.dart';
import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/features/document_viewer/application/usecases/viewer_usecases.dart';
import 'package:doc_scanly/features/document_viewer/domain/repositories/pdf_renderer.dart';
import 'package:doc_scanly/features/document_viewer/infrastructure/repositories/pdfrx_renderer.dart';
import 'package:doc_scanly/features/document_viewer/presentation/cubit/viewer_cubit.dart';
import 'package:doc_scanly/features/document_viewer/presentation/cubit/viewer_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'viewer_test_support.dart';

void main() {
  group('page navigation rules', () {
    test('clamps a page beyond the end to the last page', () {
      // What the user was reaching for; rejecting would leave them where they
      // started with nothing to show for it.
      expect(ViewerRules.clampPage(99, pageCount: 12), 12);
    });

    test('clamps a page below one to the first', () {
      expect(ViewerRules.clampPage(0, pageCount: 12), 1);
      expect(ViewerRules.clampPage(-5, pageCount: 12), 1);
    });

    test('leaves a valid page alone', () {
      expect(ViewerRules.clampPage(7, pageCount: 12), 7);
    });

    test('an empty document clamps to one rather than to zero', () {
      // Page numbers the user sees count from one, and a zeroth page has no
      // meaning to show them.
      expect(ViewerRules.clampPage(3, pageCount: 0), 1);
    });

    test('validity follows the same one-based range', () {
      expect(ViewerRules.isValidPage(1, pageCount: 3), isTrue);
      expect(ViewerRules.isValidPage(3, pageCount: 3), isTrue);
      expect(ViewerRules.isValidPage(0, pageCount: 3), isFalse);
      expect(ViewerRules.isValidPage(4, pageCount: 3), isFalse);
      expect(ViewerRules.isValidPage(1, pageCount: 0), isFalse);
    });

    test('parses a typed page number, tolerating whitespace', () {
      expect(ViewerRules.parsePage(' 7 '), 7);
    });

    test('rejects an entry that is not a number', () {
      // Returning null rather than a guess is what lets the field do nothing
      // visible instead of jumping somewhere arbitrary.
      expect(ViewerRules.parsePage('seven'), isNull);
      expect(ViewerRules.parsePage(''), isNull);
      expect(ViewerRules.parsePage('  '), isNull);
      expect(ViewerRules.parsePage('3.5'), isNull);
    });

    test('the indicator names the page and the total', () {
      expect(ViewerRules.pageIndicatorLabel(3, 12), '3 of 12');
    });
  });

  group('zoom rules', () {
    test('a document opens unzoomed', () {
      expect(ViewerRules.defaultZoom, 1.0);
    });

    test('zoom is bounded at both ends', () {
      expect(ViewerRules.clampZoom(99), ViewerRules.maxZoom);
      expect(ViewerRules.clampZoom(0.01), ViewerRules.minZoom);
      expect(ViewerRules.clampZoom(2), 2);
    });

    test('the range allows both zooming out and well in', () {
      expect(ViewerRules.minZoom, lessThan(ViewerRules.defaultZoom));
      expect(ViewerRules.maxZoom, greaterThan(ViewerRules.defaultZoom));
    });

    test('a double tap on an unzoomed page zooms in', () {
      expect(
        ViewerRules.toggleZoom(ViewerRules.defaultZoom),
        ViewerRules.doubleTapZoom,
      );
    });

    test('a double tap on a zoomed page resets', () {
      // "Put it back" is the gesture's established meaning everywhere else.
      expect(
        ViewerRules.toggleZoom(ViewerRules.doubleTapZoom),
        ViewerRules.defaultZoom,
      );
      expect(ViewerRules.toggleZoom(ViewerRules.maxZoom), 1.0);
    });
  });

  group('OpenDocumentForViewing', () {
    test('opens an unprotected document', () async {
      final harness = ViewerHarness();

      final result = await harness.open(const DocumentId('doc-1'));

      expect((result as Success<ViewableDocument>).value.pageCount, 3);
      expect(result.value.isProtected, isFalse);
    });

    test('reports a missing document rather than crashing', () async {
      final harness = ViewerHarness(documentFound: false);

      final result = await harness.open(const DocumentId('missing'));

      expect(
        (result as Failed<ViewableDocument>).failure,
        isA<NotFoundFailure>(),
      );
    });

    test('reports a corrupt file as such', () async {
      final harness = ViewerHarness(
        renderer: FakePdfRenderer(failure: const Failure.corruptFile()),
      );

      final result = await harness.open(const DocumentId('doc-1'));

      expect(
        (result as Failed<ViewableDocument>).failure,
        isA<CorruptFileFailure>(),
      );
    });

    test('propagates a readable-file resolution failure', () async {
      final harness = ViewerHarness();
      final result = await OpenDocumentForViewing(
        harness.documents,
        harness.renderer,
        harness.secrets,
        const _FailingDocumentFileResolver(),
      )(const DocumentId('doc-1'));

      expect(
        (result as Failed<ViewableDocument>).failure,
        isA<StorageFailure>(),
      );
    });

    test('a protected document with no stored password needs one', () async {
      final harness = ViewerHarness(
        renderer: FakePdfRenderer(requiredPassword: 'secret'),
      );

      final result = await harness.open(const DocumentId('doc-1'));

      expect((result as Failed<ViewableDocument>).failure, isA<AuthFailure>());
    });

    test(
      'a stored password never bypasses the protected document prompt',
      () async {
        final harness = ViewerHarness(
          renderer: FakePdfRenderer(requiredPassword: 'secret'),
        );
        await harness.secrets.write(
          SecureStorageKeys.pdfPassword('doc-1'),
          'secret',
        );

        final result = await harness.open(const DocumentId('doc-1'));

        expect(
          (result as Failed<ViewableDocument>).failure,
          isA<AuthFailure>(),
        );
      },
    );

    test(
      'an explicitly saved password automatically opens next time',
      () async {
        final harness = ViewerHarness(
          renderer: FakePdfRenderer(requiredPassword: 'secret'),
        );
        harness.documents.document = harness.documents.document!.copyWith(
          isProtected: true,
        );
        await harness.secrets.write(
          SecureStorageKeys.pdfPassword('doc-1'),
          'secret',
        );
        await harness.secrets.write(
          SecureStorageKeys.pdfPasswordRemembered('doc-1'),
          'true',
        );

        final result = await harness.open(const DocumentId('doc-1'));

        expect(result, isA<Success<ViewableDocument>>());
        expect(result.valueOrNull!.passwordRemembered, isTrue);
      },
    );

    test('a typed password takes precedence over a stored one', () async {
      // A user retyping a password is correcting something.
      final harness = ViewerHarness(
        renderer: FakePdfRenderer(requiredPassword: 'new'),
      );
      await harness.secrets.write(
        SecureStorageKeys.pdfPassword('doc-1'),
        'stale',
      );

      final result = await harness.open(
        const DocumentId('doc-1'),
        password: 'new',
      );

      expect(result, isA<Success<ViewableDocument>>());
    });

    test('an unreadable secure store prompts rather than failing', () async {
      // Being asked for a password is recoverable; being unable to open your
      // own document is not.
      final harness = ViewerHarness(
        renderer: FakePdfRenderer(requiredPassword: 'secret'),
        secretsFailure: const Failure.secureStorageUnavailable(),
      );

      final result = await harness.open(const DocumentId('doc-1'));

      expect((result as Failed<ViewableDocument>).failure, isA<AuthFailure>());
    });

    test('the page count comes from the file, not the record', () async {
      // The two can disagree after an edit, and the file is the truth about
      // what will be rendered.
      final harness = ViewerHarness(renderer: FakePdfRenderer(pageCount: 9));

      final result = await harness.open(const DocumentId('doc-1'));

      expect((result as Success<ViewableDocument>).value.pageCount, 9);
      expect(result.value.document.pageCount, 3);
    });
  });

  group('RememberDocumentPassword', () {
    test('writes only to secure storage', () async {
      final harness = ViewerHarness();

      await RememberDocumentPassword(harness.secrets)(
        const DocumentId('doc-1'),
        'secret',
      );

      expect(
        (await harness.secrets.read(
          SecureStorageKeys.pdfPassword('doc-1'),
        )).valueOrNull,
        'secret',
      );
      // Nothing reached preferences: the store the use case is given is the
      // only thing it can write to, and it is a secure one.
      expect(harness.preferences.values, isEmpty);
    });
  });

  group('ViewerCubit', () {
    late ViewerHarness harness;

    setUp(() => harness = ViewerHarness());

    test('leaving while the document is opening does not throw', () async {
      final cubit = harness.cubit();

      final opening = cubit.load();
      await cubit.close();

      await expectLater(opening, completes);
    });

    blocTest<ViewerCubit, ViewerState>(
      'loads and becomes ready',
      build: () => harness.cubit(),
      act: (cubit) => cubit.load(),
      verify: (cubit) {
        expect(cubit.state.status, ViewerStatus.ready);
        expect(cubit.state.pageCount, 3);
        expect(cubit.state.page, 1);
      },
    );

    blocTest<ViewerCubit, ViewerState>(
      'shows the document title',
      build: () => harness.cubit(),
      act: (cubit) => cubit.load(),
      verify: (cubit) => expect(cubit.state.title, 'Invoice 2026'),
    );

    blocTest<ViewerCubit, ViewerState>(
      'a corrupt file becomes a failure with a message',
      build: () => ViewerHarness(
        renderer: FakePdfRenderer(failure: const Failure.corruptFile()),
      ).cubit(),
      act: (cubit) => cubit.load(),
      verify: (cubit) {
        expect(cubit.state.status, ViewerStatus.failure);
        expect(cubit.state.message, isNotNull);
      },
    );

    blocTest<ViewerCubit, ViewerState>(
      'a protected document becomes locked, not failed',
      build: () => ViewerHarness(
        renderer: FakePdfRenderer(requiredPassword: 'secret'),
      ).cubit(),
      act: (cubit) => cubit.load(),
      verify: (cubit) {
        // The prompt is the normal path for a protected document; an error view
        // would suggest something had gone wrong.
        expect(cubit.state.status, ViewerStatus.locked);
        expect(cubit.state.failure, isNull);
      },
    );

    blocTest<ViewerCubit, ViewerState>(
      'no document content is exposed while locked',
      build: () => ViewerHarness(
        renderer: FakePdfRenderer(requiredPassword: 'secret'),
      ).cubit(),
      act: (cubit) => cubit.load(),
      verify: (cubit) {
        expect(cubit.state.document, isNull);
        expect(cubit.state.pageCount, 0);
      },
    );

    test('the correct password is retained for protected editing', () async {
      final locked = ViewerHarness(
        renderer: FakePdfRenderer(requiredPassword: 'secret'),
      );
      final cubit = locked.cubit();

      await cubit.load();
      await cubit.unlock('secret');

      expect(cubit.state.status, ViewerStatus.ready);
      expect(
        (await locked.secrets.read(
          SecureStorageKeys.pdfPassword('doc-1'),
        )).valueOrNull,
        'secret',
      );

      await cubit.close();
    });

    test('opt-in enables auto-open and forgetting removes it', () async {
      final locked = ViewerHarness(
        renderer: FakePdfRenderer(requiredPassword: 'secret'),
      );
      final cubit = locked.cubit();

      await cubit.load();
      await cubit.unlock('secret', remember: true);
      expect(cubit.state.passwordRemembered, isTrue);
      expect(
        (await locked.secrets.read(
          SecureStorageKeys.pdfPasswordRemembered('doc-1'),
        )).valueOrNull,
        'true',
      );

      await cubit.forgetPassword();
      expect(cubit.state.passwordRemembered, isFalse);
      expect(
        (await locked.secrets.read(
          SecureStorageKeys.pdfPassword('doc-1'),
        )).valueOrNull,
        isNull,
      );
      await cubit.close();
    });

    test('an incorrect password keeps the document locked', () async {
      final locked = ViewerHarness(
        renderer: FakePdfRenderer(requiredPassword: 'secret'),
      );
      final cubit = locked.cubit();

      await cubit.load();
      await cubit.unlock('wrong');

      expect(cubit.state.status, ViewerStatus.locked);
      expect(cubit.state.passwordRejected, isTrue);
      expect(cubit.state.document, isNull);
      // Nothing was remembered, because nothing worked.
      expect(
        (await locked.secrets.read(
          SecureStorageKeys.pdfPassword('doc-1'),
        )).valueOrNull,
        isNull,
      );

      await cubit.close();
    });

    test('a rejection does not survive the next attempt', () async {
      final locked = ViewerHarness(
        renderer: FakePdfRenderer(requiredPassword: 'secret'),
      );
      final cubit = locked.cubit();

      await cubit.load();
      await cubit.unlock('wrong');
      await cubit.unlock('secret');

      expect(cubit.state.passwordRejected, isFalse);

      await cubit.close();
    });

    blocTest<ViewerCubit, ViewerState>(
      'jumping past the end lands on the last page',
      build: () => harness.cubit(),
      act: (cubit) async {
        await cubit.load();
        cubit.goToPage(99);
      },
      verify: (cubit) => expect(cubit.state.page, 3),
    );

    blocTest<ViewerCubit, ViewerState>(
      'jumping below one lands on the first page',
      build: () => harness.cubit(),
      act: (cubit) async {
        await cubit.load();
        cubit.goToPage(0);
      },
      verify: (cubit) => expect(cubit.state.page, 1),
    );

    blocTest<ViewerCubit, ViewerState>(
      'scrolling updates the indicator',
      build: () => harness.cubit(),
      act: (cubit) async {
        await cubit.load();
        cubit.pageChanged(2);
      },
      verify: (cubit) => expect(cubit.state.pageLabel, '2 of 3'),
    );

    blocTest<ViewerCubit, ViewerState>(
      'retrying reopens the document',
      build: () => harness.cubit(),
      act: (cubit) async {
        await cubit.load();
        await cubit.retry();
      },
      verify: (_) => expect(harness.renderer.opened, hasLength(2)),
    );

    test('favourite success updates metadata without moving page', () async {
      final cubit = harness.cubit();
      await cubit.load();
      cubit.goToPage(2);

      await cubit.toggleFavourite();

      expect(cubit.state.document?.isFavourite, isTrue);
      expect(cubit.state.page, 2);
      expect(cubit.state.isFavouriteWorking, isFalse);
      expect(cubit.state.actionFailure, isNull);
      await cubit.close();
    });

    test('favourite failure keeps the persisted value and PDF ready', () async {
      harness.favouriteFailure = const Failure.storage();
      final cubit = harness.cubit();
      await cubit.load();

      await cubit.toggleFavourite();

      expect(cubit.state.document?.isFavourite, isFalse);
      expect(cubit.state.status, ViewerStatus.ready);
      expect(cubit.state.actionFailure, isA<StorageFailure>());
      await cubit.close();
    });

    test('metadata refresh changes title and preserves open state', () async {
      final cubit = harness.cubit();
      await cubit.load();
      cubit.goToPage(3);
      final filePath = cubit.state.filePath;
      harness.documents.document = harness.documents.document!.copyWith(
        title: 'Renamed invoice',
        isFavourite: true,
      );

      await cubit.refreshMetadata();

      expect(cubit.state.title, 'Renamed invoice');
      expect(cubit.state.document?.isFavourite, isTrue);
      expect(cubit.state.page, 3);
      expect(cubit.state.filePath, filePath);
      expect(harness.renderer.opened, hasLength(1));
      await cubit.close();
    });

    test('missing metadata marks Viewer unavailable', () async {
      final cubit = harness.cubit();
      await cubit.load();
      harness.documents.document = null;

      await cubit.refreshMetadata();

      expect(cubit.state.isUnavailable, isTrue);
      expect(cubit.state.status, ViewerStatus.ready);
      await cubit.close();
    });

    test('transient metadata failure leaves the PDF readable', () async {
      final cubit = harness.cubit();
      await cubit.load();
      cubit.goToPage(2);
      harness.documents.failure = const Failure.storage();

      await cubit.refreshMetadata();

      expect(cubit.state.isUnavailable, isFalse);
      expect(cubit.state.status, ViewerStatus.ready);
      expect(cubit.state.page, 2);
      expect(cubit.state.actionFailure, isA<StorageFailure>());
      await cubit.close();
    });
  });

  group('releasing the file the viewer read', () {
    late RecordingDocumentFileResolver files;

    setUp(() => files = RecordingDocumentFileResolver());

    test('closing the viewer gives the file back', () async {
      // The regression: nothing ever released it, so on Android every
      // document opened left a full copy of itself in the cache.
      final cubit = ViewerHarness(files: files).cubit();
      await cubit.load();
      expect(files.released, isEmpty);

      await cubit.close();

      expect(files.released, ['doc-1.pdf']);
    });

    test('nothing is given back while the document is on screen', () async {
      final cubit = ViewerHarness(files: files).cubit();
      addTearDown(cubit.close);

      await cubit.load();
      cubit.goToPage(2);
      await cubit.toggleFavourite();
      await cubit.refreshMetadata();

      expect(files.released, isEmpty);
    });

    test(
      'a document renamed while open is released as it was opened',
      () async {
        // The file was resolved under the old address. The state now carries
        // the new one, and releasing by that would miss the copy.
        final harness = ViewerHarness(files: files);
        final cubit = harness.cubit();
        await cubit.load();
        harness.documents.document = harness.documents.document!.copyWith(
          libraryPath: LibraryPath.parse('Work/renamed.pdf'),
        );
        await cubit.refreshMetadata();

        await cubit.close();

        expect(files.released, ['doc-1.pdf']);
      },
    );

    test('leaving while it is still opening gives the file back', () async {
      // Close runs first and finds nothing to release; the file arrives
      // afterwards, for a viewer that is no longer there to show it.
      final opened = Completer<void>();
      files.gate = opened.future;
      final cubit = ViewerHarness(files: files).cubit();

      final loading = cubit.load();
      await cubit.close();
      expect(files.released, isEmpty);

      opened.complete();
      await loading;

      expect(files.resolved, ['doc-1.pdf']);
      expect(files.released, ['doc-1.pdf']);
    });

    test('a viewer that never opened anything releases nothing', () async {
      final cubit = ViewerHarness(files: files, documentFound: false).cubit();
      await cubit.load();

      await cubit.close();

      expect(files.released, isEmpty);
    });

    test(
      'a wrong password gives back the file each attempt resolved',
      () async {
        final cubit = ViewerHarness(
          files: files,
          renderer: FakePdfRenderer(requiredPassword: 'hunter2'),
        ).cubit();

        await cubit.load();
        await cubit.unlock('wrong');

        // Two attempts, two copies resolved, neither of them shown.
        expect(cubit.state.status, ViewerStatus.locked);
        expect(files.released, ['doc-1.pdf', 'doc-1.pdf']);

        await cubit.unlock('hunter2');
        expect(cubit.state.status, ViewerStatus.ready);
        expect(files.released, hasLength(2));

        await cubit.close();
        expect(files.released, hasLength(3));
      },
    );

    test('a file that will not open is given back', () async {
      final harness = ViewerHarness(
        files: files,
        renderer: FakePdfRenderer(failure: const Failure.corruptFile()),
      );

      await harness.open(const DocumentId('doc-1'));

      expect(files.released, ['doc-1.pdf']);
    });
  });

  group('OpenedDocument', () {
    test('equal descriptions compare equal', () {
      expect(
        const OpenedDocument(pageCount: 3, isProtected: false),
        const OpenedDocument(pageCount: 3, isProtected: false),
      );
    });

    test('descriptions differing in protection do not', () {
      expect(
        const OpenedDocument(pageCount: 3, isProtected: false),
        isNot(const OpenedDocument(pageCount: 3, isProtected: true)),
      );
    });
  });

  group('the viewer makes no network call', () {
    test('opening depends only on the injected renderer and store', () async {
      // Asserted structurally: `OpenDocumentForViewing` depends on a document
      // reader, a renderer and a secure store, all substituted here by
      // in-memory fakes. None has a client to make a request with.
      final harness = ViewerHarness();

      await harness.open(const DocumentId('doc-1'));

      expect(harness.renderer.opened, hasLength(1));
    });
  });
}

class _FailingDocumentFileResolver implements DocumentFileResolver {
  const _FailingDocumentFileResolver();

  @override
  Future<Result<String>> pathFor(Document document) async =>
      const Result<String>.failure(Failure.storage());

  @override
  Future<Result<void>> release(Document document) async =>
      const Result<void>.success(null);
}

/// A document fixture, so the harness and the tests agree on what is stored.
Document viewerDocument() => Document(
  id: const DocumentId('doc-1'),
  title: 'Invoice 2026',
  createdAt: DateTime.utc(2026, 3, 14),
  updatedAt: DateTime.utc(2026, 3, 14),
  pageCount: 3,
  sizeInBytes: 40960,
  libraryPath: LibraryPath.parse('doc-1.pdf'),
);
