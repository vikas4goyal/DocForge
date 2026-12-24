/// Use cases for importing content into the library.
///
/// Two shapes, because imported content arrives in two shapes and the specs
/// treat them differently:
///
/// * **Images** become pages of a *new* document and are handed to the review
///   step, so cropping and enhancement can be applied before anything is saved.
/// * **A PDF** is already a document. It is copied into app-private storage and
///   a record is created directly, with the page count read from the file.
///
/// The rule both obey: no document record exists until its file is in place and
/// readable, and nothing partial survives a failure or a cancellation.
library;

import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/contracts/models/scanned_page_bundle.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/isolates/background_worker.dart';
import 'package:doc_scanly/core/isolates/cancellation.dart';
import 'package:doc_scanly/core/storage/public_storage/create_under_free_name.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_import/domain/import_rules.dart';
import 'package:doc_scanly/features/document_import/domain/repositories/import_repository.dart';

/// Decides where imported content is copied to.
///
/// Injected because a use case may not perform an ambient path lookup, and
/// because a test needs a temporary directory it can delete afterwards.
typedef ImportStagingDirectory = Directory Function();

/// Decides where an imported PDF is stored permanently.
typedef ImportedPdfDestination = String Function(DocumentId id);

/// A request to copy one selected file into app-private storage.
///
/// Only paths cross the isolate boundary — never file contents (`design.md`
/// §7).
class CopyImportRequest {
  /// Creates a request to copy [sourcePath] to [destinationPath].
  const CopyImportRequest({
    required this.sourcePath,
    required this.destinationPath,
  });

  /// Where the file is now.
  final String sourcePath;

  /// Where it is to be copied.
  final String destinationPath;
}

/// Something that happened while an import ran.
sealed class ImportEvent {
  const ImportEvent();
}

/// Progress through a batch of files.
class ImportProgressed extends ImportEvent {
  /// Creates a progress event.
  const ImportProgressed(this.progress);

  /// How far the import has got.
  final Progress progress;
}

/// Images were copied and are ready for the review step.
///
/// Not yet a document: the spec requires the user to reach review, where
/// cropping and enhancement can be applied, before anything is saved.
class ImportReadyForReview extends ImportEvent {
  /// Creates a ready event carrying [bundle].
  const ImportReadyForReview(this.bundle);

  /// The pages awaiting review.
  final ScannedPageBundle bundle;
}

/// A PDF was imported and its document record created.
class ImportedDocument extends ImportEvent {
  /// Creates an imported-document event.
  const ImportedDocument(this.document, {this.sourcePath});

  /// The document now in the library.
  final Document document;

  /// The selected file this document was made from.
  ///
  /// Reported so whoever is running a batch knows which of its files are
  /// finished — which is what lets a password retry pick up where the import
  /// stopped instead of starting again.
  final String? sourcePath;
}

/// The imported PDF needs a password before it can be read.
///
/// The import stops here, with this file and everything after it untouched.
/// It is resumed by importing those paths again, with a password for this one.
class ImportNeedsPassword extends ImportEvent {
  /// Creates a password-needed event for the file at [sourcePath].
  const ImportNeedsPassword(this.sourcePath);

  /// The file awaiting a password.
  final String sourcePath;
}

/// Some or all of the import could not be completed.
class ImportFailed extends ImportEvent {
  /// Creates a failure event.
  const ImportFailed(this.failure, {this.sourcePaths = const []});

  /// Why it failed.
  final Failure failure;

  /// The selected files this failure accounts for.
  ///
  /// When this names files, only they were lost and the rest of the batch
  /// carries on. When it is empty the import as a whole stopped: there was
  /// nothing in it that could be imported, or it was cancelled.
  final List<String> sourcePaths;
}

/// Copies selected images into staging and prepares them for review.
class ImportImages {
  /// Creates the use case.
  ///
  /// [_job] is injected rather than imported because the copier lives in
  /// infrastructure and the application layer may not depend on it
  /// (`design.md` §2).
  const ImportImages(this._worker, this._staging, this._ids, this._job);

