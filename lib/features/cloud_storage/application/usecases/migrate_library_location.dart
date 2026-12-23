/// Restart-safe copy–verify–switch–cleanup library migration.
library;

import 'dart:io';

import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/filesystem_public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/features/cloud_storage/domain/entities/cloud_library_marker.dart';
import 'package:doc_scanly/features/cloud_storage/domain/entities/storage_location.dart';
import 'package:doc_scanly/features/cloud_storage/domain/repositories/cloud_container_repository.dart';
import 'package:doc_scanly/features/cloud_storage/domain/repositories/library_location_repository.dart';
import 'package:equatable/equatable.dart';

/// Resolves stores already constructed for each possible authority.
abstract interface class LibraryStoreResolver {
  /// Returns the store for [location].
  PublicFileStore resolve(StorageLocation location);
}

/// Explicit resolver with no global mutable root.
class FixedLibraryStoreResolver implements LibraryStoreResolver {
  /// Creates a resolver over both candidate stores.
  const FixedLibraryStoreResolver({required this.local, required this.iCloud});

  /// Device-local store.
  final PublicFileStore local;

  /// Registered iCloud document-scope store.
  final PublicFileStore iCloud;

  @override
  PublicFileStore resolve(StorageLocation location) => switch (location) {
    StorageLocation.local => local,
    StorageLocation.iCloud => iCloud,
  };
}

/// Observable migration progress.
class StorageMigrationProgress extends Equatable {
  /// Creates a progress value.
  const StorageMigrationProgress({
    required this.phase,
    required this.completedFiles,
    required this.totalFiles,
  });

  /// Current durable phase.
  final StorageMigrationPhase phase;

  /// Files copied and verified.
  final int completedFiles;

  /// Files in active and reserved Trash trees.
  final int totalFiles;

  /// Bounded fraction suitable for presentation.
  double get fraction => totalFiles == 0 ? 1 : completedFiles / totalFiles;

  @override
  List<Object?> get props => [phase, completedFiles, totalFiles];
}

/// Progress callback for location migration.
typedef StorageMigrationProgressCallback =
    void Function(StorageMigrationProgress progress);

/// Returns the [ordinal]th keep-both name for [path] in the same folder.
///
/// `Scan.pdf` becomes `Scan (Conflict device).pdf`, then
/// `Scan (Conflict device 2).pdf`, and so on. The wording differs from the
/// reconciler's index-only `(Conflict <token>)` names so the two can never
/// collide. A long base name is shortened to keep the result a legal name.
LibraryPath conflictCopyPath(LibraryPath path, int ordinal) {
  assert(ordinal > 0, 'ordinal 0 is the original path');
  final suffix = ordinal == 1
      ? ' (Conflict device)'
      : ' (Conflict device $ordinal)';
  final extension = path.fileName.substring(path.baseName.length);
  final room = LibraryPath.maxNameLength - suffix.length - extension.length;
  final base = path.baseName.length > room
      ? path.baseName.substring(0, room).trimRight()
      : path.baseName;
  return path.withFileName('$base$suffix$extension');
}

/// Performs a durable migration while keeping exactly one authority.
class MigrateLibraryLocation {
  /// Creates the migration use case.
  const MigrateLibraryLocation({
    required this.locations,
    required this.stores,
    required this.cloud,
  });

  /// Durable selection and checkpoints.
  final LibraryLocationRepository locations;

  /// Candidate stores, constructed by the composition root.
  final LibraryStoreResolver stores;

  /// Marker and download operations for the cloud root.
  final CloudContainerRepository cloud;

  /// Copies and verifies all payloads before switching [destination].
  Future<Result<void>> call({
    required StorageLocation source,
    required StorageLocation destination,
    StorageMigrationProgressCallback? onProgress,
    bool Function()? shouldCancel,
  }) async {
    try {
      return await _migrate(
        source: source,
        destination: destination,
        onProgress: onProgress,
        shouldCancel: shouldCancel,
      );
    } on Object catch (error) {
      // Reading a document to hash it throws when the file vanishes or cannot
      // be read, and so does a name no library path can carry. Those are
      // failures like any other: the gate that runs this has to be able to
      // say the move stopped and offer to retry, and an exception leaving
      // here would instead leave it showing progress that never moves.
      return Result<void>.failure(mapFileSystemError(error));
    }
  }

