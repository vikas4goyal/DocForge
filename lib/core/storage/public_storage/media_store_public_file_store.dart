/// A [PublicFileStore] over Android's MediaStore.
///
/// Scoped storage forbids writing arbitrary paths into shared `Documents/`, so
/// every operation crosses a [MediaStoreChannel] and files are addressed by
/// content URI rather than by path. Since `pdfrx`, `pdf_manipulator` and
/// `printing` all require a real path, `materialise` copies an item into the
/// cache and hands back the copy — see `design.md` D3.
library;

import 'dart:convert';
import 'dart:io';

import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/media_store_channel.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';

/// Asks the user for access to shared storage.
///
/// Succeeds when access was granted and otherwise carries the failure to show,
/// which says whether asking again can help or only system settings can.
typedef StoragePermissionRequest = Future<Result<void>> Function();

/// What MediaStore reports about a document, as far as telling one version of
/// it from another goes. Both fields are null for a document it does not list.
typedef _SourceStamp = ({int? sizeBytes, DateTime? modifiedAt});

/// The user-visible library folder, backed by MediaStore.
class MediaStorePublicFileStore implements PublicFileStore {
  /// Creates a store over [channel], caching materialised copies in
  /// [cacheDirectory].
  MediaStorePublicFileStore({
    required this.channel,
    required this.cacheDirectory,
    this.requestStoragePermission,
    this.collection = defaultCollection,
    this.libraryFolderName = defaultLibraryFolderName,
    this.materialisedCacheLimit = defaultMaterialisedCacheLimit,
  });

  /// The shared collection the library folder sits in.
  static const defaultCollection = 'Documents';

  /// The name of the library folder as the user sees it in a file manager.
  static const defaultLibraryFolderName = 'DocScanly';

  /// How many materialised copies are kept before the oldest is evicted.
  ///
  /// A cap rather than unbounded growth: a session of opening documents would
  /// otherwise leave a cached copy of every one of them, which on a large
  /// library is most of the library duplicated.
  static const defaultMaterialisedCacheLimit = 8;

  /// The bridge to the Android host.
  ///
  /// Injected rather than constructed here so a test can assert exactly which
  /// MediaStore arguments were sent without a device.
  final MediaStoreChannel channel;

  /// Where copies made by `materialise` are written.
  final Directory cacheDirectory;

  /// Asks the user for storage access on the devices that need it.
  ///
  /// Injected rather than calling the permission plugin here, so this store
  /// stays testable without a platform binding. Only ever called on Android 9
  /// and earlier; see [initialise].
  final StoragePermissionRequest? requestStoragePermission;

  /// The shared collection, e.g. `Documents`.
  final String collection;

  /// The library folder's name.
  final String libraryFolderName;

  /// The materialised-copy cache limit.
  final int materialisedCacheLimit;

  /// Paths materialised so far, least recently used first.
  ///
  /// An instance field rather than a static, so two stores in a test cannot
  /// interfere and nothing here is global mutable state.
  final List<LibraryPath> _materialised = [];

  /// How many callers are holding the materialised copy of each path.
  ///
  /// One document has one copy, and several things read it at once: the
  /// viewer keeps it for as long as the document is open while a thumbnail
  /// or a page render borrows it for a moment. Without a count, the first of
  /// them to finish deleted the copy the others were still reading.
  ///
  /// A count outlives the copy it was taken on. A release names only the
  /// path, so when a copy was evicted or dropped and its count forgotten, the
  /// late release of whoever had held it was taken for the newer reader's and
  /// deleted the copy that reader had just been given.
  final Map<LibraryPath, int> _holders = {};

  /// Copies being made right now, by path.
  ///
  /// Two callers that ask for the same document together share one copy
  /// rather than each writing the same file.
  final Map<LibraryPath, Future<void>> _copying = {};