  final BackgroundWorker _worker;
  final ImportStagingDirectory _staging;
  final IdGenerator _ids;
  final IsolateJob<CopyImportRequest, String> _job;

  /// Copies [paths] and emits a bundle ready for review.
  ///
  /// [source] records where the content came from, which the bundle carries so
  /// the finished document knows it was imported rather than scanned.
  ///
  /// [mimeTypes] says what a path is when its name does not, keyed by path.
  ///
  /// The images succeed or fail together. They are the pages of one document,
  /// and a document quietly missing a page is worse than one the user is told
  /// could not be made.
  Stream<ImportEvent> call(
    List<String> paths, {
    required ImportSource source,
    CancellationToken? token,
    Map<String, String> mimeTypes = const {},
  }) async* {
    final candidates = ImportRules.classify(
      paths,
      mimeTypes: mimeTypes,
    ).where((candidate) => candidate.kind == ImportedFileKind.image).toList();

    if (candidates.isEmpty) {
      yield const ImportFailed(Failure.import(unsupportedType: true));
      return;
    }

    final directory = _staging();
    final requests = <CopyImportRequest>[];
    final ids = <PageId>[];

    for (final candidate in candidates) {
      final id = PageId(_ids.generate());
      ids.add(id);
      requests.add(
        CopyImportRequest(
          sourcePath: candidate.path,
          // The extension is preserved so a decoder downstream can still tell
          // what it is looking at. Taken from the declared type when the name
          // has none of its own, so the staged file never ends in a bare dot.
          destinationPath:
              '${directory.path}/${id.value}.'
              '${ImportRules.importableExtensionOf(candidate.path, mimeType: candidate.mimeType)}',
        ),
      );
    }

    final copied = <String>[];

    await for (final event in _worker.runBatch(_job, requests, token: token)) {
      switch (event) {
        case BatchItemCompleted(:final value, :final progress):
          copied.add(value);
          yield ImportProgressed(progress);
        case BatchItemFailed(:final failure):
          _discard(copied);
          yield ImportFailed(
            failure,
            sourcePaths: [for (final candidate in candidates) candidate.path],
          );
          return;
        case BatchCancelled():
          // No orphaned file survives a cancellation, which the spec requires
          // explicitly.
          _discard(copied);
          yield const ImportFailed(Failure.cancelled());
          return;
      }
    }

    yield ImportReadyForReview(
      ScannedPageBundle(
        pages: [
          for (var index = 0; index < copied.length; index++)
            PageRef(id: ids[index], imagePath: copied[index]),
        ],
        source: source.pageSource,
        // Only a single file's name is a useful title. A batch of twelve photos
        // named after the first one would be misleading.
        suggestedTitle: copied.length == 1
            ? ImportRules.suggestedTitle(candidates.first.path)
            : null,
      ),
    );
  }

  /// Removes copies made before a failure or cancellation.
  void _discard(List<String> paths) {
    for (final path in paths) {
      final file = File(path);
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } on Object {
          // Best-effort: a staging file that cannot be deleted lives in
          // app-private storage and is cleaned up on the next import, and
          // failing the import over it would be worse than leaving it.
        }
      }
    }
  }
}

/// Copies an imported PDF into storage and creates its document record.
class ImportPdf {
  /// Creates the use case.
  const ImportPdf(
    this._inspector,
    this._writer,
    this._destination,
    this._store,
    this._clock,
    this._ids, {
    this.resolveFolderId,
  });

  final ImportedPdfInspector _inspector;
  final DocumentWriter _writer;
  final ImportedPdfDestination _destination;
  final PublicFileStore _store;
  final Clock _clock;
  final IdGenerator _ids;

  /// Finds the folder record an imported document belongs to.
  final FolderIdResolver? resolveFolderId;

