/// Recoverable Trash lifecycle use cases.
library;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/contracts/models/trash.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/domain/repositories/library_repositories.dart';

/// Measures a deletion candidate without changing it.
class InspectTrashCandidate {
  /// Creates the use case.
  const InspectTrashCandidate(this._store);

  final PublicFileStore _store;

  /// Measures [file] or [folder], exactly one of which must be supplied.
  Future<Result<TrashInventory>> call({
    LibraryPath? file,
    List<String>? folder,
  }) async {
    final result = await _store.inventory(file: file, folder: folder);
    return result.map(
      (value) => TrashInventory(
        documentCount: value.documentCount,
        otherFileCount: value.otherFileCount,
        folderCount: value.folderCount,
        sizeInBytes: value.sizeInBytes,
      ),
    );
  }
}

/// Moves one document into recoverable Trash.
class MoveDocumentToTrash {
  /// Creates the use case.
  const MoveDocumentToTrash(
    this._documents,
    this._trash,
    this._store,
    this._clock,
    this._ids,
  );

  final DocumentRepository _documents;
  final TrashRepository _trash;
  final PublicFileStore _store;
  final Clock _clock;
  final IdGenerator _ids;

  /// Moves [id], preserving all metadata for restoration.
  Future<Result<TrashEntry>> call(DocumentId id) async {
    final found = await _documents.findById(id);
    if (found case Failed(:final failure)) {
      return Result<TrashEntry>.failure(failure);
    }
    final document = found.valueOrNull!;
    if (document.trashId != null) {
      return _trash.findById(document.trashId!);
    }

    final measured = await _store.inventory(file: document.libraryPath);
    if (measured case Failed(:final failure)) {
      return Result<TrashEntry>.failure(failure);
    }
    final now = _clock.now().toUtc();
    final trashId = TrashId(_ids.generate());
    final inventory = measured.valueOrNull!;
    final entry = TrashEntry(
      id: trashId,
      kind: TrashEntryKind.document,
      displayName: document.title,
      originalRelativePath: document.relativePath,
      deletedAt: now,
      expiresAt: TrashEntry.expiryFor(now),
      inventory: TrashInventory(
        documentCount: 1,
        otherFileCount: inventory.otherFileCount,
        folderCount: inventory.folderCount,
        sizeInBytes: inventory.sizeInBytes,
      ),
      documentIds: [document.id],
    );

    final moved = await _store.moveFileToTrash(
      trashId.value,
      document.libraryPath,
    );
    if (moved case Failed(:final failure)) {
      return Result<TrashEntry>.failure(failure);
    }
    final marked = await _documents.save(
      document.copyWith(trashId: trashId, trashedAt: now),
    );
    if (marked case Failed(:final failure)) {
      await _store.restoreFileFromTrash(
        trashId.value,
        document.fileName,
        document.libraryPath,
      );
      return Result<TrashEntry>.failure(failure);
    }
    final saved = await _trash.save(entry);
    if (saved case Failed(:final failure)) {
      await _documents.save(document);
      await _store.restoreFileFromTrash(
        trashId.value,
        document.fileName,
        document.libraryPath,
      );
      return Result<TrashEntry>.failure(failure);
    }
    return saved;
  }
}

/// Moves a complete folder tree into recoverable Trash.
class MoveFolderTreeToTrash {
  /// Creates the use case.
  const MoveFolderTreeToTrash(
    this._documents,
    this._folders,
    this._trash,
    this._store,
    this._clock,
    this._ids,
  );

  final DocumentRepository _documents;
  final FolderRepository _folders;
  final TrashRepository _trash;
  final PublicFileStore _store;
  final Clock _clock;
  final IdGenerator _ids;

