import 'package:doc_scanly/core/contracts/document_page_access.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/document_page_handle.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/previews/fixtures/fixtures.dart';
import 'package:doc_scanly/core/storage/public_storage/document_file_resolver.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_thumbnails.dart';
import 'package:doc_scanly/features/document_library/domain/repositories/library_repositories.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  late _ThumbnailCache cache;
  late _DocumentFiles files;
  late LoadDocumentPageThumbnail load;

  setUp(() {
    cache = _ThumbnailCache();
    files = _DocumentFiles();
    load = LoadDocumentPageThumbnail(cache, files);
  });

  test('refuses to derive content from a protected document', () async {
    final protected = sampleDocument.copyWith(isProtected: true);

    final result = await load(protected, 3);

    expect(result.failureOrNull, isA<AuthFailure>());
    expect(cache.document, isNull);
    expect(files.released, isEmpty);
  });

  test('does not pass a secret for an unprotected document', () async {
    await load(sampleDocument, 1);

    expect(cache.password, isNull);
  });

  test('releases a materialised file when rendering fails', () async {
    cache.failure = const Failure.pdf(debugDetail: 'bad page');

    final result = await load(sampleDocument, 1);

    expect(result.failureOrNull, cache.failure);
    expect(files.released, [sampleDocument.id]);
  });

  test('returns resolution failure without asking the cache', () async {
    files.failure = const Failure.notFound();

    final result = await load(sampleDocument, 1);

    expect(result.failureOrNull, files.failure);
    expect(cache.document, isNull);
    expect(files.released, isEmpty);
  });

  group('cache-first reuse', () {
    test('a cache hit never resolves, renders or releases the PDF', () async {
      cache.cached = '/thumbs/doc/1.jpg';

      final result = await load(sampleDocument, 1);

      expect(result.valueOrNull, '/thumbs/doc/1.jpg');
      expect(files.resolved, isEmpty);
      expect(files.released, isEmpty);
      expect(cache.document, isNull);
    });

    test('a cache miss resolves and releases exactly once', () async {
      final result = await load(sampleDocument, 1);

      expect(result.valueOrNull, '/cache/page.png');
      expect(files.resolved, [sampleDocument.id]);
      expect(files.released, [sampleDocument.id]);
    });

    test('peek returns the cached path without any I/O', () {
      cache.cached = '/thumbs/doc/1.jpg';

      expect(load.peek(sampleDocument, 1), '/thumbs/doc/1.jpg');
      expect(files.resolved, isEmpty);
    });

    test('peek never returns a path for a protected document', () {
      cache.cached = '/thumbs/doc/1.jpg';

      expect(load.peek(sampleDocument.copyWith(isProtected: true), 1), isNull);
    });

    test('peek is null on a miss', () {
      expect(load.peek(sampleDocument, 1), isNull);
    });
  });

  group('SweepStaleThumbnails', () {
    test('sweeps active and archived documents', () async {
      final archived = sampleDocument.copyWith(
        id: const DocumentId('archived'),
        isArchived: true,
      );
      final documents = FakeDocumentRepository([sampleDocument, archived]);

      final failures = await SweepStaleThumbnails(documents, cache)();

      expect(failures, 0);
      expect(cache.swept, unorderedEquals([sampleDocument.id, archived.id]));
    });

    test('sweeps against the revision saved after the listing', () async {
      final edited = sampleDocument.copyWith(
        contentModifiedAt: DateTime.utc(2030),
      );
      final documents = _StaleListing([sampleDocument])
        ..documents[sampleDocument.id] = edited;

      await SweepStaleThumbnails(documents, cache)();

      expect(cache.sweptRevisions, [edited.contentRevisionInstant]);
    });

    test('skips a document that vanished after the listing', () async {
      final documents = _StaleListing([sampleDocument]);

      final failures = await SweepStaleThumbnails(documents, cache)();

      expect(failures, 0);
      expect(cache.swept, isEmpty);
    });
  });

  group('unified page preview', () {
    final handle = DocumentPageHandle(
      id: const PageId('page-1'),
      documentId: sampleDocument.id,
      pageNumber: 1,
      source: const DocumentPageSource.pdfPage(),
    );

    test(
      'maps every materialized page lifetime to its readable path',
      () async {
        for (final value in <MaterializedDocumentPage>[
          const MaterializedDocumentPage.authoritative(path: '/scan.jpg'),
          const MaterializedDocumentPage.cached(path: '/cache/page.png'),
          const MaterializedDocumentPage.temporary(path: '/tmp/page.png'),
        ]) {
          final pages = _PageAccess(value: value);

          final result = await LoadDocumentPagePreview(pages)(
            sampleDocument,
            handle,
          );

          expect(result.valueOrNull, value.path);
          expect(pages.purpose, DocumentPageRenderPurpose.thumbnail);
        }
      },
    );

    test('preserves a typed materialization failure', () async {
      final pages = _PageAccess(failure: const Failure.corruptFile());

      final result = await LoadDocumentPagePreview(pages)(
        sampleDocument,
        handle,
      );

      expect(result.failureOrNull, const Failure.corruptFile());
    });
  });
}

