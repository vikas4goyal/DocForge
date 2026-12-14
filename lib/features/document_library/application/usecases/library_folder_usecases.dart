/// Folder operations against the user-visible library folder.
///
/// Folders here are real directories the user can also see in their file
/// browser, so every operation touches the filesystem as well as the index —
/// and the two are kept in step in one place rather than at each call site
/// (`design.md` D1).
library;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_library/domain/folder_move_rules.dart';
import 'package:doc_scanly/features/document_library/domain/repositories/library_repositories.dart';

/// Creates a folder inside the library.
class CreateLibraryFolder {
  /// Creates the use case.
  const CreateLibraryFolder(this._store, this._folders, this._clock, this._ids);

  final PublicFileStore _store;
  final FolderRepository _folders;
  final Clock _clock;
  final IdGenerator _ids;

  /// Creates [name] inside [parent], relative to the library root.
  ///
  /// Refuses an illegal name and a duplicate. Both are validation rather than
  /// failure: the user is on the screen that fixes them.
  Future<Result<Folder>> call(
    String name, {
    List<String> parent = const [],
  }) async {
    final trimmed = name.trim();

    if (trimmed.isEmpty) {
      return const Result<Folder>.failure(
        Failure.validation(issue: ValidationIssue.emptyName),
      );
    }
    if (!LibraryPath.isValidName(trimmed)) {
      return const Result<Folder>.failure(
        Failure.validation(issue: ValidationIssue.illegalName),
      );
    }

    final existing = await _store.list(parent);
    if (existing case Failed(:final failure)) {
      return Result<Folder>.failure(failure);
    }

    final taken = existing.valueOrNull!
        .where((entry) => entry.isFolder)
        .map((entry) => entry.name.toLowerCase());
    if (taken.contains(trimmed.toLowerCase())) {
      return const Result<Folder>.failure(
        Failure.validation(issue: ValidationIssue.duplicateFolderName),
      );
    }

    final segments = [...parent, trimmed];
    final created = await _store.createFolder(segments);
    if (created case Failed(:final failure)) {
      return Result<Folder>.failure(failure);
    }

    // The directory first, the record second: a record for a directory that
    // was never made would show the user a folder they cannot open.
    return _folders.save(
      Folder(
        id: FolderId(_ids.generate()),
        name: trimmed,
        relativePath: segments.join('/'),
        createdAt: _clock.now().toUtc(),
      ),
    );
  }
}

/// Renames a folder, moving the documents inside it with it.
class RenameLibraryFolder {
  /// Creates the use case.
  const RenameLibraryFolder(
    this._store,
    this._folders,
    this._documents, {
    this._repairIndex,
  });

  final PublicFileStore _store;
  final FolderRepository _folders;
  final DocumentRepository _documents;
  final LibraryIndexRepair? _repairIndex;

  /// Renames the folder at [path] to [newName].
  Future<Result<void>> call(List<String> path, String newName) async {
    final trimmed = newName.trim();

    if (trimmed.isEmpty) {
      return const Result<void>.failure(
        Failure.validation(issue: ValidationIssue.emptyName),
      );
    }
    if (!LibraryPath.isValidName(trimmed)) {
      return const Result<void>.failure(
        Failure.validation(issue: ValidationIssue.illegalName),
      );
    }

    final renamed = await _store.renameFolder(path, trimmed);
    if (renamed case Failed(:final failure)) {
      // The platform can fail after the directory itself was renamed (for
      // example when a MediaStore row could not be re-pointed), and the error
      // does not say which. Re-reading the library makes the index describe
      // the files wherever they actually are.
      await _repairIndex?.call();
      return Result<void>.failure(failure);
    }

    final repathed = await _FolderRepath(_folders, _documents)(path, [
      ...path.sublist(0, path.length - 1),
      trimmed,
    ]);
    if (repathed case Failed(:final failure)) {
      // The directory already has its new name; re-reading the library is what
      // re-points any record this step could not save.
      await _repairIndex?.call();
      return Result<void>.failure(failure);
    }

    return const Result<void>.success(null);
  }
}

/// Deletes a folder and everything in it.
class DeleteLibraryFolder {
  /// Creates the use case.
  const DeleteLibraryFolder(this._store, this._folders, this._documents);