  /// What the document looked like when its cached copy was made, for the
  /// paths whose copy is taken to hold the document's current bytes.
  ///
  /// Kept so the copy can be checked against the document before it is shared:
  /// another app can save over a PDF in the shared folder, and nothing tells
  /// this one that it did.
  final Map<LibraryPath, _SourceStamp> _current = {};

  /// Paths whose document changed while a copy of it was being made.
  ///
  /// That copy may hold the bytes from before the change, so it is not
  /// recorded as current, and nobody who asks after the change shares it.
  final Set<LibraryPath> _changedWhileCopying = {};

  /// Numbers the working files copies are first written to.
  int _copySequence = 0;

  /// Whether this device refused a nested `RELATIVE_PATH`.
  ///
  /// Latched after the first refusal so the fallback is taken directly rather
  /// than re-attempting the nested insert on every later save. Some OEM builds
  /// reject an insert naming a folder below the collection; the specs require
  /// the document be saved flat in that case rather than the save failing.
  bool _nestedFoldersUnsupported = false;

  /// Whether this device is known not to support nested folders.
  ///
  /// Exposed so the presentation layer can tell the user where a file actually
  /// landed, which the specs require.
  bool get nestedFoldersUnsupported => _nestedFoldersUnsupported;

  @override
  Future<Result<void>> initialise() async {
    // Before anything touches the folder: on the devices that need the
    // permission, the migration and the folder creation below both go through
    // the filesystem and would fail without it.
    final access = await _ensureStorageAccess();
    if (access.isFailure) return access;

    return _guard(() async {
      await channel.migrateLegacyLibrary();
      await channel.createFolder(_relativePathFor(const []));
    });
  }

  /// Makes sure the library folder can be reached at all.
  ///
  /// Android 9 and earlier reach the folder through the filesystem, which
  /// needs the legacy storage permission granted at runtime. Nothing used to
  /// ask for it, so on those devices every save and every listing failed with
  /// a storage error that named no cause. Android 10 and later need no
  /// permission: the host answers that none is missing and the user is never
  /// asked.
  Future<Result<void>> _ensureStorageAccess() async {
    try {
      if (!await channel.needsStoragePermission()) {
        return const Result<void>.success(null);
      }

      final request = requestStoragePermission;
      if (request == null) {
        // Nobody to ask. Reported as the refusal it amounts to, so the caller
        // sees why the library is unreachable rather than a bare I/O error
        // from the first operation that tries to use it.
        return const Result<void>.failure(
          Failure.permission(
            kind: PermissionKind.files,
            debugDetail: 'storage permission is missing and cannot be asked',
          ),
        );
      }

      return await request();
    } on Object catch (error) {
      return Result<void>.failure(mapMediaStoreError(error));
    }
  }

  @override
  Future<Result<List<PublicEntry>>> list(List<String> folders) => _guardValue(
    () async {
      final items = await channel.list(_relativePathFor(folders));
      final folderNames = await channel.listFolders(_relativePathFor(folders));

      return [
        for (final name in folderNames)
          if (name != publicTrashFolderName)
            PublicEntry(
              kind: PublicEntryKind.folder,
              name: name,
              folders: List.unmodifiable(folders),
            ),
        for (final item in items)
          if (!item.displayName.startsWith('.'))
            PublicEntry(
              kind: PublicEntryKind.file,
              name: item.displayName,
              folders: List.unmodifiable(folders),
              sizeBytes: item.sizeBytes,
              modifiedAt: item.modifiedAt,
            ),
      ];
    },
  );

