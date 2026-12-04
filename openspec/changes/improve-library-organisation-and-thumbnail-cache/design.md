# Design

## Context

See proposal.md (Why) for the motivation. This design depends on the following parts of the current code:

- **Folders are real directories** addressed by `List<String>` segments through `PublicFileStore`:
  - `FilesystemPublicFileStore` serves iOS, both local and iCloud.
  - `MediaStorePublicFileStore` serves Android, through a Kotlin channel.
  - `InMemoryPublicFileStore` serves tests and previews.
  - `Folder` Isar records mirror directories by `relativePath`. Documents carry a `LibraryPath` plus an optional `folderId`.
- **`RenameLibraryFolder`** is the precedent for a subtree re-path: store operation first, then the document re-path by prefix, then the folder record. `MoveFolderTreeToTrash` is the precedent for moving an entire subtree through the store.
- **Bulk actions** run through `BulkArchiveDocuments` / `BulkTrashDocuments`, which wrap a single-document `DocumentMutation` and produce an ordered `BulkDocumentOutcome`. `DashboardState` already tracks `selectionMode`, `selectedDocumentIds` and `bulkStatus`.
- **Single-document move** is `MoveDocument(id, folderId)`, reviewed in Document Detail with `document_move_picker`.
- **The thumbnail pipeline** runs: `DocumentThumbnail` (StatefulWidget + `FutureBuilder`) → loader closure → `LoadDocumentPageThumbnail` → `DocumentFileResolver.pathFor` (materialise or download) → `DerivedThumbnailCache.thumbnailFor` (disk check, then render) → `release`.
  - The cache root is `documentsDirectory/<documentsDirectoryName>/<id>/<size-updatedAtMs>/<page>.jpg`. It is persistent, not OS-purged.

## Goals / Non-Goals

**Goals:**

- Move N selected documents in one reviewed action, with per-item outcomes.
- Move a folder subtree under another folder or under Root, atomically from the user's point of view.
- Zero PDF materialisation and zero spinner frames for unchanged documents whose thumbnail is on disk.
- Keep thumbnails across metadata-only mutations.

**Non-Goals:**

- Multi-selecting folders, or mixing folders and documents in one bulk move. The existing spec keeps folders as navigation targets in selection mode, and folder move is per-folder from its menu.
- Drag-and-drop moving.
- Moving across storage authorities (device ↔ iCloud). That already belongs to the migration flows.
- Caching thumbnails for pages other than page 1 differently. Viewer page previews keep using `DocumentPageAccessRepository`.

## Decisions

### D1. Bulk move composes the existing `MoveDocument`

`BulkMoveDocuments` takes a `Future<Result<Document>> Function(DocumentId, FolderId?)` and a destination, and reuses the private `_run` helper. It is generalised to `_run(ids, mutate)` with a closure that binds the destination.

- **Why**: every move rule (collision refusal, rename through the store, record rebuild for Root) already lives in `MoveDocument`. Duplicating it for bulk would let the two drift apart.
- A document already at the destination short-circuits inside `MoveDocument` (`destinationPath == document.libraryPath`), so it counts as success with no I/O.
- **Alternative considered**: one store-level batch move. Rejected because it gives no per-item outcomes, and MediaStore partial failures would be opaque.

`BulkDocumentRequest` gains an optional `List<String>? destinationFolders`: `null` means no destination was reviewed, and an empty list means Root, so no separate flag is needed. Destinations are folder paths because the dashboard browses real directories, and a folder created from the file browser has no record; each document moves through `MoveDocument.toFolder`, which adopts the destination's folder record when there is one. The use case refuses a request without a chosen destination with `ValidationIssue.bulkActionNotConfirmed`, mirroring Trash.

### D2. Folder move is a new store primitive plus a use case

- **Store primitive**: `PublicFileStore.moveFolder(List<String> from, List<String> toParent)`.
  - *Filesystem (iOS, local and iCloud container)*: `Directory.rename` to `toParent/<name>`, after an existence check. Within a single volume this is one atomic `rename(2)`, and inside the iCloud ubiquity container it is coordinated the same way `renameFolder` already is.
  - *MediaStore (Android)*: reuses the existing channel method `moveFolder(fromRelativePath, toRelativePath)`, which Trash already uses. The Kotlin side renames the directory (so empty subfolders travel too) and then re-points `RELATIVE_PATH` for every indexed item by prefix replacement, one update per row. If an update fails partway, the channel reports the failure and the Dart side reconciles (D3). No new native code is needed.
  - *In-memory*: a prefix re-key. It supports injected `_pendingFailure('moveFolder')` like the other operations.