  /// Moves [path], including indexed documents, unknown files and empty folders.
  Future<Result<TrashEntry>> call(List<String> path) async {
    if (path.isEmpty) {
      return const Result<TrashEntry>.failure(
        Failure.validation(
          issue: ValidationIssue.illegalName,
          debugDetail: 'the library root cannot be moved to Trash',
        ),
      );
    }
    final measured = await _store.inventory(folder: path);
    if (measured case Failed(:final failure)) {
      return Result<TrashEntry>.failure(failure);
    }
    final documents = await _activeAndArchivedDocuments(_documents);
    if (documents case Failed(:final failure)) {
      return Result<TrashEntry>.failure(failure);
    }
    final prefix = '${path.join('/')}/';
    final affected = documents.valueOrNull!
        .where((document) => document.relativePath.startsWith(prefix))
        .toList();
    final loadedFolders = await _folders.all();
    if (loadedFolders case Failed(:final failure)) {
      return Result<TrashEntry>.failure(failure);
    }
    final folderPath = path.join('/');
    final affectedFolders = loadedFolders.valueOrNull!
        .where(
          (folder) =>
              folder.relativePath == folderPath ||
              folder.relativePath.startsWith('$folderPath/'),
        )
        .toList();
    final now = _clock.now().toUtc();
    final trashId = TrashId(_ids.generate());
    final measuredValue = measured.valueOrNull!;
    final unindexedFileCount =
        measuredValue.documentCount +
        measuredValue.otherFileCount -
        affected.length;
    final entry = TrashEntry(
      id: trashId,
      kind: TrashEntryKind.folderTree,
      displayName: path.last,
      originalRelativePath: path.join('/'),
      deletedAt: now,
      expiresAt: TrashEntry.expiryFor(now),
      inventory: TrashInventory(
        documentCount: affected.length,
        otherFileCount: unindexedFileCount < 0 ? 0 : unindexedFileCount,
        folderCount: measuredValue.folderCount,
        sizeInBytes: measuredValue.sizeInBytes,
      ),
      documentIds: affected.map((document) => document.id).toList(),
      folderIds: affectedFolders.map((folder) => folder.id).toList(),
    );

    final moved = await _store.moveFolderToTrash(trashId.value, path);
    if (moved case Failed(:final failure)) {
      return Result<TrashEntry>.failure(failure);
    }
    final marked = <Document>[];
    for (final document in affected) {
      final saved = await _documents.save(
        document.copyWith(trashId: trashId, trashedAt: now),
      );
      if (saved case Failed(:final failure)) {
        for (final original in marked) {
          await _documents.save(original);
        }
        await _store.restoreFolderFromTrash(trashId.value, path.last, path);
        return Result<TrashEntry>.failure(failure);
      }
      marked.add(document);
    }
    final markedFolders = <Folder>[];
    for (final folder in affectedFolders) {
      final saved = await _folders.save(
        folder.copyWith(trashId: trashId, trashedAt: now),
      );
      if (saved case Failed(:final failure)) {
        for (final original in marked) {
          await _documents.save(original);
        }
        for (final original in markedFolders) {
          await _folders.save(original);
        }
        await _store.restoreFolderFromTrash(trashId.value, path.last, path);
        return Result<TrashEntry>.failure(failure);
      }
      markedFolders.add(folder);
    }
    final savedEntry = await _trash.save(entry);
    if (savedEntry case Failed(:final failure)) {
      for (final original in marked) {
        await _documents.save(original);
      }
      for (final original in markedFolders) {
        await _folders.save(original);
      }
      await _store.restoreFolderFromTrash(trashId.value, path.last, path);
      return Result<TrashEntry>.failure(failure);
    }
    return savedEntry;
  }
}

/// Loads recoverable entries newest first.
class LoadTrash {
  /// Creates the use case.
  const LoadTrash(this._trash);

  final TrashRepository _trash;

  /// Returns all entries.
  Future<Result<List<TrashEntry>>> call() => _trash.all();
}