  final PublicFileStore _store;
  final FolderRepository _folders;
  final DocumentRepository _documents;

  /// Deletes the folder at [path].
  ///
  /// [keepDocuments] moves the documents to the library root instead of
  /// deleting them, which is the answer to "move them out or delete them?" that
  /// the specification requires be asked before anything is lost.
  Future<Result<void>> call(
    List<String> path, {
    bool keepDocuments = false,
  }) async {
    final prefix = '${path.join('/')}/';
    final indexed = await _documents.query();
    final affected = [
      for (final document in indexed.valueOrNull ?? const <Document>[])
        if (document.relativePath.startsWith(prefix)) document,
    ];

    if (keepDocuments) {
      for (final document in affected) {
        final destination = LibraryPath.inFolder(const [], document.fileName);
        final moved = await _store.rename(document.libraryPath, destination);
        if (moved case Failed(:final failure)) {
          // Stops rather than continuing: a partial move would leave the user
          // with documents in two places and no way to tell which are which.
          return Result<void>.failure(failure);
        }
        await _documents.save(document.copyWith(libraryPath: destination));
      }
    } else {
      for (final document in affected) {
        await _documents.delete(document.id);
      }
    }

    final removed = await _store.deleteFolder(path);
    if (removed case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }

    final record = await _folders.findByRelativePath(path.join('/'));
    if (record case Success(:final value?)) {
      await _folders.delete(value.id);
    }

    return const Result<void>.success(null);
  }
}

/// Brings the index back in step with the library folder after a failure.
///
/// Injected as a function so this use case does not depend on the whole
/// reconciliation pass; composition passes a forced reconcile.
typedef LibraryIndexRepair = Future<void> Function();

/// Moves a folder, with everything beneath it, into another folder.
///
/// Enforces [FolderMoveRules]: the root never moves, a folder never moves into
/// itself or its own subtree, a move to the current parent is refused as a
/// no-op, and a same-named folder at the destination is never merged or
/// overwritten. The directory moves first and the index second, the order
/// [CreateLibraryFolder] and [RenameLibraryFolder] use, so the index never
/// describes a location the files have not reached.
class MoveLibraryFolder {
  /// Creates the use case.
  const MoveLibraryFolder(
    this._store,
    this._folders,
    this._documents, {
    this._repairIndex,
  });

  final PublicFileStore _store;
  final FolderRepository _folders;
  final DocumentRepository _documents;
  final LibraryIndexRepair? _repairIndex;

  /// Moves the folder at [source] beneath [destinationParent].
  ///
  /// An empty [destinationParent] is the library root. Returns the folder's
  /// new path segments.
  ///
  /// Fails with `Failure.validation` carrying the refusal's issue (see
  /// [FolderMoveRefusal.issue]) before anything is touched; with the store's
  /// failure when listing the destination or moving fails — after asking
  /// [_repairIndex] to re-read the library, so the index matches whatever the
  /// platform actually did; and with the repository's failure when the files
  /// moved but a document or folder record could not be re-pointed (again
  /// after a repair), so the caller never hears success while a record still
  /// names the old location. No file is ever deleted by this operation.
  Future<Result<List<String>>> call(
    List<String> source,
    List<String> destinationParent,
  ) async {
    if (source.isEmpty) {
      return Result<List<String>>.failure(
        Failure.validation(issue: FolderMoveRefusal.root.issue),
      );
    }

    final listed = await _store.list(destinationParent);
    if (listed case Failed(:final failure)) {
      return Result<List<String>>.failure(failure);
    }
    final siblings = [
      for (final entry in listed.valueOrNull!)
        if (entry.isFolder) entry.name,
    ];
    final refusal = FolderMoveRules.check(
      source,
      destinationParent,
      destinationFolderNames: siblings,
    );
    if (refusal != null) {
      return Result<List<String>>.failure(
        Failure.validation(issue: refusal.issue),
      );
    }

    final moved = await _store.moveFolder(source, destinationParent);
    if (moved case Failed(:final failure)) {
      // A platform failure can leave part of the tree moved (MediaStore
      // re-points rows one by one). Re-reading the library is what makes the
      // index describe the files where they actually are now.
      await _repairIndex?.call();
      return Result<List<String>>.failure(failure);
    }

    final target = [...destinationParent, source.last];
    final repathed = await _FolderRepath(_folders, _documents)(source, target);
    if (repathed case Failed(:final failure)) {
      // The files are already at the destination; re-reading the library is
      // what re-points any document record this step could not save.
      await _repairIndex?.call();
      return Result<List<String>>.failure(failure);
    }
    return Result<List<String>>.success(List.unmodifiable(target));
  }
}

