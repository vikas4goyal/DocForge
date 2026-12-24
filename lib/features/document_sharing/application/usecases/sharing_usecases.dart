/// Use cases for sharing, printing and exporting a document.
///
/// The rule these all obey: the file of record is never handed out or moved.
/// A PDF share attaches a *copy* named after the document, an image share
/// renders *copies* into a staging directory, and an export writes a *copy* to
/// the chosen destination. Nothing here mutates the document.
///
/// The password of a protected document is never read by any of these. A
/// protected PDF is protected in the bytes on disk, so sharing the file shares
/// the protection and nothing else — which is exactly what the spec requires,
/// and it is achieved by not going near secure storage rather than by
/// remembering to strip something.
library;

import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/isolates/background_worker.dart';
import 'package:doc_scanly/core/isolates/cancellation.dart';
import 'package:doc_scanly/core/storage/public_storage/document_file_resolver.dart';
import 'package:doc_scanly/features/document_sharing/domain/document_export_result.dart';
import 'package:doc_scanly/features/document_sharing/domain/repositories/share_repository.dart';
import 'package:doc_scanly/features/document_sharing/domain/share_content.dart';

/// Decides where content staged for sharing is written.
///
/// Injected because a use case may not perform an ambient path lookup, and
/// because a test needs the staging directory to be a temporary one it can
/// delete afterwards.
typedef ShareStagingDirectory = Directory Function();

/// Something that happened while content was being prepared.
sealed class SharePreparationEvent {
  const SharePreparationEvent();
}

/// Progress towards having everything ready.
class SharePreparationProgress extends SharePreparationEvent {
  /// Creates a progress event.
  const SharePreparationProgress(this.progress);

  /// How far preparation has got.
  final Progress progress;
}

/// Preparation finished and the content is ready to hand over.
class SharePreparationReady extends SharePreparationEvent {
  /// Creates a ready event carrying [payload].
  const SharePreparationReady(this.payload);

  /// What is ready to be shared.
  final SharePayload payload;
}

/// Preparation failed.
class SharePreparationFailed extends SharePreparationEvent {
  /// Creates a failure event.
  const SharePreparationFailed(this.failure);

  /// Why preparation could not finish.
  final Failure failure;
}

/// Shares a document's stored PDF.
///
/// The bytes are never touched: what is shared is the stored file or a plain
/// copy of it, which is both the fastest path and the one that cannot
/// accidentally strip protection.
class ShareDocumentPdf {
  /// Creates the use case.
  ///
  /// [_staging] is where a copy named after the document is put before it is
  /// shared. Without it the resolved file is shared under whatever name it
  /// happens to have on disk.
  const ShareDocumentPdf(
    this._documents,
    this._share,
    this._files, [
    this._staging,
  ]);

  final DocumentReader _documents;
  final ShareRepository _share;
  final DocumentFileResolver _files;
  final ShareStagingDirectory? _staging;

  /// Shares the PDF of [documentId].
  Future<Result<void>> call(DocumentId documentId) async {
    final found = await _documents.findById(documentId);

    if (found case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }

    final document = found.valueOrNull!;

    // Resolved rather than read off the record: the file lives in the user's
    // own folder now, so "missing" is an ordinary outcome — they can delete it
    // from the file browser while the app is open.
    final resolved = await _files.pathFor(document);
    if (resolved case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }

    final resolvedPath = resolved.valueOrNull!;
    final sharedPath = await _named(resolvedPath, document);
    // Once a copy of its own is being shared, the resolved file is no longer
    // needed, and holding it would keep a second full copy of the document in
    // the cache until something else pushed it out.
    if (sharedPath != resolvedPath) await _files.release(document);

    return _share.share(
      SharePayload(
        filePaths: [sharedPath],
        subject: ShareRules.subjectFor(document),
      ),
    );
  }

  /// Returns a path to the PDF at [resolvedPath] whose file name is the
  /// document's title.
  ///
  /// The receiving application shows, and usually saves, the attachment under
  /// its file name. On Android the resolved path is a cache copy named for our
  /// own bookkeeping, so "Tax return 2025" used to arrive as a string of
  /// digits. A copy is the only way to change that without renaming a file
  /// something else may be reading.
  ///
  /// The copy is left in the staging directory afterwards. The share sheet
  /// reports when the hand-over is accepted, not when the receiver has
  /// finished reading, so deleting it here could pull the file out from under
  /// the receiving application.
  Future<String> _named(String resolvedPath, Document document) async {
    final staging = _staging;
    if (staging == null) return resolvedPath;

    final name = ShareRules.pdfFileName(document.title);
    final source = File(resolvedPath);
    // Already right, which is the usual case on iOS: nothing to gain from a
    // second copy of a file that may be hundreds of megabytes.
    if (source.uri.pathSegments.last == name) return resolvedPath;

    File? partial;
    try {
      // Asked for in here: the folder is created on demand, and one that
      // cannot be made is one more reason the copy cannot.
      final target = File('${staging().path}/$name');
      partial = File('${target.path}.partial');
      // Copied under another name and then renamed, so a receiver still
      // reading an earlier share of the same document keeps the complete file
      // it opened instead of watching it being rewritten.
      await source.copy(partial.path);
      await partial.rename(target.path);
      return target.path;
    } on FileSystemException {
      // The name is a courtesy and the share is the point. A title too long
      // for a file name, no room for a second copy, or nowhere to put one
      // must not turn "share" into an error when the file itself is right
      // there.
      try {
        if (partial != null && partial.existsSync()) partial.deleteSync();
      } on FileSystemException {
        // In the cache, which the operating system reclaims anyway.
      }
      return resolvedPath;
    }
  }
}