/// Restores one entry, de-duplicating a conflicting name deterministically.
class RestoreTrashEntry {
  /// Creates the use case.
  const RestoreTrashEntry(
    this._trash,
    this._documents,
    this._folders,
    this._store,
  );

  final TrashRepository _trash;
  final DocumentRepository _documents;
  final FolderRepository _folders;
  final PublicFileStore _store;

  /// How many recovered names are tried when looking for a payload in Trash.
  ///
  /// Each is one more name already taken in the folder when an earlier
  /// attempt ran, which is rarely more than one or two. The limit keeps a
  /// payload that is really gone from costing more than a few store calls.
  static const _storedNameProbes = 10;

  /// Restores [id] and returns the final recovered relative path.
  ///
  /// A restore that cannot be finished is put back in Trash before the failure
  /// is returned, so the entry it leaves behind can be restored again.
  Future<Result<String>> call(TrashId id) async {
    final found = await _trash.findById(id);
    if (found case Failed(:final failure)) {
      return Result<String>.failure(failure);
    }
    final entry = found.valueOrNull!;
    final segments = entry.originalRelativePath.split('/');
    final parent = segments.sublist(0, segments.length - 1);
    final originalName = segments.last;

    // Every record is read before the payload moves, so a read that fails
    // leaves Trash exactly as it was.
    final documents = <Document>[];
    for (final documentId in entry.documentIds) {
      switch (await _documents.findById(documentId)) {
        case Success(:final value):
          documents.add(value);
        case Failed(:final failure):
          if (failure is! NotFoundFailure) {
            return Result<String>.failure(failure);
          }
      }
    }
    final folders = <Folder>[];
    for (final folderId in entry.folderIds) {
      switch (await _folders.findById(folderId)) {
        case Success(:final value):
          folders.add(value);
        case Failed(:final failure):
          if (failure is! NotFoundFailure) {
            return Result<String>.failure(failure);
          }
      }
    }
    // The folder a single document goes back into may not be the one it was
    // trashed from: that one can have been renamed since, and its record now
    // describes another path. The document is filed by where it lands, or left
    // unfiled when nothing is recorded there.
    FolderId? parentFolderId;
    if (entry.kind == TrashEntryKind.document && parent.isNotEmpty) {
      final recorded = await _folders.findByRelativePath(parent.join('/'));
      if (recorded case Failed(:final failure)) {
        return Result<String>.failure(failure);
      }
      parentFolderId = recorded.valueOrNull?.id;
    }

    // A record no longer marked with this entry was made live by an earlier
    // attempt that then could neither finish nor be put back. That attempt
    // already moved the payload, so this one only finishes the records, where
    // the payload was put. Moving again would look for a payload that is gone.
    final alreadyRestoredTo = [
      for (final document in documents)
        if (document.trashId != id) document.relativePath,
      for (final folder in folders)
        if (folder.trashId != id) folder.relativePath,
    ].firstOrNull?.split('/').take(segments.length).join('/');

    final String finalName;
    final String finalRelative;
    if (alreadyRestoredTo != null) {
      finalRelative = alreadyRestoredTo;
      finalName = alreadyRestoredTo.split('/').last;
    } else {
      // The folder the entry came from may have been renamed, moved or trashed
      // since. Restoring recreates it, so a missing folder simply holds nothing
      // the restored name could collide with.
      final listed = await _store.list(parent);
      if (listed case Failed(:final failure) when failure is! NotFoundFailure) {
        return Result<String>.failure(failure);
      }
      final taken = (listed.valueOrNull ?? const <PublicEntry>[])
          .map((item) => item.name.toLowerCase())
          .toSet();
      finalName = recoveredName(
        originalName,
        (candidate) => taken.contains(candidate.toLowerCase()),
      );
      finalRelative = [...parent, finalName].join('/');

      var moved = await _moveOut(entry, originalName, parent, finalName);
      // An attempt that had to pick another name, and was then put back, left
      // the payload in Trash under that name: the store names a trashed
      // payload after what it is handed. Which name that was depended on what
      // the folder held at the time, so the ones it could have been are tried
      // in the order they are picked.
      final tried = {originalName};
      for (
        var probe = 0;
        probe < _storedNameProbes && moved.failureOrNull is NotFoundFailure;
        probe++
      ) {
        final storedName = recoveredName(originalName, tried.contains);
        tried.add(storedName);
        moved = await _moveOut(entry, storedName, parent, finalName);
      }
      if (moved case Failed(:final failure)) {
        return Result<String>.failure(failure);
      }
    }

    final savedDocuments = <Document>[];
    final savedFolders = <Folder>[];
    Future<Result<String>> giveUp(Failure failure) async {
      // Only a payload this attempt moved goes back: one moved earlier holds
      // the files of records that are live again.
      if (alreadyRestoredTo == null) {
        await _putBack(entry, parent, finalName, savedDocuments, savedFolders);
      }
      return Result<String>.failure(failure);
    }

    for (final document in documents) {
      if (document.trashId != id) continue;
      final isTheDocument = entry.kind == TrashEntryKind.document;
      final newPath = isTheDocument
          ? LibraryPath.inFolder(parent, finalName)
          : LibraryPath.parse(
              document.relativePath.replaceFirst(
                entry.originalRelativePath,
                finalRelative,
              ),
            );
      // A document's title is its file name, so a restore that had to pick
      // a different name gives the title that name too.
      final renamed = isTheDocument && finalName != originalName;
      final saved = await _documents.save(
        document.copyWith(
          title: renamed ? newPath.baseName : document.title,
          libraryPath: newPath,
          folderId: isTheDocument ? parentFolderId : document.folderId,
          trashId: null,
          trashedAt: null,
        ),
      );
      if (saved case Failed(:final failure)) return giveUp(failure);
      savedDocuments.add(document);
    }
    for (final folder in folders) {
      if (folder.trashId != id) continue;
      final saved = await _folders.save(
        folder.copyWith(
          name: folder.relativePath == entry.originalRelativePath
              ? finalName
              : folder.name,
          relativePath: folder.relativePath.replaceFirst(
            entry.originalRelativePath,
            finalRelative,
          ),
          trashId: null,
          trashedAt: null,
        ),
      );
      if (saved case Failed(:final failure)) return giveUp(failure);
      savedFolders.add(folder);
    }
    final deleted = await _trash.delete(id);
    if (deleted case Failed(:final failure)) return giveUp(failure);
    return Result<String>.success(finalRelative);
  }

