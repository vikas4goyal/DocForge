/// A [PublicFileStore] over a real directory on the filesystem.
///
/// Used on iOS, where the application's `Documents` container is exposed to the
/// Files app by `UIFileSharingEnabled` and files inside it have ordinary paths
/// that every plugin can read. Nothing here is iOS-specific in code — it is
/// plain `dart:io` — which is also what lets the host test VM exercise it
/// against a temporary directory rather than a device.
library;

import 'dart:convert';
import 'dart:io';

import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';

/// The user-visible library folder, backed by a directory.
class FilesystemPublicFileStore implements PublicFileStore {
  /// Creates a store rooted at [libraryFolderName] inside [containerDirectory].
  ///
  /// The container is resolved once by the composition root rather than looked
  /// up per call, so no ambient path lookup happens inside a repository — the
  /// same shape the previous `LocalDocumentFileStore` used.
  FilesystemPublicFileStore(
    this.containerDirectory, {
    this.libraryFolderName = defaultLibraryFolderName,
  }) : rootDirectory = Directory(
         '${containerDirectory.path}/$libraryFolderName',
       );

  /// Creates a store whose library is exactly [rootDirectory].
  ///
  /// The iCloud container already appears in Files as “DocScanly”, so its
  /// `Documents` directory is the library root. Creating another named child
  /// would expose the confusing `DocScanly/DocScanly` nesting.
  FilesystemPublicFileStore.atRoot(this.rootDirectory)
    : containerDirectory = rootDirectory,
      libraryFolderName = '';

  /// The name of the library folder as the user sees it in the file browser.
  static const defaultLibraryFolderName = 'DocScanly';

  /// The directory the library folder sits in.
  ///
  /// On iOS this is the application's `Documents` container, which after this
  /// change contains nothing but the library folder — see `design.md` D4.
  final Directory containerDirectory;

  /// The library folder's name.
  final String libraryFolderName;

  /// The directory that directly contains active library entries.
  final Directory rootDirectory;

  /// The root of the library tree.
  Directory get _root => rootDirectory;

  /// How old a leftover working copy must be before [initialise] removes it.
  ///
  /// A working copy only exists for the seconds a write takes, so one this old
  /// was abandoned by a write that never finished. The margin is wide on
  /// purpose: inside the iCloud container another device's write that is still
  /// in progress can show up here, and deleting that one would fail its save.
  static const abandonedWorkingCopyAge = Duration(days: 1);

  /// The names [writeFile] and [createFile] give their working copies.
  ///
  /// Matched exactly, digits and all: the reserved Trash folder starts with the
  /// same letters and must never be taken for one.
  static final RegExp _workingCopyName = RegExp(r'^\.docscanly-\d+\.part$');

  /// The name [deleteIfUnchanged] gives a file while it examines it: when it
  /// was set aside, then the name it had, which is what putting it back needs.
  ///
  /// Never one [_workingCopyName] matches. A working copy is a duplicate and
  /// is deleted when found; this is the only copy of a document.
  static final RegExp _setAsideName = RegExp(r'^\.docscanly-held-\d+-(.+)$');

  /// How many names are tried when putting a set-aside file back.
  static const _maximumPutBackAttempts = 100;

  /// The longest name a folder entry can have, in UTF-8 bytes.
  static const _maximumNameBytes = 255;