/// Renders selected pages as images and shares them.
///
/// A stream rather than a future because a long document has to report progress
/// and be cancellable, which the performance requirement states explicitly.
class SharePageImages {
  /// Creates the use case.
  ///
  /// [_job] is passed in rather than imported: the renderer lives in
  /// infrastructure, and the application layer may not depend on it
  /// (`design.md` §2). The composition root supplies the real one; a test
  /// supplies a job that fails on demand.
  const SharePageImages(
    this._documents,
    this._share,
    this._worker,
    this._staging,
    this._job, [
    this._pageAccess,
  ]);

  final DocumentReader _documents;
  final ShareRepository _share;
  final BackgroundWorker _worker;
  final ShareStagingDirectory _staging;
  final IsolateJob<SharePageRequest, String> _job;
  final DocumentPageAccessRepository? _pageAccess;

  /// Prepares and shares the pages of [documentId] identified by [pageIds].
  ///
  /// An empty [pageIds] means every page. Emits progress per page, then either
  /// [SharePreparationReady] once the share sheet has been handed the images,
  /// or [SharePreparationFailed].
  Stream<SharePreparationEvent> call(
    DocumentId documentId, {
    List<PageId> pageIds = const [],
    CancellationToken? token,
  }) async* {
    final found = await _documents.findById(documentId);
    if (found case Failed(:final failure)) {
      yield SharePreparationFailed(failure);
      return;
    }
    final document = found.valueOrNull!;

    final pageAccess = _pageAccess;
    if (pageAccess != null) {
      final handles = await pageAccess.pagesOf(document);
      if (handles case Failed(:final failure)) {
        yield SharePreparationFailed(failure);
        return;
      }
      final available = handles.valueOrNull!;
      // Stored scan rows retain rotation/enhancement metadata in the existing
      // worker path. PDF-only imports have no such rows and materialise through
      // the shared page contract instead.
      if (available.any((page) => page.source is PdfDocumentPageSource)) {
        yield* _sharePdfBackedPages(
          document,
          available,
          pageIds: pageIds,
          token: token,
          access: pageAccess,
        );
        return;
      }
    }

    final loaded = await _documents.pagesOf(documentId);
    if (loaded case Failed(:final failure)) {
      yield SharePreparationFailed(failure);
      return;
    }

    final selected = pageIds.isEmpty
        ? loaded.valueOrNull!
        : [
            for (final page in loaded.valueOrNull!)
              if (pageIds.contains(page.id)) page,
          ];

    if (selected.isEmpty) {
      yield const SharePreparationFailed(
        Failure.notFound(debugDetail: 'no pages selected'),
      );
      return;
    }

    // Sorted here rather than trusted from the caller: the selection arrives in
    // tap order, and the spec requires page order.
    final ordered = ShareRules.inPageOrder(selected);
    final directory = _staging();

    final requests = [
      for (final page in ordered)
        SharePageRequest(
          page: PageRef(
            id: page.id,
            imagePath: page.imagePath,
            rotation: page.rotation,
            enhancement: page.enhancement,
          ),
          destinationPath:
              '${directory.path}/'
              '${ShareRules.imageFileName(document.title, page.pageNumber)}',
          quality: ShareRules.imageQuality,
        ),
    ];

    final rendered = <String>[];

    await for (final event in _worker.runBatch(_job, requests, token: token)) {
      switch (event) {
        case BatchItemCompleted(:final value, :final progress):
          rendered.add(value);
          yield SharePreparationProgress(progress);
        case BatchItemFailed(:final failure):
          // Every image already written is removed. A partial set handed to the
          // share sheet would look like the document lost pages.
          _discard(rendered);
          yield SharePreparationFailed(failure);
          return;
        case BatchCancelled():
          _discard(rendered);
          yield const SharePreparationFailed(Failure.cancelled());
          return;
      }
    }

    final payload = SharePayload(
      filePaths: rendered,
      subject: ShareRules.subjectFor(document),
    );

    final result = await _share.share(payload);

    yield switch (result) {
      Success() => SharePreparationReady(payload),
      Failed(:final failure) => SharePreparationFailed(failure),
    };
  }