  /// Moves the payload stored in Trash as [storedName] to [finalName] in
  /// [parent].
  Future<Result<void>> _moveOut(
    TrashEntry entry,
    String storedName,
    List<String> parent,
    String finalName,
  ) => switch (entry.kind) {
    TrashEntryKind.document => _store.restoreFileFromTrash(
      entry.id.value,
      storedName,
      LibraryPath.inFolder(parent, finalName),
    ),
    TrashEntryKind.folderTree => _store.restoreFolderFromTrash(
      entry.id.value,
      storedName,
      [...parent, finalName],
    ),
  };

  /// Returns to Trash a restore that got as far as moving the payload.
  ///
  /// The records go back first, and the payload only once every one of them is
  /// marked as trashed again. Emptying Trash deletes the payload, so a record
  /// that could not be marked must keep its file in the library.
  Future<void> _putBack(
    TrashEntry entry,
    List<String> parent,
    String finalName,
    List<Document> documents,
    List<Folder> folders,
  ) async {
    for (final original in documents) {
      if ((await _documents.save(original)).isFailure) return;
    }
    for (final original in folders) {
      if ((await _folders.save(original)).isFailure) return;
    }
    switch (entry.kind) {
      case TrashEntryKind.document:
        await _store.moveFileToTrash(
          entry.id.value,
          LibraryPath.inFolder(parent, finalName),
        );
      case TrashEntryKind.folderTree:
        await _store.moveFolderToTrash(entry.id.value, [...parent, finalName]);
    }
  }
}