/// Re-points the index after a folder's directory has moved or been renamed.
///
/// Shared by [RenameLibraryFolder] and [MoveLibraryFolder]: to every record
/// beneath the folder the two are the same event.
class _FolderRepath {
  const _FolderRepath(this._folders, this._documents);

  final FolderRepository _folders;
  final DocumentRepository _documents;

  /// Re-points everything at or below [source] to [target].
  ///
  /// A failed pass is tried once more. This is the only place that knows where
  /// each record went: the library-wide repair has to infer it from the files,
  /// and cannot tell identical ones apart. Records the first pass saved are no
  /// longer below [source], so the second touches only what was missed.
  Future<Result<void>> call(List<String> source, List<String> target) async {
    final first = await _repathAll(source, target);
    return first.isSuccess ? first : _repathAll(source, target);
  }

  /// Runs both halves even when the first fails, because the repair that
  /// follows a failure re-reads documents only and would leave the folder
  /// records on their old paths.
  Future<Result<void>> _repathAll(
    List<String> source,
    List<String> target,
  ) async {
    final documents = await _repathDocuments(source, target);
    final folders = await _repathFolders(source, target);
    return documents.isSuccess ? folders : documents;
  }

  /// Re-points every active and archived document beneath [source].
  ///
  /// Only the location changes: the record keeps its identity, its folder
  /// assignment and its content revision, which is what keeps the document's
  /// cached thumbnail valid. A failed save does not stop the others, so as
  /// many records as possible follow the files; the first failure is returned.
  Future<Result<void>> _repathDocuments(
    List<String> source,
    List<String> target,
  ) async {
    Failure? firstFailure;
    for (final filter in const [DocumentFilter.all, DocumentFilter.archived]) {
      final indexed = await _documents.query(filter: filter);
      if (indexed case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
      for (final document in indexed.valueOrNull!) {
        final folders = document.libraryPath.folders;
        if (!FolderMoveRules.isAtOrBelow(folders, source)) continue;

        final moved = LibraryPath.raw(
          folders: List.unmodifiable([
            ...target,
            ...folders.sublist(source.length),
          ]),
          fileName: document.fileName,
        );
        // The iCloud byte path usually mirrors the library path; when it did,
        // keep it in step so a download reads the file where it now is.
        final cloudPath = document.cloudRelativePath;
        final saved = await _documents.save(
          document.copyWith(
            libraryPath: moved,
            cloudRelativePath: cloudPath == document.relativePath
                ? moved.relative
                : cloudPath,
          ),
        );
        if (saved case Failed(:final failure)) firstFailure ??= failure;
      }
    }
    return firstFailure == null
        ? const Result<void>.success(null)
        : Result<void>.failure(firstFailure);
  }

  /// Re-points the folder's own record and every descendant folder record.
  ///
  /// A failed save does not stop the others; the first failure is returned.
  Future<Result<void>> _repathFolders(
    List<String> source,
    List<String> target,
  ) async {
    final all = await _folders.all();
    if (all case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    Failure? firstFailure;
    for (final folder in all.valueOrNull!) {
      final relative = folder.relativePath.trim();
      if (relative.isEmpty) continue;
      final segments = relative.split('/');
      if (!FolderMoveRules.isAtOrBelow(segments, source)) continue;

      final saved = await _folders.save(
        folder.copyWith(
          name: segments.length == source.length ? target.last : folder.name,
          relativePath: [
            ...target,
            ...segments.sublist(source.length),
          ].join('/'),
        ),
      );
      if (saved case Failed(:final failure)) firstFailure ??= failure;
    }
    return firstFailure == null
        ? const Result<void>.success(null)
        : Result<void>.failure(firstFailure);
  }
}