  /// Imports the PDF at [sourcePath] into [folders], relative to the root.
  ///
  /// [password] is supplied on a second attempt, after the first reported that
  /// the file is protected. [mimeType] says what the file is when its name
  /// does not.
  ///
  /// The order is deliberate and is the guarantee this use case exists to make:
  /// the file is copied first, read second, and the record written last. A
  /// record is never created for a file that is not there or cannot be opened,
  /// and a copy that fails inspection is deleted rather than left orphaned.
  Future<Result<Document>> call(
    String sourcePath, {
    String? password,
    List<String> folders = const [],
    String? mimeType,
  }) async {
    if (ImportRules.kindFor(sourcePath, mimeType: mimeType) !=
        ImportedFileKind.pdf) {
      return const Result<Document>.failure(
        Failure.import(unsupportedType: true),
      );
    }

    final source = File(sourcePath);
    if (!source.existsSync()) {
      return const Result<Document>.failure(Failure.notFound());
    }

    final id = DocumentId(_ids.generate());
    // Staged in private storage first. The library folder is visible to the
    // user's file browser, so a partial or unreadable copy must never appear
    // there even briefly.
    final temporary = File('${_destination(id)}.partial');

    try {
      temporary.parent.createSync(recursive: true);
      await source.copy(temporary.path);
    } on FileSystemException catch (error) {
      if (temporary.existsSync()) temporary.deleteSync();
      return Result<Document>.failure(_fileFailure(error));
    }

    // Inspected while still under its temporary name, so a file that turns out
    // to be unreadable never occupies the name a real document would.
    final inspection = await _inspector.inspect(
      temporary.path,
      password: password,
    );

    if (inspection case Failed(:final failure)) {
      if (temporary.existsSync()) temporary.deleteSync();
      return Result<Document>.failure(failure);
    }
    final inspected = inspection.valueOrNull!;

    final title = ImportRules.suggestedTitle(sourcePath) ?? 'Document';
    final sizeInBytes = temporary.lengthSync();

    final published = await createUnderFreeName(
      _store,
      title: title,
      folders: folders,
      sourcePath: temporary.path,
    );
    if (temporary.existsSync()) temporary.deleteSync();

    if (published case Failed(:final failure)) {
      return Result<Document>.failure(failure);
    }
    final created = published.valueOrNull!;

    final folderId = await resolveFolderId?.call(folders);
    final now = _clock.now();
    final document = Document(
      id: id,
      title: created.path.titleFor(title),
      createdAt: now,
      updatedAt: now,
      contentModifiedAt: Document.contentStamp(now),
      pageCount: inspected.pageCount,
      // Measured from the staged copy rather than the source, so the figure on
      // the record is what was actually written.
      sizeInBytes: sizeInBytes,
      libraryPath: created.path,
      folderId: folderId,
      // What the file itself reported. A password that happened to be to
      // hand — the one typed for another file in the same batch, say — does
      // not make an open file a protected one, and recording it as protected
      // would have the viewer ask for a password it does not need.
      isProtected: inspected.isProtected,
    );

    // An imported PDF has no page images, so no page records are written. The
    // viewer renders from the file itself.
    final saved = await _writer.save(document, const []);

    if (saved case Failed(:final failure)) {
      // The record is the thing that makes a file a document. Without one the
      // file is unreachable from the app but *visible* in the user's folder,
      // which is worse than not having written it.
      await _store.deleteCreated(created);
      return Result<Document>.failure(failure);
    }

    return saved;
  }

  /// Maps a filesystem error onto the failure the user can act on.
  ///
  /// errno 28 is ENOSPC on both platforms, and "the device is full" has a
  /// different recovery from "that file could not be read".
  Failure _fileFailure(FileSystemException error) =>
      error.osError?.errorCode == 28
      ? Failure.storageFull(debugDetail: '$error')
      : Failure.import(debugDetail: '$error');
}

/// Imports a mixed selection of files from any source.
///
/// The one entry point the UI uses, because a selection from the file browser
/// or the share sheet may contain both kinds and the user should not have to
/// separate them.
class ImportFiles {
  /// Creates the use case.
  const ImportFiles(this._images, this._pdf);

  final ImportImages _images;
  final ImportPdf _pdf;