/// Permanently removes a Trash entry and every owned document resource.
class PurgeTrashEntry {
  /// Creates the use case.
  ///
  /// [_documents] is what lets a purge tell a document still in Trash from one
  /// a restore has since made live.
  const PurgeTrashEntry(
    this._trash,
    this._folders,
    this._store,
    this._purgeDocument,
    this._documents,
  );

  final TrashRepository _trash;
  final FolderRepository _folders;
  final PublicFileStore _store;
  final PurgeDocument _purgeDocument;
  final DocumentRepository _documents;

  /// Permanently removes [id]. This operation is idempotent.
  Future<Result<void>> call(TrashId id) async {
    final found = await _trash.findById(id);
    if (found case Failed(:final failure)) {
      return failure == const Failure.notFound()
          ? const Result<void>.success(null)
          : Result<void>.failure(failure);
    }
    final entry = found.valueOrNull!;
    final payload = await _store.purgeTrashPayload(id.value);
    if (payload case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    // A restore that could neither finish nor be put back leaves its entry
    // naming records that are live again. Purging a live document deletes its
    // file, so anything no longer marked with this entry is left alone.
    for (final documentId in entry.documentIds) {
      final current = await _documents.findById(documentId);
      if (current case Failed(
        :final failure,
      ) when failure is! NotFoundFailure) {
        return Result<void>.failure(failure);
      }
      if (current case Success(:final value) when value.trashId != id) continue;
      final purged = await _purgeDocument(documentId);
      if (purged case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
    }
    for (final folderId in entry.folderIds) {
      final current = await _folders.findById(folderId);
      if (current case Failed(
        :final failure,
      ) when failure is! NotFoundFailure) {
        return Result<void>.failure(failure);
      }
      if (current case Success(:final value) when value.trashId != id) continue;
      final deleted = await _folders.delete(folderId);
      if (deleted case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
    }
    return _trash.delete(id);
  }
}

/// Permanently removes every recoverable entry.
class EmptyTrash {
  /// Creates the use case.
  const EmptyTrash(this._trash, this._purge);

  final TrashRepository _trash;
  final PurgeTrashEntry _purge;

  /// Empties Trash, stopping on the first failure so retry is safe.
  Future<Result<void>> call() async {
    final loaded = await _trash.all();
    if (loaded case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    for (final entry in loaded.valueOrNull!) {
      final result = await _purge(entry.id);
      if (result case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
    }
    return const Result<void>.success(null);
  }
}

/// Permanently removes entries at or beyond the 30-day boundary.
class ExpireTrash {
  /// Creates the use case.
  const ExpireTrash(this._trash, this._purge, this._clock);

  final TrashRepository _trash;
  final PurgeTrashEntry _purge;
  final Clock _clock;

  /// Purges expired entries, leaving failures recoverable for the next run.
  Future<Result<void>> call() async {
    final expired = await _trash.expiredAt(_clock.now().toUtc());
    if (expired case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    Failure? firstFailure;
    for (final entry in expired.valueOrNull!) {
      final result = await _purge(entry.id);
      firstFailure ??= result.failureOrNull;
    }
    return firstFailure == null
        ? const Result<void>.success(null)
        : Result<void>.failure(firstFailure);
  }
}

Future<Result<List<Document>>> _activeAndArchivedDocuments(
  DocumentRepository repository,
) async {
  final active = await repository.query();
  if (active case Failed(:final failure)) {
    return Result<List<Document>>.failure(failure);
  }
  final archived = await repository.query(filter: DocumentFilter.archived);
  if (archived case Failed(:final failure)) {
    return Result<List<Document>>.failure(failure);
  }
  return Result<List<Document>>.success([
    ...active.valueOrNull!,
    ...archived.valueOrNull!,
  ]);
}
