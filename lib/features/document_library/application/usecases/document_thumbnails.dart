/// Loads disposable page previews from an authoritative library PDF.
library;

import 'package:doc_scanly/core/contracts/document_page_access.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/document_page_handle.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/document_file_resolver.dart';
import 'package:doc_scanly/features/document_library/domain/repositories/library_repositories.dart';

/// Resolves, renders and releases one thumbnail-sized document page.
///
/// Keeping this orchestration in a use case prevents widgets from learning
/// device paths or reading secure storage. A failed release is deliberately
/// non-fatal: the platform cache can reclaim an orphaned materialised copy.
///
/// The business rule it enforces: a thumbnail already rendered from the
/// document's current content is reused as is. The PDF is resolved — which on
/// Android copies it out of MediaStore and on iCloud may download it — only
/// when no current thumbnail exists.
class LoadDocumentPageThumbnail {
  /// Creates the use case from explicit storage boundaries.
  const LoadDocumentPageThumbnail(this._cache, this._files);

  final DocumentThumbnailCache _cache;
  final DocumentFileResolver _files;

  /// Returns a current cached thumbnail path for [pageNumber], or null.
  ///
  /// Synchronous and never renders, so a widget can show a known preview on
  /// its first frame instead of a loading indicator. Always null for a
  /// protected [document], whose previews are not shown in lists.
  String? peek(Document document, int pageNumber) {
    if (document.isProtected) return null;
    return _cache.cachedPathFor(document, pageNumber: pageNumber);
  }

  /// Returns a private derived thumbnail path for [pageNumber].
  ///
  /// Fails with `Failure.auth` for a protected [document], and with the
  /// resolver's or renderer's failure (for example `Failure.notFound` or
  /// `Failure.pdf`) when no thumbnail is cached and none can be rendered.
  Future<Result<String>> call(Document document, int pageNumber) async {
    if (document.isProtected) {
      return const Result<String>.failure(Failure.auth());
    }
    // Checked before resolving the file: resolution is the expensive part
    // (a MediaStore copy or an iCloud download), and a hit needs no bytes.
    final cached = _cache.cachedPathFor(document, pageNumber: pageNumber);
    if (cached != null) return Result<String>.success(cached);

    final resolved = await _files.pathFor(document);
    if (resolved case Failed(:final failure)) {
      return Result<String>.failure(failure);
    }

    try {
      return await _cache.thumbnailFor(
        document,
        filePath: resolved.valueOrNull!,
        pageNumber: pageNumber,
      );
    } finally {
      // Android materialises MediaStore content into cache for native PDFium.
      // Release on every success/failure path; cleanup failure does not hide a
      // successfully rendered preview or replace the rendering failure.
      await _files.release(document);
    }
  }
}

/// Reclaims thumbnails rendered from content the library no longer holds.
///
/// Enforces the rule that only the current revision of a document's preview
/// is kept: older revisions — after an edit, or written by an earlier build's
/// fingerprint format — are never displayed again, so they are only wasted
/// space. Runs in the background once per library load.
class SweepStaleThumbnails {
  /// Creates the use case over the index and the thumbnail cache.
  const SweepStaleThumbnails(this._documents, this._cache);

  final DocumentRepository _documents;
  final DocumentThumbnailCache _cache;

  /// Sweeps every active and archived document.
  ///
  /// Trashed documents are left to purge, which removes their whole derived
  /// directory. Returns the number of documents whose sweep failed, or `-1`
  /// when the index itself could not be read. Never throws.
  Future<int> call() async {
    var failures = 0;
    for (final filter in const [DocumentFilter.all, DocumentFilter.archived]) {
      final indexed = await _documents.query(filter: filter);
      final documents = indexed.valueOrNull;
      if (documents == null) return -1;
      for (final listed in documents) {
        // Re-read just before deleting: an edit saved after the query would
        // otherwise make its freshly rendered thumbnail look stale against
        // the listing's older revision, and the sweep would remove it.
        final current = await _documents.findById(listed.id);
        final document = current.valueOrNull;
        if (document == null) {
          // Gone or unreadable since the listing; purge or the next sweep
          // handles it, and deleting against the old revision is never safe.
          continue;
        }
        failures += await _cache.sweepStale([document]);
      }
    }
    return failures;
  }
}

/// Materialises one unified page as a private thumbnail-sized image.
class LoadDocumentPagePreview {
  /// Creates the use case over shared [pages].
  const LoadDocumentPagePreview(this.pages);

  /// Unified scanned/PDF-backed page access.
  final DocumentPageAccessRepository pages;

  /// Returns a readable preview path for [page] of [document].
  Future<Result<String>> call(
    Document document,
    DocumentPageHandle page,
  ) async {
    final result = await pages.materialize(
      document,
      page,
      DocumentPageRenderPurpose.thumbnail,
    );
    return result.map(
      (materialized) => materialized.when(
        authoritative: (path) => path,
        cached: (path) => path,
        temporary: (path) => path,
      ),
    );
  }
}