  @override
  Future<Result<List<PublicEntry>>> listRecursive(List<String> folders) =>
      _guardValue(() async {
        final items = await channel.list(
          _relativePathFor(folders),
          recursive: true,
        );

        final entries = <PublicEntry>[];
        final seenFolders = <String>{};

        for (final item in items) {
          if (item.displayName.startsWith('.')) continue;

          final segments = _segmentsOf(item.relativePath);
          if (folders.isEmpty && segments.contains(publicTrashFolderName)) {
            continue;
          }
          entries.add(
            PublicEntry(
              kind: PublicEntryKind.file,
              name: item.displayName,
              folders: List.unmodifiable(segments),
              sizeBytes: item.sizeBytes,
              modifiedAt: item.modifiedAt,
            ),
          );

          // MediaStore has no folder rows, so every ancestor is inferred from
          // the paths of the files inside it. Without this a nested folder
          // would never appear in the reconciler's view of the tree.
          for (var depth = folders.length; depth < segments.length; depth++) {
            final parents = segments.sublist(0, depth);
            final name = segments[depth];
            if (seenFolders.add([...parents, name].join('/'))) {
              entries.add(
                PublicEntry(
                  kind: PublicEntryKind.folder,
                  name: name,
                  folders: List.unmodifiable(parents),
                ),
              );
            }
          }
        }

        // An empty folder has no file to infer it from, but it is still a real
        // directory the user can open and move things into. Walk the
        // directories themselves too, so it is listed like any other folder.
        final pending = [folders];
        while (pending.isNotEmpty) {
          final parents = pending.removeLast();
          final names = await channel.listFolders(_relativePathFor(parents));
          for (final name in names) {
            if (name.startsWith('.') || name == publicTrashFolderName) {
              continue;
            }
            final path = [...parents, name];
            if (seenFolders.add(path.join('/'))) {
              entries.add(
                PublicEntry(
                  kind: PublicEntryKind.folder,
                  name: name,
                  folders: List.unmodifiable(parents),
                ),
              );
            }
            pending.add(path);
          }
        }

        return entries;
      });

  @override
  Future<Result<PublicTreeInventory>> inventory({
    LibraryPath? file,
    List<String>? folder,
  }) {
    if ((file == null) == (folder == null)) {
      return Future.value(
        const Result<PublicTreeInventory>.failure(
          Failure.validation(
            issue: ValidationIssue.illegalName,
            debugDetail: 'choose exactly one inventory target',
          ),
        ),
      );
    }
    return _guardValue(() async {
      if (file != null) {
        final items = await channel.list(_relativePathFor(file.folders));
        final item = items
            .where((row) => row.displayName == file.fileName)
            .firstOrNull;
        if (item == null) {
          throw const MediaStoreException('not_found', 'file is absent');
        }
        final isPdf = file.fileName.toLowerCase().endsWith('.pdf');
        return PublicTreeInventory(
          documentCount: isPdf ? 1 : 0,
          otherFileCount: isPdf ? 0 : 1,
          sizeInBytes: item.sizeBytes,
        );
      }
      final items = await channel.list(
        _relativePathFor(folder!),
        recursive: true,
      );
      var documents = 0;
      var others = 0;
      var bytes = 0;
      final descendantFolders = <String>{};
      for (final item in items) {
        item.displayName.toLowerCase().endsWith('.pdf')
            ? documents++
            : others++;
        bytes += item.sizeBytes;
        final segments = _segmentsOf(item.relativePath);
        for (var depth = folder.length + 1; depth <= segments.length; depth++) {
          descendantFolders.add(segments.take(depth).join('/'));
        }
      }
      return PublicTreeInventory(
        documentCount: documents,
        otherFileCount: others,
        folderCount: descendantFolders.length,
        sizeInBytes: bytes,
      );
    });
  }

  @override
  Future<Result<void>> moveFileToTrash(String trashId, LibraryPath path) =>
      _guard(() async {
        final payload = _trashPayloadFolders(trashId);
        await channel.createFolder(_relativePathFor(payload));
        await channel.moveFile(
          fromRelativePath: _relativePathFor(_effectiveFolders(path.folders)),
          fromDisplayName: path.fileName,
          toRelativePath: _relativePathFor(payload),
          toDisplayName: path.fileName,
        );
        await _dropMaterialised(path);
      });

  @override
  Future<Result<void>> moveFolderToTrash(
    String trashId,
    List<String> folders,
  ) => _guard(() async {
    final payload = _trashPayloadFolders(trashId);
    await channel.createFolder(_relativePathFor(payload));
    await channel.moveFolder(
      _relativePathFor(folders),
      _relativePathFor([...payload, folders.last]),
    );
  });