  @override
  Future<Result<void>> initialise() async {
    try {
      await _root.create(recursive: true);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
    _tidyInterruptedWork();
    return const Result<void>.success(null);
  }

  /// Clears up what an interrupted write or guarded delete left behind.
  ///
  /// A write copies beside its destination under a dot-name and renames the
  /// copy into place. Killed in between, it leaves that copy where no listing
  /// shows it and nothing else ever removes it: a full duplicate of a private
  /// document, which the iCloud container would go on to upload. Those are
  /// deleted.
  ///
  /// [deleteIfUnchanged] holds a document under a dot-name while it examines
  /// it. Killed in between, it leaves the document itself where no listing
  /// shows it. Those are put back.
  ///
  /// Never fails: a leftover that cannot be dealt with now is tried again on
  /// the next start, and that is no reason to refuse to open the library.
  void _tidyInterruptedWork() {
    final cutoff = DateTime.now().subtract(abandonedWorkingCopyAge);
    try {
      // Read in one go. It is names only, no file is opened, and opening the
      // library should not have to wait its turn behind the tidying.
      final entities = _root.listSync(recursive: true, followLinks: false);
      for (final entity in entities) {
        if (entity is! File) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        final setAside = _setAsideName.firstMatch(name);
        if (setAside != null) {
          try {
            _putBack(entity, File('${entity.parent.path}/${setAside[1]}'));
          } on FileSystemException {
            // Left for the next start.
          }
          continue;
        }
        if (!_workingCopyName.hasMatch(name)) continue;
        try {
          if (entity.lastModifiedSync().isAfter(cutoff)) continue;
          entity.deleteSync();
        } on FileSystemException {
          // Left for the next start.
        }
      }
    } on FileSystemException {
      // Left for the next start.
    }
  }

  @override
  Future<Result<List<PublicEntry>>> list(List<String> folders) async {
    try {
      final directory = _directoryFor(folders);
      if (!directory.existsSync()) {
        return const Result<List<PublicEntry>>.failure(Failure.notFound());
      }

      final entries = <PublicEntry>[];
      await for (final entity in directory.list()) {
        final entry = _entryFor(entity, folders);
        if (entry != null) entries.add(entry);
      }
      return Result<List<PublicEntry>>.success(entries);
    } on Object catch (error) {
      return Result<List<PublicEntry>>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<List<PublicEntry>>> listRecursive(List<String> folders) async {
    try {
      final directory = _directoryFor(folders);
      if (!directory.existsSync()) {
        return const Result<List<PublicEntry>>.failure(Failure.notFound());
      }

      final entries = <PublicEntry>[];
      await for (final entity in directory.list(recursive: true)) {
        // The segments between the walk root and this entity's parent, which
        // is what a caller needs to address it — the absolute path is a device
        // detail no library path is allowed to carry.
        final relative = entity.path.substring(directory.path.length + 1);
        final parts = relative.split(Platform.pathSeparator);
        if (folders.isEmpty && parts.first == publicTrashFolderName) continue;
        final parents = [...folders, ...parts.sublist(0, parts.length - 1)];

        final entry = _entryFor(entity, parents);
        if (entry != null) entries.add(entry);
      }
      return Result<List<PublicEntry>>.success(entries);
    } on Object catch (error) {
      return Result<List<PublicEntry>>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<PublicTreeInventory>> inventory({
    LibraryPath? file,
    List<String>? folder,
  }) async {
    if ((file == null) == (folder == null)) {
      return const Result<PublicTreeInventory>.failure(
        Failure.validation(
          issue: ValidationIssue.illegalName,
          debugDetail: 'choose exactly one inventory target',
        ),
      );
    }
    try {
      if (file != null) {
        final target = _fileFor(file);
        if (!target.existsSync()) {
          return const Result<PublicTreeInventory>.failure(Failure.notFound());
        }
        final isPdf = file.fileName.toLowerCase().endsWith('.pdf');
        return Result<PublicTreeInventory>.success(
          PublicTreeInventory(
            documentCount: isPdf ? 1 : 0,
            otherFileCount: isPdf ? 0 : 1,
            sizeInBytes: target.lengthSync(),
          ),
        );
      }

      final target = _directoryFor(folder!);
      if (!target.existsSync()) {
        return const Result<PublicTreeInventory>.failure(Failure.notFound());
      }
      var documents = 0;
      var others = 0;
      var folders = 0;
      var bytes = 0;
      await for (final entity in target.list(recursive: true)) {
        if (entity is Directory) {
          folders++;
        } else if (entity is File) {
          final isPdf = entity.path.toLowerCase().endsWith('.pdf');
          isPdf ? documents++ : others++;
          bytes += entity.lengthSync();
        }
      }
      return Result<PublicTreeInventory>.success(
        PublicTreeInventory(
          documentCount: documents,
          otherFileCount: others,
          folderCount: folders,
          sizeInBytes: bytes,
        ),
      );
    } on Object catch (error) {
      return Result<PublicTreeInventory>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> moveFileToTrash(String trashId, LibraryPath path) async {
    try {
      final source = _fileFor(path);
      final destination = File(
        '${_trashPayload(trashId).path}/${path.fileName}',
      );
      if (!source.existsSync()) {
        return destination.existsSync()
            ? const Result<void>.success(null)
            : const Result<void>.failure(Failure.notFound());
      }
      destination.parent.createSync(recursive: true);
      await source.rename(destination.path);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> moveFolderToTrash(
    String trashId,
    List<String> folders,
  ) async {
    try {
      final source = _directoryFor(folders);
      final destination = Directory(
        '${_trashPayload(trashId).path}/${folders.last}',
      );
      if (!source.existsSync()) {
        return destination.existsSync()
            ? const Result<void>.success(null)
            : const Result<void>.failure(Failure.notFound());
      }
      destination.parent.createSync(recursive: true);
      await source.rename(destination.path);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> restoreFileFromTrash(
    String trashId,
    String originalName,
    LibraryPath destination,
  ) async {
    try {
      final source = File('${_trashPayload(trashId).path}/$originalName');
      final target = _fileFor(destination);
      if (!source.existsSync()) {
        return target.existsSync()
            ? const Result<void>.success(null)
            : const Result<void>.failure(Failure.notFound());
      }
      target.parent.createSync(recursive: true);
      await source.rename(target.path);
      await _removeTrashContainerIfEmpty(trashId);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> restoreFolderFromTrash(
    String trashId,
    String originalName,
    List<String> destinationFolders,
  ) async {
    try {
      final source = Directory('${_trashPayload(trashId).path}/$originalName');
      final target = _directoryFor(destinationFolders);
      if (!source.existsSync()) {
        return target.existsSync()
            ? const Result<void>.success(null)
            : const Result<void>.failure(Failure.notFound());
      }
      target.parent.createSync(recursive: true);
      await source.rename(target.path);
      await _removeTrashContainerIfEmpty(trashId);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> purgeTrashPayload(String trashId) async {
    try {
      final container = _trashContainer(trashId);
      if (container.existsSync()) await container.delete(recursive: true);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<bool>> trashPayloadExists(String trashId) async {
    try {
      return Result<bool>.success(_trashContainer(trashId).existsSync());
    } on Object catch (error) {
      return Result<bool>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> createFolder(List<String> folders) async {
    final invalid = _firstInvalidSegment(folders);
    if (invalid != null) {
      return Result<void>.failure(
        Failure.validation(
          issue: ValidationIssue.illegalName,
          debugDetail: 'illegal folder segment "$invalid"',
        ),
      );
    }

    try {
      await _directoryFor(folders).create(recursive: true);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  /// Creates [folders] under the names another library already gave them.
  ///
  /// For copying a library across, where the names are read from a directory
  /// listing rather than typed by the user. [createFolder] holds a name to the
  /// rules for a *new* one, which is stricter than what a folder is allowed to
  /// be called: one made in the Files app can contain `?` or `:`, and refusing
  /// to mirror it would stop the whole library from ever moving.
  ///
  /// Still refuses anything that would address a directory outside the
  /// library root, with `Failure.validation`.
  Future<Result<void>> createMirroredFolder(List<String> folders) async {
    for (final folder in folders) {
      final escapes =
          folder.isEmpty ||
          folder == '.' ||
          folder == '..' ||
          folder.contains('/') ||
          folder.contains(r'\') ||
          folder.contains('\u0000');
      if (escapes) {
        return Result<void>.failure(
          Failure.validation(
            issue: ValidationIssue.illegalName,
            debugDetail: 'illegal folder segment "$folder"',
          ),
        );
      }
    }

    try {
      await _directoryFor(folders).create(recursive: true);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> deleteFolder(List<String> folders) async {
    try {
      final directory = _directoryFor(folders);
      // Already-absent is success: removal has to be idempotent so a retry
      // after a partial failure can complete.
      if (directory.existsSync()) {
        await directory.delete(recursive: true);
      }
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  /// Deletes the folder at [folders] only when it holds nothing at all.
  ///
  /// Returns whether the folder is gone. Unlike asking [listRecursive] first
  /// and then calling [deleteFolder], the emptiness test is the operating
  /// system's own: listings leave out dot-names, which is how an iCloud
  /// container can hold documents that have not been downloaded yet, and a
  /// recursive delete of a folder that only *looked* empty would remove them
  /// from every device.
  ///
  /// The library root is never deleted.
  Future<Result<bool>> deleteFolderIfEmpty(List<String> folders) async {
    if (folders.isEmpty) return const Result<bool>.success(false);
    try {
      final directory = _directoryFor(folders);
      if (!directory.existsSync()) return const Result<bool>.success(true);
      // Counted here, hidden entries included, rather than left to the delete
      // to refuse: a refusal and a real I/O fault would look the same.
      if (directory.listSync(followLinks: false).isNotEmpty) {
        return const Result<bool>.success(false);
      }
      // Not recursive, so an entry arriving after the count is kept too.
      await directory.delete();
      return const Result<bool>.success(true);
    } on Object catch (error) {
      return Result<bool>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> renameFolder(
    List<String> folders,
    String newName,
  ) async {
    if (!LibraryPath.isValidName(newName)) {
      return Result<void>.failure(
        Failure.validation(
          issue: ValidationIssue.illegalName,
          debugDetail: 'illegal folder name "$newName"',
        ),
      );
    }
    if (folders.isEmpty) {
      return const Result<void>.failure(
        Failure.validation(
          issue: ValidationIssue.illegalName,
          debugDetail: 'the library root cannot be renamed',
        ),
      );
    }

    try {
      final source = _directoryFor(folders);
      if (!source.existsSync()) {
        return const Result<void>.failure(Failure.notFound());
      }

      final destination = _directoryFor([
        ...folders.sublist(0, folders.length - 1),
        newName,
      ]);
      await source.rename(destination.path);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> moveFolder(
    List<String> from,
    List<String> toParent,
  ) async {
    if (from.isEmpty) {
      return const Result<void>.failure(
        Failure.validation(
          issue: ValidationIssue.illegalName,
          debugDetail: 'the library root cannot be moved',
        ),
      );
    }

    try {
      final source = _directoryFor(from);
      if (!source.existsSync()) {
        return const Result<void>.failure(Failure.notFound());
      }
      final destination = _directoryFor([...toParent, from.last]);
      // Checked rather than left to rename(2): on POSIX, renaming onto an
      // existing *empty* directory silently replaces it, which would merge two
      // folders the user sees as distinct.
      if (destination.existsSync()) {
        return const Result<void>.failure(
          Failure.validation(issue: ValidationIssue.duplicateFolderName),
        );
      }
      destination.parent.createSync(recursive: true);
      // One rename of the directory: atomic within the library volume, and
      // inside the iCloud container it is a move Foundation tracks rather
      // than a delete-and-recreate of every file.
      await source.rename(destination.path);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<String>> writeFile(LibraryPath path, String sourcePath) async {
    try {
      final source = File(sourcePath);
      if (!source.existsSync()) {
        return const Result<String>.failure(Failure.notFound());
      }

      final destination = _fileFor(path);
      // Synchronous: `Directory.exists` is the slow async form the analyzer
      // warns about, and creating a directory is cheap enough that the await
      // costs more than the call.
      destination.parent.createSync(recursive: true);

      // Copied beside the destination and then renamed over it. Copying
      // straight onto the destination removes the old file before the new
      // bytes are all there, so an interruption part-way (the app killed, the
      // disk filling) would leave the user's document missing or cut short.
      // The rename swaps the complete copy in as one step. The temporary name
      // starts with a dot, which keeps it out of the library's listings, and
      // is not built from the document's name, which may already be as long
      // as a file name is allowed to be.
      final staged = File(
        '${destination.parent.path}/'
        '.docscanly-${DateTime.now().microsecondsSinceEpoch}.part',
      );
      try {
        await source.copy(staged.path);
        await staged.rename(destination.path);
      } on Object {
        if (staged.existsSync()) staged.deleteSync();
        rethrow;
      }
      return Result<String>.success(destination.path);
    } on Object catch (error) {
      return Result<String>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<CreatedFile>> createFile(
    LibraryPath path,
    String sourcePath,
  ) async {
    final File destination;
    final File staged;
    try {
      if (!File(sourcePath).existsSync()) {
        return const Result<CreatedFile>.failure(Failure.notFound());
      }
      destination = _fileFor(path);
      destination.parent.createSync(recursive: true);
      // Only saves a wasted copy when the name is plainly taken; the step
      // that actually decides is the exclusive create below.
      if (FileSystemEntity.typeSync(destination.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        return const Result<CreatedFile>.failure(
          Failure.validation(issue: ValidationIssue.duplicateDocumentName),
        );
      }

      staged = File(
        '${destination.parent.path}/'
        '.docscanly-${DateTime.now().microsecondsSinceEpoch}.part',
      );
    } on Object catch (error) {
      return Result<CreatedFile>.failure(mapFileSystemError(error));
    }

    try {
      // Copied beside the destination first, for the reason `writeFile` gives:
      // copying straight onto the name would leave a cut-short document under
      // it if the app were killed part-way, and nothing could later tell that
      // file from a real one.
      await File(sourcePath).copy(staged.path);
    } on Object catch (error) {
      _deleteQuietly(staged);
      return Result<CreatedFile>.failure(mapFileSystemError(error));
    }

    try {
      // Takes the name in one step that fails if anything has it. A check
      // followed by a rename would replace a file arriving in between.
      destination.createSync(exclusive: true);
    } on Object catch (error) {
      _deleteQuietly(staged);
      return Result<CreatedFile>.failure(
        error is PathExistsException
            ? Failure.validation(
                issue: ValidationIssue.duplicateDocumentName,
                debugDetail: '$error',
              )
            : mapFileSystemError(error),
      );
    }

    try {
      // Over the empty file that holds the name, which is this call's own.
      // Without a pause in between, so nothing else in the app runs while the
      // name is held by an empty file.
      staged.renameSync(destination.path);
      return Result<CreatedFile>.success(
        CreatedFile(path: path, token: _tokenFor(destination)),
      );
    } on Object catch (error) {
      // The name was reserved above, so what is there is this call's own
      // empty file.
      _deleteQuietly(destination);
      _deleteQuietly(staged);
      return Result<CreatedFile>.failure(mapFileSystemError(error));
    }
  }

  /// Deletes [file] if it is there, without letting that hide another error.
  void _deleteQuietly(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException {
      // The failure that led here is the one worth reporting.
    }
  }

  @override
  Future<Result<void>> deleteCreated(CreatedFile created) async {
    try {
      final file = _fileFor(created.path);
      if (file.existsSync() && _tokenFor(file) == created.token) {
        await file.delete();
      }
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  /// Tells the file now at a path from any other that could be put there.
  ///
  /// Size and modification time, because `dart:io` exposes no file identity.
  String _tokenFor(File file) {
    final stat = file.statSync();
    return '${stat.size}:${stat.modified.microsecondsSinceEpoch}';
  }

  @override
  Future<Result<String>> materialise(LibraryPath path) async {
    final file = _fileFor(path);
    // Nothing to materialise: the file already has a path every plugin can
    // read. The Android store is where this method earns its keep.
    if (!file.existsSync()) {
      return const Result<String>.failure(Failure.notFound());
    }
    return Result<String>.success(file.path);
  }

  @override
  Future<Result<void>> releaseMaterialised(LibraryPath path) async =>
      // A no-op: nothing was copied, so there is nothing to release.
      const Result<void>.success(null);

  @override
  Future<Result<void>> rename(LibraryPath from, LibraryPath to) async {
    try {
      final source = _fileFor(from);
      if (!source.existsSync()) {
        return const Result<void>.failure(Failure.notFound());
      }

      final destination = _fileFor(to);
      destination.parent.createSync(recursive: true);
      await source.rename(destination.path);
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<void>> delete(LibraryPath path) async {
    try {
      final file = _fileFor(path);
      if (file.existsSync()) await file.delete();
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  /// Deletes the file at [path] only if [isUnchanged] accepts its bytes.
  ///
  /// Returns whether it was deleted; false when there was no file, when
  /// [isUnchanged] refused it or could not read it, and when its name is so
  /// long that there is no name left to hold it under. A file that cannot be
  /// examined safely is kept, and that is an answer, not an error.
  ///
  /// For removing a file the caller put there earlier, from a folder other
  /// devices write into. Reading the file and then calling [delete] leaves a
  /// gap: a file that arrives under the name in between is the one deleted.
  /// Here the file is first moved out from under its name, in one step, and
  /// [isUnchanged] is shown the moved file — so the bytes it judges are the
  /// bytes that are deleted, and anything written to the name afterwards is a
  /// different file this never touches.
  ///
  /// A file that is refused goes back under its name. If something has taken
  /// the name meanwhile it goes beside it under the next free one, because
  /// neither may replace the other.
  ///
  /// This guards against writers that address the name. One that holds the
  /// file open, or follows it when it is renamed, still reaches the bytes
  /// while they are examined; nothing a path-based store can do prevents it.
  Future<Result<bool>> deleteIfUnchanged(
    LibraryPath path, {
    required Future<bool> Function(File file) isUnchanged,
  }) async {
    final File original;
    final File setAside;
    try {
      original = _fileFor(path);
      final heldName =
          '.docscanly-held-${DateTime.now().microsecondsSinceEpoch}-'
          '${path.fileName}';
      if (utf8.encode(heldName).length > _maximumNameBytes) {
        return const Result<bool>.success(false);
      }
      setAside = File('${original.parent.path}/$heldName');
      original.renameSync(setAside.path);
    } on PathNotFoundException {
      return const Result<bool>.success(false);
    } on Object catch (error) {
      return Result<bool>.failure(mapFileSystemError(error));
    }

    var unchanged = false;
    try {
      unchanged = await isUnchanged(setAside);
    } on Object {
      // Not shown to be unchanged, so it is kept.
    }

    try {
      if (unchanged) {
        setAside.deleteSync();
        return const Result<bool>.success(true);
      }
    } on Object catch (error) {
      // Still there, and must not stay where no listing shows it. If putting
      // it back fails as well, the next start does it.
      try {
        _putBack(setAside, original);
      } on FileSystemException {
        // The failure that led here is the one worth reporting.
      }
      return Result<bool>.failure(mapFileSystemError(error));
    }

    try {
      _putBack(setAside, original);
      return const Result<bool>.success(false);
    } on Object catch (error) {
      return Result<bool>.failure(mapFileSystemError(error));
    }
  }

  /// Returns [setAside] to the library as [original], replacing nothing.
  ///
  /// Under the next free name when [original]'s has been taken, numbered the
  /// way a second document of the same name always is.
  void _putBack(File setAside, File original) {
    final name = original.path.split(Platform.pathSeparator).last;
    final taken = <String>{};
    for (var attempt = 0; attempt < _maximumPutBackAttempts; attempt++) {
      final target = File(
        '${original.parent.path}/${LibraryPath.deduplicate(name, taken)}',
      );
      try {
        // Takes the name in one step that fails if anything has it, as
        // [createFile] does: a rename alone would replace what is there.
        target.createSync(exclusive: true);
      } on PathExistsException {
        taken.add(target.path.split(Platform.pathSeparator).last);
        continue;
      }
      try {
        setAside.renameSync(target.path);
        return;
      } on Object {
        // The name was reserved above, so what is there is the empty file
        // from this call.
        _deleteQuietly(target);
        rethrow;
      }
    }
    throw const FileSystemException('no free name to put the file back under');
  }

  @override
  Future<Result<bool>> exists(LibraryPath path) async {
    try {
      return Result<bool>.success(_fileFor(path).existsSync());
    } on Object catch (error) {
      return Result<bool>.failure(mapFileSystemError(error));
    }
  }

  @override
  Future<Result<int>> totalBytes() async {
    try {
      if (!_root.existsSync()) return const Result<int>.success(0);

      var total = 0;
      await for (final entity in _root.list(recursive: true)) {
        if (entity is File) total += await entity.length();
      }
      return Result<int>.success(total);
    } on Object catch (error) {
      return Result<int>.failure(mapFileSystemError(error));
    }
  }

  /// The directory for [folders], without creating it.
  Directory _directoryFor(List<String> folders) =>
      folders.isEmpty ? _root : Directory([_root.path, ...folders].join('/'));

  /// The file at [path], without creating it.
  File _fileFor(LibraryPath path) =>
      File([_root.path, ...path.folders, path.fileName].join('/'));

  Directory _trashContainer(String trashId) =>
      Directory('${_root.path}/$publicTrashFolderName/$trashId');

  Directory _trashPayload(String trashId) =>
      Directory('${_trashContainer(trashId).path}/payload');

  Future<void> _removeTrashContainerIfEmpty(String trashId) async {
    final payload = _trashPayload(trashId);
    if (payload.existsSync() && payload.listSync().isEmpty) {
      await _trashContainer(trashId).delete(recursive: true);
    }
  }

  /// Builds an entry for [entity], or null when it should not be listed.
  ///
  /// Dot-files are skipped: they are the platform's own bookkeeping — the
  /// `.DS_Store` an iOS file provider leaves behind, for one — and surfacing
  /// them as documents would put junk in the user's library.
  PublicEntry? _entryFor(FileSystemEntity entity, List<String> folders) {
    final name = entity.path.split(Platform.pathSeparator).last;
    if (name.startsWith('.')) return null;

    if (entity is Directory) {
      return PublicEntry(
        kind: PublicEntryKind.folder,
        name: name,
        folders: List.unmodifiable(folders),
      );
    }
    if (entity is File) {
      // Synchronous by design: the async form spawns a worker per call, and a
      // recursive walk of a large library makes one call per file. See
      // `avoid_slow_async_io`, which recommends exactly this.
      final stat = entity.statSync();
      return PublicEntry(
        kind: PublicEntryKind.file,
        name: name,
        folders: List.unmodifiable(folders),
        sizeBytes: stat.size,
        modifiedAt: stat.modified,
      );
    }
    // A link or a socket: not something the library can represent.
    return null;
  }

  /// The first segment of [folders] that is not a legal name, or null.
  String? _firstInvalidSegment(List<String> folders) {
    for (final folder in folders) {
      if (!LibraryPath.isValidName(folder)) return folder;
    }
    return null;
  }
}

/// Maps a filesystem error onto the project's failure vocabulary.
///
/// A full disk is distinguished from other I/O errors because the specs require
/// a specific message and a "free up space" recovery for it, which a generic
/// storage failure cannot offer. Shared with the Android store, whose channel
/// surfaces the same errno.
Failure mapFileSystemError(Object error) {
  if (error is InvalidLibraryPath) {
    return Failure.validation(
      issue: ValidationIssue.illegalName,
      debugDetail: '$error',
    );
  }
  if (error is FileSystemException) {
    // errno 28 (ENOSPC) on both Android and iOS.
    if (error.osError?.errorCode == 28) {
      return Failure.storageFull(debugDetail: '$error');
    }
    // errno 2 (ENOENT): the file was removed between the check and the use,
    // which happens routinely now that the folder is user-visible.
    if (error.osError?.errorCode == 2) {
      return Failure.notFound(debugDetail: '$error');
    }
    return Failure.storage(debugDetail: '$error');
  }
  return Failure.unexpected(debugDetail: '$error');
}