  Future<Result<void>> _migrate({
    required StorageLocation source,
    required StorageLocation destination,
    StorageMigrationProgressCallback? onProgress,
    bool Function()? shouldCancel,
  }) async {
    if (source == destination) return const Result<void>.success(null);

    final cloudAvailable = await _requireCloudWhenInvolved(
      source: source,
      destination: destination,
    );
    if (cloudAvailable case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }

    final sourceStore = stores.resolve(source);
    final destinationStore = stores.resolve(destination);
    final initialized = await destinationStore.initialise();
    if (initialized case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }

    final inventory = await _entries(sourceStore);
    if (inventory case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    final entries = inventory.valueOrNull!;
    final directories = entries.where((entry) => entry.isFolder).toList()
      ..sort(
        (a, b) => a.folderSegments.length.compareTo(b.folderSegments.length),
      );
    final files = entries.where((entry) => !entry.isFolder).toList()
      ..sort((a, b) => a.path!.relative.compareTo(b.path!.relative));

    // Merging into a library that already exists (another device's, or an
    // earlier install's) must never delete anything it did not write itself.
    final established = await _destinationEstablished(destination);
    if (established case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    final merge = established.valueOrNull!;

    for (final directory in directories) {
      // These names were read from the source library, not typed just now. A
      // folder made in the Files app may be called something DocScanly would
      // refuse for a new folder (`Bills?`, `Notes: old`), and holding it to
      // those rules would fail the move on every launch.
      final created = destinationStore is FilesystemPublicFileStore
          ? await destinationStore.createMirroredFolder(
              directory.folderSegments,
            )
          : await destinationStore.createFolder(directory.folderSegments);
      if (created case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
    }

    final previous = await locations.readCheckpoint();
    if (previous case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    final resume = previous.valueOrNull;

    final stored = await locations.readLocation();
    if (stored case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    // The destination is already the library the app opens. From here on
    // nothing may be removed from it, whatever phase the checkpoint names.
    final alreadySwitched = stored.valueOrNull == destination;

    final resuming =
        resume != null &&
        resume.source == source &&
        resume.destination == destination;

    // The switch is two writes: the stored location, then the `cleaning`
    // checkpoint. Stopped between them, the checkpoint still says `switching`
    // although the location has moved, and that is the same state as
    // `cleaning`. Treating it as an unfinished copy would let a cancel roll
    // back files out of the library that is now the authority.
    final switchedBeforeResume =
        resuming &&
        (resume.phase == StorageMigrationPhase.cleaning ||
            (resume.phase == StorageMigrationPhase.switching &&
                alreadySwitched));

    if (switchedBeforeResume) {
      // The authority already switched. A retry must only finish forward
      // cleanup; attempting to copy back from a partly-cleaned source can
      // neither restore authority nor prove a rollback is safe.
      final fileCount = entries.where((entry) => !entry.isFolder).length;
      // Reported before cleanup starts, exactly as a fresh run reports it
      // after switching: observers decide whether the source is still
      // authoritative from this phase, and a cleanup that then fails must not
      // look like a move that never switched.
      onProgress?.call(
        StorageMigrationProgress(
          phase: StorageMigrationPhase.cleaning,
          completedFiles: fileCount,
          totalFiles: fileCount,
        ),
      );
      final cleaned = await _cleanup(sourceStore, entries);
      if (cleaned case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
      if (source == StorageLocation.iCloud) {
        final marker = await cloud.deleteMarker();
        if (marker case Failed(:final failure)) {
          return Result<void>.failure(failure);
        }
      }
      final cleared = await locations.clearCheckpoint();
      if (cleared case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
      onProgress?.call(
        StorageMigrationProgress(
          phase: StorageMigrationPhase.completed,
          completedFiles: fileCount,
          totalFiles: fileCount,
        ),
      );
      return const Result<void>.success(null);
    }

    final verified = resuming
        ? resume.verifiedRelativePaths.toSet()
        : <String>{};
    // Destination files this migration created across every attempt, keyed
    // by path, with the digest of what was written. Only these may ever be
    // deleted by a cancellation, and only while they still hold those bytes.
    final owned = <String, int?>{
      if (resuming)
        for (final file in resume.writtenFiles) file.relativePath: file.digest,
    };

    if (resuming && !alreadySwitched) {
      final current = await _forgetOutdatedCopies(
        sourceStore,
        destinationStore,
        files,
        owned: owned,
        verified: verified,
      );
      if (current case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
    }

    StorageMigrationCheckpoint checkpointAt(StorageMigrationPhase phase) =>
        StorageMigrationCheckpoint(
          source: source,
          destination: destination,
          phase: phase,
          verifiedRelativePaths: verified.toList()..sort(),
          writtenFiles: [
            for (final path in owned.keys.toList()..sort())
              MigrationWrittenFile(relativePath: path, digest: owned[path]),
          ],
        );

    var phase = StorageMigrationPhase.copying;
    final started = await locations.writeCheckpoint(
      checkpointAt(StorageMigrationPhase.copying),
    );
    if (started case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }

    onProgress?.call(
      StorageMigrationProgress(
        phase: StorageMigrationPhase.copying,
        completedFiles: verified.length,
        totalFiles: files.length,
      ),
    );

    for (final entry in files) {
      final path = entry.path!;
      if (shouldCancel?.call() ?? false) {
        // Rolling back deletes from the destination, which is only safe while
        // the source is still the library the app opens.
        if (!alreadySwitched) {
          await _rollback(
            destinationStore,
            entries,
            owned: owned,
            removeFolders: !merge,
          );
          await locations.clearCheckpoint();
        }
        return const Result<void>.failure(Failure.cancelled());
      }
      if (source == StorageLocation.iCloud) {
        final downloaded = await cloud.ensureDownloaded(path.relative);
        if (downloaded case Failed(:final failure)) {
          return Result<void>.failure(failure);
        }
      }
      final stillAvailable = await _requireCloudWhenInvolved(
        source: source,
        destination: destination,
      );
      if (stillAvailable case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
      final copied = await _copyAndVerify(
        sourceStore,
        destinationStore,
        path,
        keepBothOnConflict: destination == StorageLocation.iCloud,
        recordIntent: (candidate, digest) async {
          // Persisted before the bytes are written: if the process dies
          // mid-write, the next attempt still knows this file is its own, and
          // exactly which bytes make it so.
          owned[candidate.relative] = digest;
          return locations.writeCheckpoint(checkpointAt(phase));
        },
        forgetIntent: (candidate) async {
          // The write left nothing of its own at that path. Whatever is there
          // now is another device's, and must not stay recorded as something
          // a cancel may delete. If this write fails the entry survives, and
          // is still guarded by its digest.
          owned.remove(candidate.relative);
          await locations.writeCheckpoint(checkpointAt(phase));
        },
      );
      if (copied case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
      verified.add(path.relative);
      phase = StorageMigrationPhase.verifying;
      final persisted = await locations.writeCheckpoint(checkpointAt(phase));
      if (persisted case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
      onProgress?.call(
        StorageMigrationProgress(
          phase: StorageMigrationPhase.verifying,
          completedFiles: verified.length,
          totalFiles: files.length,
        ),
      );
    }

    final availableBeforeSwitch = await _requireCloudWhenInvolved(
      source: source,
      destination: destination,
    );
    if (availableBeforeSwitch case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }

    if (destination == StorageLocation.iCloud) {
      // An established marker identifies the library other devices already
      // discovered; it is kept as is so the merged library stays that library.
      final existing = await cloud.readMarker();
      if (existing case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
      if (existing.valueOrNull == null) {
        final marker = await cloud.writeMarker(const CloudLibraryMarker());
        if (marker case Failed(:final failure)) {
          return Result<void>.failure(failure);
        }
      }
    }

    final switching = await locations.writeCheckpoint(
      checkpointAt(StorageMigrationPhase.switching),
    );
    if (switching case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    final switched = await locations.writeLocation(destination);
    if (switched case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }

    // Reported before the checkpoint is written, not after: the location has
    // moved, and observers must know that even if the next write fails.
    onProgress?.call(
      StorageMigrationProgress(
        phase: StorageMigrationPhase.cleaning,
        completedFiles: files.length,
        totalFiles: files.length,
      ),
    );
    final cleaning = await locations.writeCheckpoint(
      checkpointAt(StorageMigrationPhase.cleaning),
    );
    if (cleaning case Failed(:final failure)) {
      // Nothing is cleaned up without a record that cleanup began. The
      // `switching` checkpoint is still there, and with the location moved
      // the next run finishes from it.
      return Result<void>.failure(failure);
    }

    final cleaned = await _cleanup(sourceStore, entries);
    if (cleaned case Failed(:final failure)) {
      // Authority has switched; retaining the checkpoint makes cleanup safely
      // retryable and avoids a dangerous attempt to switch back implicitly.
      return Result<void>.failure(failure);
    }
    if (source == StorageLocation.iCloud) {
      final marker = await cloud.deleteMarker();
      if (marker case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
    }
    final cleared = await locations.clearCheckpoint();
    if (cleared case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    onProgress?.call(
      StorageMigrationProgress(
        phase: StorageMigrationPhase.completed,
        completedFiles: files.length,
        totalFiles: files.length,
      ),
    );
    return const Result<void>.success(null);
  }

  Future<Result<List<PublicEntry>>> _entries(PublicFileStore store) async {
    final active = await store.listRecursive(const []);
    if (active case Failed(:final failure)) {
      return Result<List<PublicEntry>>.failure(failure);
    }
    final all = [...active.valueOrNull!];
    final trash = await store.listRecursive(const [publicTrashFolderName]);
    if (trash case Success(:final value)) {
      all
        ..add(
          const PublicEntry(
            kind: PublicEntryKind.folder,
            name: publicTrashFolderName,
            folders: [],
          ),
        )
        ..addAll(value);
    }
    if (trash case Failed(
      failure: final failure,
    ) when failure is! NotFoundFailure) {
      return Result<List<PublicEntry>>.failure(failure);
    }
    return Result<List<PublicEntry>>.success(all);
  }

  /// Copies [path] into [destination] and proves the bytes match.
  ///
  /// An identical file already at [path] counts as verified. A different one
  /// fails with `cloud:conflict`, unless [keepBothOnConflict] is set: then the
  /// source is copied beside it under the first free conflict name. Probing
  /// names in a fixed order and accepting an identical earlier copy keeps an
  /// interrupted merge resumable without a third copy.
  ///
  /// [recordIntent] is awaited with a path, and the digest of the bytes about
  /// to be written there, immediately before this call creates it — and only
  /// for a path that was absent — so the caller can durably record ownership
  /// ahead of the write. An identical file found at a
  /// candidate is *not* recorded: it may be another device's copy, and if an
  /// earlier attempt of this migration wrote it, that attempt already recorded
  /// it before writing.
  Future<Result<void>> _copyAndVerify(
    PublicFileStore source,
    PublicFileStore destination,
    LibraryPath path, {
    required bool keepBothOnConflict,
    required Future<Result<void>> Function(LibraryPath candidate, int digest)
    recordIntent,
    required Future<void> Function(LibraryPath candidate) forgetIntent,
  }) async {
    final sourcePath = await source.materialise(path);
    if (sourcePath case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    try {
      final sourceFile = File(sourcePath.valueOrNull!);
      // Reserved Trash payloads are addressed by their exact path from the
      // device index, so they can never be renamed to keep both.
      final canKeepBoth =
          keepBothOnConflict &&
          path.folders.firstOrNull != publicTrashFolderName;
      for (var ordinal = 0; ; ordinal++) {
        final candidate = ordinal == 0 ? path : conflictCopyPath(path, ordinal);
        final present = await _matchesExisting(
          destination,
          candidate,
          sourceFile,
        );
        switch (present) {
          case Failed(:final failure):
            return Result<void>.failure(failure);
          case Success(value: true):
            return const Result<void>.success(null);
          case Success(value: false) when canKeepBoth:
            continue;
          case Success(value: false):
            return const Result<void>.failure(
              Failure.storage(debugDetail: 'cloud:conflict'),
            );
          case Success(value: null):
            final recorded = await recordIntent(
              candidate,
              await contentDigest(sourceFile),
            );
            if (recorded case Failed(:final failure)) {
              // Never write a file whose ownership could not be recorded: a
              // later cancel would have no way to know it may remove it.
              return Result<void>.failure(failure);
            }
            return await _writeVerified(
              destination,
              candidate,
              sourceFile,
              forgetIntent: () => forgetIntent(candidate),
            );
        }
      }
    } finally {
      await source.releaseMaterialised(path);
    }
  }

  /// Whether [candidate] holds [sourceFile]'s bytes: null when absent.
  Future<Result<bool?>> _matchesExisting(
    PublicFileStore destination,
    LibraryPath candidate,
    File sourceFile,
  ) async {
    final exists = await destination.exists(candidate);
    if (exists case Failed(:final failure)) {
      return Result<bool?>.failure(failure);
    }
    if (!exists.valueOrNull!) return const Result<bool?>.success(null);
    final destinationPath = await destination.materialise(candidate);
    if (destinationPath case Failed(:final failure)) {
      return Result<bool?>.failure(failure);
    }
    try {
      final sourceDigest = await contentDigest(sourceFile);
      final destinationDigest = await contentDigest(
        File(destinationPath.valueOrNull!),
      );
      return Result<bool?>.success(sourceDigest == destinationDigest);
    } finally {
      await destination.releaseMaterialised(candidate);
    }
  }

  /// Creates [path] in [destination] from [sourceFile] and checks the bytes.
  ///
  /// The create refuses a name that is taken. [path] was absent when it was
  /// probed, but the iCloud container changes underneath: a file another
  /// device synced in since then must be kept, not replaced.
  ///
  /// [forgetIntent] is awaited whenever this returns a failure having left
  /// nothing of its own at [path].
  Future<Result<void>> _writeVerified(
    PublicFileStore destination,
    LibraryPath path,
    File sourceFile, {
    required Future<void> Function() forgetIntent,
  }) async {
    final created = await destination.createFile(path, sourceFile.path);
    if (created case Failed(:final failure)) {
      // A failed create leaves nothing behind, so anything at the path now is
      // somebody else's. It is not deleted.
      await forgetIntent();
      return Result<void>.failure(failure);
    }
    final file = created.valueOrNull!;
    if (file.path != path) {
      // A store may settle on another name when the one asked for is taken
      // out of its sight. Payloads are addressed by exact path, so that is a
      // collision like any other.
      final removed = await destination.deleteCreated(file);
      if (removed.isSuccess) await forgetIntent();
      return const Result<void>.failure(
        Failure.storage(debugDetail: 'cloud:conflict'),
      );
    }

    final matches = await _matchesExisting(destination, path, sourceFile);
    if (matches.valueOrNull ?? false) return const Result<void>.success(null);

    // Removed through the store's own record of the file it created, so a
    // file that has replaced it in the meantime is left alone.
    final removed = await destination.deleteCreated(file);
    if (removed.isSuccess) await forgetIntent();
    return switch (matches) {
      Failed(:final failure) => Result<void>.failure(failure),
      Success() => const Result<void>.failure(
        Failure.corruptFile(debugDetail: 'migration digest mismatch'),
      ),
    };
  }

  Future<Result<void>> _requireCloudWhenInvolved({
    required StorageLocation source,
    required StorageLocation destination,
  }) async {
    if (source != StorageLocation.iCloud &&
        destination != StorageLocation.iCloud) {
      return const Result<void>.success(null);
    }
    final availability = await cloud.availability();
    if (availability case Failed(:final failure)) {
      return Result<void>.failure(failure);
    }
    return availability.valueOrNull!.isAvailable
        ? const Result<void>.success(null)
        : const Result<void>.failure(
            Failure.storage(debugDetail: 'icloud unavailable during migration'),
          );
  }

  Future<Result<void>> _cleanup(
    PublicFileStore store,
    List<PublicEntry> entries,
  ) async {
    for (final entry in entries.where((entry) => !entry.isFolder)) {
      final removed = await store.delete(entry.path!);
      if (removed case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
    }
    final directories = entries.where((entry) => entry.isFolder).toList()
      ..sort(
        (a, b) => b.folderSegments.length.compareTo(a.folderSegments.length),
      );
    for (final entry in directories) {
      final removed = await store.deleteFolder(entry.folderSegments);
      if (removed case Failed(:final failure)) {
        return Result<void>.failure(failure);
      }
    }
    return const Result<void>.success(null);
  }

  /// Removes what a cancelled migration put into [destination].
  ///
  /// Only [owned] files are deleted — paths this migration recorded before
  /// creating them, in this attempt or an interrupted earlier one — and only
  /// while their contents still match the recorded digest. Another device can
  /// edit a file between an interrupted attempt and a cancelled retry; that
  /// edited version is not this migration's to delete. An entry without a
  /// digest (an older checkpoint) cannot be proven unchanged, so it is kept. A verified
  /// path is never deleted on that basis alone: verification also succeeds
  /// against an identical file another device already had there, and a
  /// differing original kept beside a conflict copy is never this migration's
  /// at all, even in a container without a library marker.
  ///
  /// Folders are removed only when [removeFolders] (the destination was not an
  /// established library) *and* they are empty once the owned files are gone.
  /// [PublicFileStore.deleteFolder] is recursive, so it is never used here: a
  /// listing does not show dot-names, which is how a container holds documents
  /// that are not downloaded yet, and a folder that merely lists as empty
  /// would take those with it. A store that cannot remove a folder only when
  /// it is truly empty keeps the folder; a leftover empty folder is harmless.
  Future<void> _rollback(
    PublicFileStore destination,
    List<PublicEntry> entries, {
    required Map<String, int?> owned,
    required bool removeFolders,
  }) async {
    for (final MapEntry(key: relative, value: digest) in owned.entries) {
      if (digest == null) continue;
      final path = _pathOf(relative);
      if (await _stillHolds(destination, path, digest)) {
        await destination.delete(path);
      }
    }
    if (!removeFolders || destination is! FilesystemPublicFileStore) return;
    final directories = entries.where((entry) => entry.isFolder).toList()
      ..sort(
        (a, b) => b.folderSegments.length.compareTo(a.folderSegments.length),
      );
    for (final entry in directories) {
      // Unreadable or non-empty: kept. A leftover empty folder is harmless; a
      // deleted foreign document is not.
      await destination.deleteFolderIfEmpty(entry.folderSegments);
    }
  }

  /// Brings a resumed move's records back in line with the source as it is.
  ///
  /// Between an attempt that stopped and this one the user went on using the
  /// device library. A document they deleted, trashed, renamed or moved since
  /// has left its earlier copy behind in [destination]; left there, it would
  /// come back as a live document once the library switched, on every device.
  /// A document they edited no longer matches its earlier copy, and would be
  /// taken for someone else's: the outdated copy would keep the real name
  /// and the current version would become a "Conflict" duplicate.
  ///
  /// So every copy this move recorded in [owned] whose source is gone or
  /// holds different bytes now is removed, under the rule a cancel follows:
  /// only while the copy still holds exactly the bytes this move wrote. The
  /// copy loop then writes whatever the source has today.
  ///
  /// A keep-both copy is recorded under its conflict name, which no source
  /// file has, so it is removed here and written again by the loop if it is
  /// still needed. An entry without a digest cannot be proven unchanged and
  /// is kept.
  Future<Result<void>> _forgetOutdatedCopies(
    PublicFileStore source,
    PublicFileStore destination,
    List<PublicEntry> files, {
    required Map<String, int?> owned,
    required Set<String> verified,
  }) async {
    final current = {
      for (final entry in files) entry.path!.relative: entry.path!,
    };
    // A path that is no longer in the source is not something this run will
    // verify, and counting it would report more files done than there are.
    verified.retainWhere(current.containsKey);

    for (final relative in owned.keys.toList()) {
      final digest = owned[relative];
      if (digest == null) continue;

      final sourcePath = current[relative];
      if (sourcePath != null) {
        final materialised = await source.materialise(sourcePath);
        if (materialised case Failed(:final failure)) {
          return Result<void>.failure(failure);
        }
        final int sourceDigest;
        try {
          sourceDigest = await contentDigest(File(materialised.valueOrNull!));
        } finally {
          await source.releaseMaterialised(sourcePath);
        }
        if (sourceDigest == digest) continue;
      }

      final path = _pathOf(relative);
      if (await _stillHolds(destination, path, digest)) {
        final removed = await destination.delete(path);
        if (removed case Failed(:final failure)) {
          return Result<void>.failure(failure);
        }
      }
      owned.remove(relative);
      verified.remove(relative);
    }
    return const Result<void>.success(null);
  }

  /// The path a checkpoint recorded as [relative], exactly as it was written.
  ///
  /// Not [LibraryPath.parse], which trims and validates: these names came
  /// from a directory listing, where a name is whatever the folder holds, and
  /// a trimmed one would address a different file.
  LibraryPath _pathOf(String relative) {
    final segments = relative.split('/');
    return LibraryPath.raw(
      folders: segments.sublist(0, segments.length - 1),
      fileName: segments.last,
    );
  }

  /// Whether [destination] already holds an established DocScanly library.
  ///
  /// Only an iCloud container carries a marker; an unreadable one is treated
  /// as established so a failure can never widen what a rollback deletes.
  Future<Result<bool>> _destinationEstablished(
    StorageLocation destination,
  ) async {
    if (destination != StorageLocation.iCloud) {
      return const Result<bool>.success(false);
    }
    final marker = await cloud.readMarker();
    return switch (marker) {
      Success(:final value) => Result<bool>.success(value != null),
      Failed() => const Result<bool>.success(true),
    };
  }

  /// Whether [path] exists in [destination] and holds bytes with [digest].
  ///
  /// Any failure to read it counts as "no": a rollback that cannot prove a
  /// file is its own leaves it in place.
  Future<bool> _stillHolds(
    PublicFileStore destination,
    LibraryPath path,
    int digest,
  ) async {
    final exists = await destination.exists(path);
    if (exists.valueOrNull != true) return false;
    final materialised = await destination.materialise(path);
    final local = materialised.valueOrNull;
    if (local == null) return false;
    try {
      return await contentDigest(File(local)) == digest;
    } on Object {
      return false;
    } finally {
      await destination.releaseMaterialised(path);
    }
  }
}

/// FNV-1a over [file]'s streamed bytes.
///
/// Deterministic corruption detection, and the identity of the bytes a
/// migration wrote, without buffering large PDFs or adding a cryptography
/// dependency.
Future<int> contentDigest(File file) async {
  var hash = 0xcbf29ce484222325;
  await for (final chunk in file.openRead()) {
    for (final byte in chunk) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0xffffffffffffffff;
    }
  }
  return hash;
}