  Stream<SharePreparationEvent> _sharePdfBackedPages(
    Document document,
    List<DocumentPageHandle> pages, {
    required List<PageId> pageIds,
    required CancellationToken? token,
    required DocumentPageAccessRepository access,
  }) async* {
    final selected = pageIds.isEmpty
        ? pages
        : [
            for (final page in pages)
              if (pageIds.contains(page.id)) page,
          ];
    if (selected.isEmpty) {
      yield const SharePreparationFailed(
        Failure.notFound(debugDetail: 'no pages selected'),
      );
      return;
    }
    final ordered = [...selected]
      ..sort((a, b) => a.pageNumber.compareTo(b.pageNumber));
    final materialized = <MaterializedDocumentPage>[];
    Future<void> releasePrepared() async {
      for (final page in materialized) {
        await access.release(page);
      }
    }

    for (var index = 0; index < ordered.length; index++) {
      if (token?.isCancelled ?? false) {
        await releasePrepared();
        yield const SharePreparationFailed(Failure.cancelled());
        return;
      }
      final rendered = await access.materialize(
        document,
        ordered[index],
        DocumentPageRenderPurpose.sharing,
      );
      if (rendered case Failed(:final failure)) {
        await releasePrepared();
        yield SharePreparationFailed(failure);
        return;
      }
      materialized.add(rendered.valueOrNull!);
      yield SharePreparationProgress(
        Progress(completed: index + 1, total: ordered.length),
      );
    }
    final payload = SharePayload(
      filePaths: [for (final page in materialized) page.path],
      subject: ShareRules.subjectFor(document),
    );
    final shared = await _share.share(payload);
    switch (shared) {
      case Success():
        // Platform share APIs report when the handoff is accepted, not when
        // every receiving app has finished reading every attachment. Keep
        // successful renders in cache so multi-page shares cannot race their
        // deletion; the cache directory is OS-reclaimable.
        yield SharePreparationReady(payload);
      case Failed(:final failure):
        await releasePrepared();
        yield SharePreparationFailed(failure);
    }
  }

  /// Removes staged files after a failure or cancellation.
  ///
  /// Best-effort: a staging file that cannot be deleted is in the cache, which
  /// the operating system reclaims anyway, and failing the share over it would
  /// replace a recoverable situation with an error.
  void _discard(List<String> paths) {
    for (final path in paths) {
      final file = File(path);
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } on Object {
          // Deliberately ignored; see above.
        }
      }
    }
  }
}

/// Prints a document through the system print flow.
class PrintDocument {
  /// Creates the use case.
  const PrintDocument(this._documents, this._printer, this._files);

  final DocumentReader _documents;
  final PrintRepository _printer;
  final DocumentFileResolver _files;

  /// Prints [documentId].
  ///
  /// Returns false when the user dismissed the print dialogue, which is a
  /// successful outcome with nothing to say about it.
  Future<Result<bool>> call(DocumentId documentId) async {
    final found = await _documents.findById(documentId);
    if (found case Failed(:final failure)) {
      return Result<bool>.failure(failure);
    }
    final document = found.valueOrNull!;

    final resolved = await _files.pathFor(document);
    if (resolved case Failed(:final failure)) {
      return Result<bool>.failure(failure);
    }

    try {
      return await _printer.printFile(
        resolved.valueOrNull!,
        jobName: ShareRules.sanitise(document.title),
      );
    } finally {
      // The readable copy was taken for this print only. Left held, it stayed
      // in the cache until the app was next started.
      await _files.release(document);
    }
  }
}

/// Exports a document's PDF to a destination the user chooses.
class ExportDocument {
  /// Creates the use case.
  ///
  /// [defaultLocation] returns the user's configured default save location,
  /// or null for "Ask each time". It is read on every export rather than
  /// passed in by each screen: a share surface that forgot to pass it is
  /// exactly how the setting came to do nothing.
  const ExportDocument(
    this._documents,
    this._exporter,
    this._files, {
    this.defaultLocation,
  });

  final DocumentReader _documents;
  final ExportDocumentRepository _exporter;
  final DocumentFileResolver _files;

  /// Returns the configured default save location, or null to ask each time.
  final String? Function()? defaultLocation;

  /// Exports [documentId], asking the user where it should go.
  ///
  /// Returns a platform-owned completed or cancelled result. The exporter owns
  /// the provider write; this use case never treats an opaque provider value as
  /// a local path or creates an application-managed `.partial` sibling.
  ///
  /// The configured default save location, read at the moment of export so a
  /// change in Settings applies without reopening anything, is offered as the
  /// destination picker's starting location. The exporter decides how — and
  /// whether — the platform can honour it.
  Future<Result<DocumentExportResult>> call(DocumentId documentId) async {
    final found = await _documents.findById(documentId);
    if (found case Failed(:final failure)) {
      return Result<DocumentExportResult>.failure(failure);
    }
    final document = found.valueOrNull!;

    final resolved = await _files.pathFor(document);
    if (resolved case Failed(:final failure)) {
      return Result<DocumentExportResult>.failure(failure);
    }
    try {
      return await _exporter.export(
        sourcePath: resolved.valueOrNull!,
        suggestedName: ShareRules.pdfFileName(document.title),
        initialDirectory: defaultLocation?.call(),
      );
    } finally {
      // As for printing: the copy was taken for this export only.
      await _files.release(document);
    }
  }
}