  /// Imports [paths], emitting one event per outcome.
  ///
  /// PDFs are imported first and each produces a document immediately; the
  /// images that remain are gathered into a single bundle for review. That
  /// split is what makes a mixed selection behave the way each half of the spec
  /// describes, rather than forcing one rule onto both.
  ///
  /// PDFs are written into [folders], relative to the library root.
  ///
  /// One file that cannot be imported does not stop the others: it is reported
  /// as an [ImportFailed] naming it, and the batch carries on. Stopping at the
  /// first bad file would drop every file after it without a word.
  ///
  /// A protected PDF does stop the batch, with [ImportNeedsPassword], because
  /// only the user can decide what happens next. [passwords] holds the answer
  /// on the next call: a password per path, applied to that file alone.
  ///
  /// [mimeTypes] says what a path is when its name does not, keyed by path.
  Stream<ImportEvent> call(
    List<String> paths, {
    required ImportSource source,
    CancellationToken? token,
    Map<String, String> passwords = const {},
    Map<String, String> mimeTypes = const {},
    List<String> folders = const [],
  }) async* {
    final candidates = ImportRules.classify(paths, mimeTypes: mimeTypes);

    if (!ImportRules.hasAnythingToImport(candidates)) {
      yield const ImportFailed(Failure.import(unsupportedType: true));
      return;
    }

    final images = <String>[];

    for (final candidate in candidates) {
      switch (candidate.kind) {
        case ImportedFileKind.image:
          images.add(candidate.path);

        case ImportedFileKind.unsupported:
          // Said rather than skipped: the rest of the selection is imported,
          // and the user is told one file in it was not.
          yield ImportFailed(
            const Failure.import(unsupportedType: true),
            sourcePaths: [candidate.path],
          );

        case ImportedFileKind.pdf:
          if (token?.isCancelled ?? false) {
            yield const ImportFailed(Failure.cancelled());
            return;
          }

          final result = await _pdf(
            candidate.path,
            password: passwords[candidate.path],
            folders: folders,
            mimeType: candidate.mimeType,
          );

          switch (result) {
            case Success(:final value):
              yield ImportedDocument(value, sourcePath: candidate.path);
            case Failed(:final failure) when failure is AuthFailure:
              // A protected PDF is not an error: the prompt is the normal path
              // for one, and an error view would suggest something had gone
              // wrong.
              yield ImportNeedsPassword(candidate.path);
              return;
            case Failed(:final failure):
              yield ImportFailed(failure, sourcePaths: [candidate.path]);
          }
      }
    }

    if (images.isEmpty) return;

    yield* _images(images, source: source, token: token, mimeTypes: mimeTypes);
  }
}

/// Reads content shared to DocScanly while nothing was listening for it.
class TakePendingSharedContent {
  /// Creates the use case.
  const TakePendingSharedContent(this._source);

  final SharedContentSource _source;

  /// Returns the files waiting to be imported.
  ///
  /// An empty list when the application was opened normally, which is the
  /// common case and is not a failure.
  Future<List<SharedFile>> call() async {
    final result = await _source.pending();
    return _describe(_source, result.valueOrNull ?? const []);
  }
}

/// Watches for content shared while DocScanly is running.
class WatchSharedContent {
  /// Creates the use case.
  const WatchSharedContent(this._source);

  final SharedContentSource _source;

  /// Emits each set of files as it arrives.
  Stream<List<SharedFile>> call() =>
      _source.incoming.map((paths) => _describe(_source, paths));
}

/// Gives back a shared file once its import has finished.
///
/// On Android a shared file is a private copy made for DocScanly alone, so
/// nothing else will ever delete it. Finished means finished either way: a
/// copy that failed to import is no more use than one that succeeded.
class ReleaseSharedContent {
  /// Creates the use case.
  const ReleaseSharedContent(this._source);

  final SharedContentSource _source;

  /// Releases the shared file at [path].
  ///
  /// Safe to call for any path: only the source knows which files are its own
  /// copies, and it leaves everything else alone.
  Future<void> call(String path) async {
    final source = _source;
    if (source is SharedContentInbox) await source.release(path);
  }
}

/// Pairs each of [paths] with what [source] knows about it.
List<SharedFile> _describe(SharedContentSource source, List<String> paths) => [
  for (final path in paths)
    SharedFile(
      path,
      mimeType: source is SharedContentInbox ? source.mimeTypeOf(path) : null,
    ),
];