class _PageAccess implements DocumentPageAccessRepository {
  _PageAccess({this.value, this.failure});

  final MaterializedDocumentPage? value;
  final Failure? failure;
  DocumentPageRenderPurpose? purpose;

  @override
  Future<Result<MaterializedDocumentPage>> materialize(
    Document document,
    DocumentPageHandle page,
    DocumentPageRenderPurpose purpose,
  ) async {
    this.purpose = purpose;
    return failure == null
        ? Result<MaterializedDocumentPage>.success(value!)
        : Result<MaterializedDocumentPage>.failure(failure!);
  }

  @override
  Future<Result<List<DocumentPageHandle>>> pagesOf(Document document) async =>
      const Result<List<DocumentPageHandle>>.success([]);
  @override
  Future<Result<void>> release(MaterializedDocumentPage page) async =>
      const Result<void>.success(null);
}

class _ThumbnailCache implements DocumentThumbnailCache {
  String? cached;
  Document? document;
  String? filePath;
  int? pageNumber;
  String? password;
  Failure? failure;

  @override
  Future<Result<String>> thumbnailFor(
    Document document, {
    required String filePath,
    required int pageNumber,
    String? password,
  }) async {
    this.document = document;
    this.filePath = filePath;
    this.pageNumber = pageNumber;
    this.password = password;
    return failure == null
        ? const Result<String>.success('/cache/page.png')
        : Result<String>.failure(failure!);
  }

  @override
  String? cachedPathFor(Document document, {int pageNumber = 1}) => cached;

  final List<DocumentId> swept = [];

  /// The revisions each sweep was measured against, in order.
  final List<DateTime> sweptRevisions = [];

  @override
  Future<int> sweepStale(Iterable<Document> documents) async {
    swept.addAll(documents.map((document) => document.id));
    sweptRevisions.addAll(
      documents.map((document) => document.contentRevisionInstant),
    );
    return 0;
  }

  @override
  Future<Result<void>> evict(DocumentId id) async =>
      const Result<void>.success(null);
}

class _DocumentFiles implements DocumentFileResolver {
  Failure? failure;
  final List<DocumentId> released = [];
  final List<DocumentId> resolved = [];

  @override
  Future<Result<String>> pathFor(Document document) async {
    resolved.add(document.id);
    return _result();
  }

  Result<String> _result() => failure == null
      ? const Result<String>.success('/materialised/document.pdf')
      : Result<String>.failure(failure!);

  @override
  Future<Result<void>> release(Document document) async {
    released.add(document.id);
    return const Result<void>.success(null);
  }
}

/// A repository whose listing is a snapshot taken before later saves.
class _StaleListing extends FakeDocumentRepository {
  _StaleListing(this._snapshot);

  final List<Document> _snapshot;

  @override
  Future<Result<List<Document>>> query({
    DocumentFilter filter = DocumentFilter.all,
    DocumentSort sort = DocumentSort.modifiedDescending,
    FolderId? folderId,
    int? limit,
    int offset = 0,
  }) async => Result<List<Document>>.success(
    filter == DocumentFilter.all ? _snapshot : const [],
  );
}