  @override
  Future<Result<void>> restoreFileFromTrash(
    String trashId,
    String originalName,
    LibraryPath destination,
  ) => _guard(
    () => channel.moveFile(
      fromRelativePath: _relativePathFor(_trashPayloadFolders(trashId)),
      fromDisplayName: originalName,
      toRelativePath: _relativePathFor(destination.folders),
      toDisplayName: destination.fileName,
    ),
  );

  @override
  Future<Result<void>> restoreFolderFromTrash(
    String trashId,
    String originalName,
    List<String> destinationFolders,
  ) => _guard(
    () => channel.moveFolder(
      _relativePathFor([..._trashPayloadFolders(trashId), originalName]),
      _relativePathFor(destinationFolders),
    ),
  );

  @override
  Future<Result<void>> purgeTrashPayload(String trashId) => _guard(
    () => channel.deleteFolder(
      _relativePathFor([publicTrashFolderName, trashId]),
    ),
  );

  @override
  Future<Result<bool>> trashPayloadExists(String trashId) =>
      _guardValue(() async {
        final root = _relativePathFor([publicTrashFolderName, trashId]);
        final files = await channel.list(root, recursive: true);
        final folders = await channel.listFolders(root);
        return files.isNotEmpty || folders.isNotEmpty;
      });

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