- **Use case**: `MoveLibraryFolder(store, folders, documents)` in `library_folder_usecases.dart`:
  1. Validate with the pure `FolderMoveRules` in `domain/folder_move_rules.dart`:
     - `isSelfOrDescendant(source, destParent)`;
     - `isNoOp(source, destParent)`, where the destination is the current parent;
     - the name collision check against `store.list(destParent)`, case-insensitive like `CreateLibraryFolder`.
  2. `store.moveFolder`.
  3. Re-path every document whose `relativePath` starts with `from/` (`LibraryPath.parse(newPrefix + rest)`), keeping `folderId`.
  4. Re-path every `Folder` record whose `relativePath` equals `from` or starts with `from/`.
  5. On a store failure, run `ReconcileLibrary` scoped to the source and destination subtrees (the same index-from-store repair that startup runs), then return the failure.
- **Alternative considered**: implementing folder move as "create folder + move each document + delete the old folder". Rejected: it loses empty subfolders, takes N round trips, makes partial states visible in Files, and changes file identities that iCloud tracks.

### D3. Consistency on failure

The store operation runs first and the index update second, which matches `CreateLibraryFolder` and `RenameLibraryFolder`. If the index writes fail after a successful store move, the next `ReconcileLibrary` run (startup, or the explicit scoped call) heals the index from the store. Files are never deleted by this path.

### D4. Thumbnail cache: content fingerprint, cache-first, synchronous peek

1. **A content revision field.** `Document.contentModifiedAt` (nullable `DateTime`, UTC, truncated to seconds) is added in Freezed with a json key, and in the Isar entity and its mapper.
   - **Written only by operations that write PDF bytes**:
     - save (`save_pdf_workflow`, `pdf_generation_usecases`);
     - import;
     - PDF edit (`pdf_edit_usecases` save paths);
     - compression (`compression_workflow`);
     - library reconciliation `applyModification`, and new index entries, using the file mtime;
     - the iCloud reconciler, only when `sizeBytes` or `modifiedAt` differs from the stored values.
   - **Never written** by `MoveDocument`, rename, favourite, archive, restore or purge.
   - The fingerprint is `'${sizeInBytes}-${(contentModifiedAt ?? createdAt).millisecondsSinceEpoch ~/ 1000}'`.
   - **Why not hash the file?** Hashing needs the bytes, which means the materialisation we are trying to avoid.
   - **Why not keep `updatedAt` and stop bumping it?** `updatedAt` drives "Recent" ordering and must keep moving on metadata edits.
2. **A cache-first use case.** `DocumentThumbnailCache` gains `Future<String?> cachedPathFor(Document, {int pageNumber})`, a disk existence check under the current fingerprint. `LoadDocumentPageThumbnail.call` checks it first and returns immediately on a hit. Only on a miss does it call `pathFor`, render, and `release`. This removes the Android copy and the iCloud download on hits, and it also satisfies the "offline cached thumbnail" scenario.
3. **A synchronous first frame.** `LoadDocumentPageThumbnail.peek(Document, int)` returns `DocumentThumbnailCache.cachedPathFor`, which is one `existsSync` of the current-fingerprint file and never renders. An in-memory index was considered and rejected, because it is empty on a cold launch: tiles build on the very first load, so the index would miss exactly when the user notices the spinner.
   - The loader typedef becomes a small value class, `DocumentThumbnailSource { peek, load }`. `DocumentThumbnail` calls `peek` in `initState`. On a hit it builds `Image.file` immediately, with `gaplessPlayback: true`. Otherwise it falls back to the `FutureBuilder`.
   - `didUpdateWidget` re-requests on a content change (size or revision) but not on a rename or move.
   - The source is built from the composition root's use case (`LibraryModule.thumbnailSource`). There is no static or global state.
4. **A stale sweep.** `DerivedThumbnailCache.sweepStale(Iterable<Document>)` deletes sibling directories that match the fingerprint pattern `^\d+-\d+$` and are not current. The per-document directory is shared with other derived data, so nothing else is touched. The `SweepStaleThumbnails` use case runs it unawaited once per launch, after the first reconcile, from the composition root. That covers both content changes and the old `size-updatedAt` format.

### D5. Presentation

- **`DashboardCubit`**:
  - `loadSelectionMoveDestinations()` and `loadFolderMoveDestinations(path)` feed the sheet; the screen opens it.
  - `moveSelected(List<String> destination)` records `bulkMoveDestination` (so Retry reuses it), sets `bulkStatus: working` and `bulkAction: move`, calls `BulkMoveDocuments`, then emits idle or `partialFailure` and reloads, keeping the failure summary.
  - `moveFolderPath(List<String> path, List<String> destParent)` returns `Result<List<String>>` to the screen, which shows the snackbar or failure, as with the existing `trashFolderPath`.
  - Destinations are addressed by folder path rather than `FolderId`: the dashboard browses real directories, and one created from the file browser has no record.
  - The cubit contains no rules; eligibility comes from `FolderMoveRules`, invoked through a `LoadMoveDestinations` use case.
- **`DashboardState`** adds `DashboardBulkAction? bulkAction` (an enum of `move`, `archive` and `trash`), listed in `props`. State variants are unchanged: idle → working → completed or partialFailure, and partialFailure → working on retry.
- **`LibraryMoveDestinationSheet`** is a new widget fed by a `LoadMoveDestinations` use case that returns `List<MoveDestination>` (path, display path, eligible, reason). It is shared by bulk move and folder move. Detail's existing picker is left as is in this change, to limit scope; unifying the two is a follow-up.
- **New keys**:

  | Registry | Key |
  | --- | --- |
  | `DashboardKeys` | `bulkMove` = `dashboard_bulk_move` |
  | `DashboardKeys` | `folderMove` = `dashboard_folder_move` |
  | `DashboardKeys` | `folderMoveFailure` = `dashboard_folder_move_failure` |
  | `LibraryKeys` | `moveDestinationSheet` = `library_move_destination_sheet` |
  | `LibraryKeys` | `moveDestinationRoot` = `library_move_destination_root` |
  | `LibraryKeys` | `moveDestination(pathToken)` = `library_move_destination_<path-token>` |
  | `LibraryKeys` | `moveDestinationConfirm` = `library_move_destination_confirm` |
  | `LibraryKeys` | `moveDestinationLoading` = `library_move_destination_loading` |
  | `LibraryKeys` | `moveDestinationRetry` = `library_move_destination_retry` |

- **Semantics labels**: “Move selected documents”, “Move <folder>”, “Move to <folder path>”, “Move to Root”. The labels live in `LibrarySemantics`.
- **Previews**:
  - The sheet in its default, loading, empty, error and long-content states, phone and tablet, light and dark, from `core/previews/fixtures`.
  - `DocumentThumbnail` cached-first-frame, which uses a fixture image asset already bundled for previews.
  - Dashboard selection with Move.

### D6. Dependency direction and composition

The dependency direction is `presentation → application → domain ← infrastructure`.

- `FolderMoveRules` is pure domain.
- `PublicFileStore` is a core contract, and its implementations are core infrastructure.
- No new cross-feature import is added.
- `library_module.dart` builds `BulkMoveDocuments(move.toFolder)`, `MoveLibraryFolder(store, folders, documents, repairIndex: () => reconcile(force: true))` and `LoadMoveDestinations(store)`, and passes them to `DashboardCubit` through its constructor. There is no service locator.

### D7. Documentation

Dartdoc is required on:

- `PublicFileStore.moveFolder` and all three implementations;
- `MoveLibraryFolder`, `BulkMoveDocuments`, `LoadMoveDestinations` and `FolderMoveRules`;
- `Document.contentModifiedAt`;
- `DocumentThumbnailCache.cachedPathFor` and `DocumentThumbnailSource`.

Inline comments are required on:

- the Kotlin batch and its partial-failure handling;
- the fingerprint precision choice;
- why the cache check precedes `pathFor`;
- why `MoveDocument` must not touch `contentModifiedAt`.

## Risks / Trade-offs

- **[Android MediaStore cannot move items owned by another app]** (for example, a PDF the user copied into the folder with a file manager) → The native side moves what it can, reports the ids it could not move, and the use case returns a storage failure naming the count. Reconcile then shows the true state, and nothing is deleted.
- **[Seconds-precision fingerprint misses an external same-size edit within the same second]** → Accepted. This is vanishingly rare, and any later edit or reconcile changes the fingerprint.
- **[`peek` does a synchronous `stat` while a row builds]** → It is one `existsSync` of a small file in the app container, made once per row mount. It is far cheaper than the MediaStore copy or iCloud download it replaces.
- **[The sweep deletes a thumbnail that is being written]** → The sweep only deletes *non-current* fingerprint directories, which a writer never targets.
- **[Existing users see one more render per document after upgrading]** → A one-time cost. It is documented in the release notes and handled by the normal lazy path.

## Migration Plan

1. The Isar schema gains a nullable field, so it is regenerated with `build_runner`. No data migration is needed.
2. Existing thumbnails become stale-format and are swept by D4.4 after the first load.
3. **Rollback**: older builds ignore `contentModifiedAt` and recompute the old fingerprint, so they re-render once. No data loss.

## Branching

The work happens on `feature/library-organisation-thumbnail-cache`, created from `main`. The UI refresh (change `refresh-app-ui-design`) branches from this branch after its tasks pass `tool/verify.dart`.