    return _guard(() async {
      try {
        await channel.createFolder(_relativePathFor(folders));
      } on MediaStoreException catch (error) {
        if (!error.isNestedFolderUnsupported || folders.isEmpty) rethrow;
        // The device will not create a folder below the collection. Latch it
        // and succeed: the specs require the document to be saved flat with
        // its intended folder kept in the index, not the operation to fail.
        _nestedFoldersUnsupported = true;
      }
    });
  }

  @override
  Future<Result<void>> deleteFolder(List<String> folders) =>
      _guard(() => channel.deleteFolder(_relativePathFor(folders)));

  @override
  Future<Result<void>> renameFolder(List<String> folders, String newName) {
    if (!LibraryPath.isValidName(newName)) {
      return Future.value(
        Result<void>.failure(
          Failure.validation(
            issue: ValidationIssue.illegalName,
            debugDetail: 'illegal folder name "$newName"',
          ),
        ),
      );
    }
    if (folders.isEmpty) {
      return Future.value(
        const Result<void>.failure(
          Failure.validation(
            issue: ValidationIssue.illegalName,
            debugDetail: 'the library root cannot be renamed',
          ),
        ),
      );
    }

    return _guard(
      () => channel.renameFolder(_relativePathFor(folders), newName),
    );
  }

  @override
  Future<Result<void>> moveFolder(List<String> from, List<String> toParent) {
    if (from.isEmpty || _nestedFoldersUnsupported) {
      // With the flat fallback there are no real folders to relocate; with an
      // empty source the request would move the whole library into itself.
      return Future.value(
        const Result<void>.failure(
          Failure.validation(
            issue: ValidationIssue.illegalName,
            debugDetail: 'folder cannot be moved on this device',
          ),
        ),
      );
    }
    // The native side renames the directory and then re-points every indexed
    // row's RELATIVE_PATH, the same mechanism Trash uses for a folder tree.
    // It does not rewrite file contents, so DATE_MODIFIED — and with it the
    // documents' content revisions — are unaffected.
    return _guard(
      () => channel.moveFolder(
        _relativePathFor(from),
        _relativePathFor([...toParent, from.last]),
      ),
    );
  }

  @override
  Future<Result<String>> writeFile(LibraryPath path, String sourcePath) =>
      _guardValue(() async {
        final folders = _effectiveFolders(path.folders);
        await channel.writeFile(
          relativePath: _relativePathFor(folders),
          displayName: path.fileName,
          sourcePath: sourcePath,
        );
        // Whatever copy is cached holds the bytes from before this write. A
        // caller still holding it keeps reading it until it is replaced, but
        // nobody may be handed it as the document's contents again.
        _markMaterialisedOutdated(path);
        // The caller gets a readable path, exactly as the filesystem store
        // would return, so no consumer has to know which store it holds.
        final materialised = await materialise(path);
        // A write is not a reader. Nobody releases this copy, so a hold kept
        // for it would have every later reader share it for as long as it
        // stayed cached, and miss a change another app made to the document.
        if (materialised.isSuccess) _giveBackHold(path);
        return materialised.valueOrNull ?? sourcePath;
      });

  @override
  Future<Result<CreatedFile>> createFile(LibraryPath path, String sourcePath) =>
      _guardValue(() async {
        final created = await channel.createFile(
          relativePath: _relativePathFor(_effectiveFolders(path.folders)),
          displayName: path.fileName,
          sourcePath: sourcePath,
        );
        return CreatedFile(
          path: LibraryPath.raw(
            folders: path.folders,
            fileName: created.displayName,
          ),
          token: created.token,
        );
      });

  @override
  Future<Result<void>> deleteCreated(CreatedFile created) => _guard(() async {
    await channel.deleteCreatedFile(
      relativePath: _relativePathFor(_effectiveFolders(created.path.folders)),
      displayName: created.path.fileName,
      token: created.token,
    );
    await _dropMaterialised(created.path);
  });

  @override
  Future<Result<String>> materialise(LibraryPath path) => _guardValue(() async {
    final destination = _cachePathFor(path);
    // Counted before the copy is awaited, so a release by another holder in
    // the meantime cannot take the count to zero and delete the copy this
    // caller is about to be given.
    _holders[path] = (_holders[path] ?? 0) + 1;
    try {
      await _ensureCopied(path, destination);
    } on Object {
      // A copy that failed leaves no hold behind.
      final holders = _holders[path];
      if (holders != null && holders > 1) {
        _holders[path] = holders - 1;
      } else {
        _holders.remove(path);
      }
      rethrow;
    }

    _materialised
      ..remove(path)
      ..add(path);
    await _evictMaterialisedBeyondLimit();

    return destination;
  });

  /// Makes sure [destination] holds the current bytes of [path].
  ///
  /// Does nothing when a copy is already held and still current: copying
  /// again would rewrite a file another caller has open. A copy another
  /// caller is making right now is waited for and shared.
  Future<void> _ensureCopied(LibraryPath path, String destination) async {
    while (true) {
      final copying = _copying[path];
      if (copying == null) break;
      // Started before the document last changed: wait for it to finish, then
      // look again rather than take bytes that may be the old ones.
      final outdated = _changedWhileCopying.contains(path);
      try {
        await copying;
      } on Object {
        if (!outdated) rethrow;
      }
      if (!outdated) return;
    }

    // Registered before anything is awaited, the check included, so a second
    // caller arriving meanwhile waits for this one instead of starting its
    // own.
    final copy = _copyUnlessCurrent(path, destination);
    _copying[path] = copy;
    try {
      await copy;
    } finally {
      _copying.removeWhere((_, running) => identical(running, copy));
    }
  }

  /// Copies [path] to [destination] unless the copy there is still current.
  Future<void> _copyUnlessCurrent(LibraryPath path, String destination) async {
    _SourceStamp? stamp;
    do {
      // Read before the copy, never after: a document changed between the two
      // is then copied once more than needed, rather than its old bytes being
      // recorded as what the new version looks like.
      stamp = await _stampOf(path);
      // Changed by this app while it was being looked at: look again, so the
      // stamp describes what is about to be copied.
    } while (_changedWhileCopying.remove(path));

    // The file is checked as well as the record: the cache directory is the
    // operating system's to clear whenever it is short of space.
    if (stamp != null &&
        _current[path] == stamp &&
        File(destination).existsSync()) {
      return;
    }
    await _copyToCache(path, destination, stamp);
  }

  /// What MediaStore reports for [path] now, or null when it cannot say.
  Future<_SourceStamp?> _stampOf(LibraryPath path) async {
    try {
      final item = await channel.stat(
        relativePath: _relativePathFor(_effectiveFolders(path.folders)),
        displayName: path.fileName,
      );
      return (sizeBytes: item?.sizeBytes, modifiedAt: item?.modifiedAt);
    } on Object {
      // Not being able to ask is no reason to refuse the document. The copy
      // is made and simply never shared.
      return null;
    }
  }

  /// Copies [path] out of MediaStore to [destination].
  ///
  /// Written beside the destination and renamed over it, so a reader that has
  /// the previous copy open keeps reading that one whole. Writing straight
  /// onto the name emptied the file under it first.
  ///
  /// [stamp] is what the document looked like just before, or null when that
  /// could not be read, in which case the copy is not recorded as current.
  Future<void> _copyToCache(
    LibraryPath path,
    String destination,
    _SourceStamp? stamp,
  ) async {
    final working = File(
      '${File(destination).parent.path}/.copy-${_copySequence++}',
    );
    try {
      working.parent.createSync(recursive: true);
      await channel.copyToCache(
        relativePath: _relativePathFor(_effectiveFolders(path.folders)),
        displayName: path.fileName,
        destinationPath: working.path,
      );
      await working.rename(destination);
      if (_changedWhileCopying.remove(path) || stamp == null) {
        _current.remove(path);
      } else {
        _current[path] = stamp;
      }
    } on Object {
      _changedWhileCopying.remove(path);
      try {
        if (working.existsSync()) working.deleteSync();
        final folder = working.parent;
        if (folder.existsSync() && folder.listSync().isEmpty) {
          folder.deleteSync();
        }
      } on FileSystemException {
        // The copy's own failure is the one worth reporting.
      }
      rethrow;
    }
  }

  @override
  Future<Result<void>> releaseMaterialised(LibraryPath path) async {
    final holders = _holders[path];
    // Nothing of this store's is cached there and nobody is counted as
    // holding it: never materialised, or already given back. There is
    // nothing this caller is owed, so nothing is deleted.
    if (holders == null && !_materialised.contains(path)) {
      return const Result<void>.success(null);
    }
    if (holders != null && holders > 1) {
      // Somebody else is still reading the copy.
      _holders[path] = holders - 1;
      return const Result<void>.success(null);
    }

    _holders.remove(path);
    _materialised.remove(path);
    _current.remove(path);
    try {
      await _deleteCached(path);
      return const Result<void>.success(null);
    } on Object catch (error) {
      // A cache copy that will not delete is not worth failing an operation
      // for: the OS reclaims the cache directory under pressure anyway.
      return Result<void>.failure(Failure.storage(debugDetail: '$error'));
    }
  }

  /// Takes back the hold a [materialise] made, leaving the copy cached.
  ///
  /// With nobody left holding it the copy is no longer trusted as current:
  /// the next reader copies the document afresh.
  void _giveBackHold(LibraryPath path) {
    final holders = _holders[path];
    if (holders != null && holders > 1) {
      _holders[path] = holders - 1;
    } else {
      _holders.remove(path);
      _current.remove(path);
    }
  }

  /// Records that the cached copy of [path] no longer matches the document.
  ///
  /// The copy itself is left in place for whoever is reading it; the next
  /// [materialise] replaces it.
  void _markMaterialisedOutdated(LibraryPath path) {
    _current.remove(path);
    if (_copying.containsKey(path)) _changedWhileCopying.add(path);
  }

  /// Forgets and deletes the cached copy of [path], however many hold it.
  ///
  /// For when the document is no longer at [path] at all: renamed, deleted or
  /// moved to Trash. The holds stay counted, because each holder still lets go
  /// once. Forgetting them let the first of those late releases delete the
  /// copy of a different document that had taken the path, under whoever had
  /// just opened it.
  Future<void> _dropMaterialised(LibraryPath path) async {
    _markMaterialisedOutdated(path);
    _materialised.remove(path);
    try {
      await _deleteCached(path);
    } on FileSystemException {
      // The operation that led here succeeded; a cache copy that will not
      // delete must not turn it into a failure.
    }
  }

  @override
  Future<Result<void>> rename(LibraryPath from, LibraryPath to) => _guard(
    () async {
      await channel.moveFile(
        fromRelativePath: _relativePathFor(_effectiveFolders(from.folders)),
        fromDisplayName: from.fileName,
        toRelativePath: _relativePathFor(_effectiveFolders(to.folders)),
        toDisplayName: to.fileName,
      );
      // The cached copy is now named after a file that no longer exists there.
      await _dropMaterialised(from);
    },
  );

  @override
  Future<Result<void>> delete(LibraryPath path) => _guard(() async {
    await channel.deleteFile(
      relativePath: _relativePathFor(_effectiveFolders(path.folders)),
      displayName: path.fileName,
    );
    await _dropMaterialised(path);
  });

  @override
  Future<Result<bool>> exists(LibraryPath path) => _guardValue(
    () => channel.exists(
      relativePath: _relativePathFor(_effectiveFolders(path.folders)),
      displayName: path.fileName,
    ),
  );

  @override
  Future<Result<int>> totalBytes() => _guardValue(() async {
    final items = await channel.list(
      _relativePathFor(const []),
      recursive: true,
    );
    return items.fold<int>(0, (total, item) => total + item.sizeBytes);
  });

  /// The MediaStore `RELATIVE_PATH` for [folders], with a trailing separator.
  String _relativePathFor(List<String> folders) =>
      '${[collection, libraryFolderName, ...folders].join('/')}/';

  /// Splits a MediaStore relative path back into library folder segments.
  List<String> _segmentsOf(String relativePath) {
    final parts = [
      for (final part in relativePath.split('/'))
        if (part.isNotEmpty) part,
    ];
    // Drop the collection and the library folder; what remains addresses the
    // entry inside the library, which is all a LibraryPath may carry.
    return parts.length <= 2 ? const [] : parts.sublist(2);
  }

  /// The folders to write to, honouring the flat fallback.
  ///
  /// When the device refused a nested folder, everything is written into the
  /// library root; the folder the user chose is still recorded in the index, so
  /// the dashboard shows the document where they put it.
  List<String> _effectiveFolders(List<String> folders) =>
      _nestedFoldersUnsupported ? const [] : folders;

  List<String> _trashPayloadFolders(String trashId) => [
    publicTrashFolderName,
    trashId,
    'payload',
  ];

  /// Where a materialised copy of [path] lives.
  ///
  /// Each document gets a folder of its own, named from a hash of its full
  /// relative path, holding the copy under the document's real file name.
  ///
  /// The folder used to be a single flat name made by replacing every
  /// character outside ASCII letters and digits with an underscore. That gave
  /// two different documents the same copy whenever their names differed only
  /// in the replaced characters: `A B.pdf` and `A_B.pdf`, or any two titles of
  /// the same length written in a non-Latin script. Opening one could then
  /// show, or delete, the other's bytes. It also flattened the whole path into
  /// one file name, which a deep folder could push past the length a file name
  /// may have.
  String _cachePathFor(LibraryPath path) =>
      '${cacheDirectory.path}/materialised/'
      '${_cacheKeyFor(path.relative)}/${path.fileName}';

  /// A fixed-length key for [relative]: 64-bit FNV-1a over its UTF-8 bytes.
  ///
  /// Not cryptographic and does not need to be. The key only has to keep
  /// different paths apart, and the copy inside is still named after the
  /// document.
  static String _cacheKeyFor(String relative) {
    // The offset basis and prime are the standard FNV-1a 64-bit constants,
    // split so that neither literal exceeds what a web-compiled integer holds
    // (this file is Android-only, but the analyzer checks it everywhere).
    var hash = (0xcbf29ce4 << 32) | 0x84222325;
    const prime = (0x00000100 << 32) | 0x000001b3;
    for (final byte in utf8.encode(relative)) {
      hash ^= byte;
      hash *= prime;
    }
    // Written as two unsigned halves: the whole value is a signed 64-bit
    // integer, so half of all keys would otherwise print with a minus sign.
    final high = (hash >> 32) & 0xffffffff;
    final low = hash & 0xffffffff;
    return high.toRadixString(16).padLeft(8, '0') +
        low.toRadixString(16).padLeft(8, '0');
  }

  /// Deletes the materialised copy of [path], and its folder once empty.
  Future<void> _deleteCached(LibraryPath path) async {
    final file = File(_cachePathFor(path));
    if (file.existsSync()) await file.delete();
    final folder = file.parent;
    if (folder.existsSync() && folder.listSync().isEmpty) {
      await folder.delete();
    }
  }

  /// Deletes the oldest materialised copies beyond the cache limit.
  ///
  /// Held or not. Some callers keep a document open and never release it, and
  /// if a hold could pin a copy the cache would grow to a copy of everything
  /// opened in the session. An evicted path's holds stay counted all the same:
  /// forgotten, the evicted holder's eventual release deleted the copy made
  /// for whoever opened the document next.
  Future<void> _evictMaterialisedBeyondLimit() async {
    while (_materialised.length > materialisedCacheLimit) {
      final oldest = _materialised.removeAt(0);
      _current.remove(oldest);
      await _deleteCached(oldest);
    }
  }

  /// The first segment of [folders] that is not a legal name, or null.
  String? _firstInvalidSegment(List<String> folders) {
    for (final folder in folders) {
      if (!LibraryPath.isValidName(folder)) return folder;
    }
    return null;
  }

  /// Runs [action], mapping any platform refusal onto a [Failure].
  ///
  /// Everything run through here changes the library: a move, a delete, a
  /// rename, of a document or of a whole folder. Afterwards no cached copy is
  /// taken to be current, whether the change succeeded or stopped part-way.
  /// A folder that is moved away and a new document saved under its old path
  /// would otherwise be opened as the copy still held of the earlier one. The
  /// copies stay where they are for whoever is reading them; the next
  /// [materialise] of each simply copies again.
  Future<Result<void>> _guard(Future<void> Function() action) async {
    try {
      await action();
      return const Result<void>.success(null);
    } on Object catch (error) {
      return Result<void>.failure(mapMediaStoreError(error));
    } finally {
      _current.clear();
      _changedWhileCopying.addAll(_copying.keys);
    }
  }

  /// Runs [action] and wraps its value, mapping any platform refusal.
  Future<Result<T>> _guardValue<T>(Future<T> Function() action) async {
    try {
      return Result<T>.success(await action());
    } on Object catch (error) {
      return Result<T>.failure(mapMediaStoreError(error));
    }
  }
}

/// Maps a MediaStore or I/O error onto the project's failure vocabulary.
///
/// Kept beside the store rather than inside the channel so the channel stays a
/// transport concern and the failure vocabulary stays a domain one.
Failure mapMediaStoreError(Object error) {
  if (error is MediaStoreException) {
    if (error.isStorageFull) {
      return Failure.storageFull(debugDetail: '$error');
    }
    if (error.isNotFound) {
      return Failure.notFound(debugDetail: '$error');
    }
    if (error.isAlreadyExists) {
      return Failure.validation(
        issue: ValidationIssue.duplicateDocumentName,
        debugDetail: '$error',
      );
    }
    return Failure.storage(debugDetail: '$error');
  }
  if (error is InvalidLibraryPath) {
    return Failure.validation(
      issue: ValidationIssue.illegalName,
      debugDetail: '$error',
    );
  }
  if (error is FileSystemException) {
    if (error.osError?.errorCode == 28) {
      return Failure.storageFull(debugDetail: '$error');
    }
    return Failure.storage(debugDetail: '$error');
  }
  return Failure.unexpected(debugDetail: '$error');
}
