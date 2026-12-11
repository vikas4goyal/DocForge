# Proposal

## Why

Organising a library is slow today. A user filing ten scans has to open each document, choose Move, pick the folder and go back, ten times. Folders cannot be moved at all, so restructuring means creating a new folder and moving every document into it one by one. Thumbnails make the library feel slow too: every cold launch shows a spinner on every visible tile, even when no PDF has changed since the last launch.

The thumbnails already have a persistent disk cache (`<documents>/<documentsDirectoryName>/<id>/<fingerprint>/<page>.jpg`). Three defects stop it from helping:

1. `LoadDocumentPageThumbnail` resolves the PDF path *before* it checks the cache. On Android, resolving copies the MediaStore item into the cache. On iCloud, it may download the file. Every tile pays that cost even when its thumbnail is already on disk.
2. The cache key is `sizeInBytes-updatedAt`, and `updatedAt` is *record* metadata. Move, rename, favourite, archive and restore all bump it, and so do the reconcilers (`reconcile_library.dart`, `cloud_library_reconciler.dart`). The result is that thumbnails are thrown away even though the bytes did not change.
3. `DocumentThumbnail` always starts with a `FutureBuilder` in the waiting state, so even a cache hit flashes a `CircularProgressIndicator`.

## What Changes

- **Bulk move**: the existing Dashboard and open-folder selection toolbar gets a **Move** action. It opens the reviewed destination picker for the whole selection and moves the documents in list order. Each document gets its own outcome, so if some fail, those stay selected with a retry, the same as bulk Archive and Trash.
- **Folder move**: the folder action menu (`dashboard_folder_menu_<path-token>`) gets a **Move** entry. It moves the folder and its whole subtree into another folder or to Root. The real directory moves on disk, MediaStore or iCloud. Every descendant document and folder record is re-pathed in the same operation. A folder cannot be moved into itself or into one of its own descendants. A name collision at the destination is refused with a validation message.
- **Persistent thumbnail reuse**:
  - The disk cache is checked before any file is resolved or materialised.
  - The cache key changes to a *content* fingerprint: size plus a new `contentModifiedAt` field. Only operations that rewrite the PDF's bytes advance that field.
  - The widget renders an already-known cached thumbnail on its first frame, with no loader.
  - A document's thumbnail is rendered again only when its bytes change. Metadata-only changes (move, rename, favourite, archive, restore) keep it.
- No **BREAKING** changes to user data. Existing cached thumbnails are keyed by the old fingerprint, so they are rendered once more under the new key, and the stale directories are reclaimed.

## Capabilities

### New Capabilities

_None._

### Modified Capabilities

- `document-library`:
  - Folder management gains *move a folder into another folder*.
  - Bulk document selection gains *Move selected documents*.
  - Document list presentation gains *persistent, content-keyed thumbnail reuse without a loading flash*.

## Impact

### Architecture (feature-first clean architecture)

All work stays inside `lib/features/document_library/`, plus the shared storage contract in `lib/core/storage/public_storage/` and the composition in `lib/app/library_module.dart`. No feature imports another.

```
lib/features/document_library/
  presentation/
    cubit/        dashboard_cubit.dart (+bulk move, +folder move), dashboard_state.dart (+move status fields)
    screens/      dashboard_screen.dart (toolbar Move, folder menu Move)
    widgets/      document_thumbnail.dart (synchronous cached first frame),
                  library_move_destination_sheet.dart (NEW, shared picker for bulk/folder move)
    library_dashboard_keys.dart, library_keys.dart (new keys)
  application/
    usecases/     bulk_document_lifecycle.dart (+BulkMoveDocuments),
                  library_folder_usecases.dart (+MoveLibraryFolder),
                  document_thumbnails.dart (cache-first lookup)
  domain/
    folder_move_rules.dart (NEW: pure descendant/self/collision rules)
    repositories/library_repositories.dart (DocumentThumbnailCache.peek / cachedPathFor)
  infrastructure/
    datasource/   derived_thumbnail_cache.dart (content fingerprint, peek, stale sweep)
    models/       isar_entities.dart (+contentModifiedAt)
lib/core/
  contracts/models/document.dart (+contentModifiedAt)
  storage/public_storage/public_file_store.dart (+moveFolder) and its three implementations
android/…/MediaStore channel (existing moveFolder, reused)
```

### Cubits, states, use cases, repositories, Isar, navigation

- **Cubits / States**:
  - `DashboardCubit` gains `bulkMove` and `moveFolder` coordination.
  - `DashboardState` reuses `DashboardBulkStatus` and gains a `bulkAction` discriminator, so the partial-failure summary can say *which* action failed.
  - `DocumentDetailCubit` is unchanged.
- **Use cases**:
  - New: `BulkMoveDocuments` (over the existing `MoveDocument`), `MoveLibraryFolder`, and `LoadDocumentPageThumbnail.peek` (a synchronous lookup of a known path).
  - Changed: `MoveDocument` and the lifecycle use cases stop affecting the thumbnail fingerprint.
- **Repositories**:
  - `PublicFileStore.moveFolder(from, toParent)` has filesystem, MediaStore and in-memory implementations.
  - `DocumentThumbnailCache` gains `cachedPathFor` (no rendering, no file resolution).
- **Isar schema**: a nullable `contentModifiedAt` field is added to the document entity. Isar adds nullable fields without a migration step. A `null` value falls back to `createdAt` for the fingerprint.
- **Navigation**: no route changes. The move picker is a modal sheet/dialog, as it is today in Detail.

### Dependencies

None added or changed.

### Migration

- **Isar**: additive nullable field only. Existing records read `null`, and the first content write sets the field.
- **Thumbnails**: old `size-updatedAt` directories are left behind. The existing `invalidateStale` sweep removes them lazily, and a new one-shot background sweep at library load removes any directory whose name is not the current fingerprint.
- No SharedPreferences, secure-storage or route keys change.

### Performance

- A cache hit no longer materialises a PDF. That removes an Android MediaStore copy and a possible iCloud download per visible tile on every launch.
- First-frame rendering of known thumbnails removes the spinner flash and one extra rebuild per tile.
- `peek` is one `existsSync` of the current-revision thumbnail file. It holds no memory and hits even on a cold launch.
- A folder move on iOS is one directory rename. On Android it is one MediaStore batch update of `RELATIVE_PATH` per descendant file, run off the UI isolate by the platform channel.

### Security

- No new sensitive data. Protected documents still never get a thumbnail without the secure-storage password, and `peek` never returns a path for a protected document.
- Folder move is validated against escaping the library root through `LibraryPath` rules.

### Testing strategy

- **Unit**:
  - Folder-move rules (self, descendant, collision, root).
  - `BulkMoveDocuments` ordering and partial outcomes.
  - `MoveLibraryFolder` re-pathing of documents and folders.
  - The fingerprint for metadata-only versus content changes.
  - `DerivedThumbnailCache.cachedPathFor` and the stale sweep.
  - `LoadDocumentPageThumbnail` not calling `pathFor` on a hit.
  - The `moveFolder` implementations for the in-memory and filesystem stores.
- **Cubit**: `bloc_test` for `DashboardCubit` bulk move (success, partial, repeated taps) and folder move (success, refusal).
- **Repository / serialization**: `contentModifiedAt` round-trips through the Isar entity mapper.
- **Component (Tier 2)**:
  - The Dashboard with the real cubit and use cases performing bulk move and folder move.
  - `DocumentThumbnail` showing a cached image with no loading key on the first frame.
- **Integration (Tier 3)**:
  - `organise_test.dart` is extended for bulk move and folder move.
  - `browse_and_view_test.dart` is extended to relaunch and assert that `document_thumbnail_loading_<id>` never appears for an unchanged document.
- **Golden**: the Dashboard in selection mode with the Move action, and the move destination sheet (light and dark).
- **Navigation**: unchanged, so no new router tests.

### Preview coverage

- `LibraryMoveDestinationSheet`: default, loading, empty, error and long content (deep paths, long names); light and dark; phone and tablet.
- `DocumentThumbnail`: cached (first frame), loading, placeholder, protected and error.
- `DashboardScreen`: the selection-mode preview gains the Move action, and a folder-menu-open preview.

### Definition of Done

- All spec scenarios in the `document-library` delta pass at Tier 1, Tier 2 and Tier 3.
- `tool/verify.dart` passes every stage, with Tier 3 run on an Android emulator or device or on an iOS Simulator, and coverage is at least 80% (at least 90% on the new use cases and rules).
- Dartdoc is present on every new public API.
- Previews exist for every new or changed widget.
- The work is committed on branch `feature/library-organisation-thumbnail-cache`.

### Risks and mitigations

- **A partial folder move on Android** (some files moved, then a failure) → The native side renames the directory and then re-points each MediaStore row. If it fails partway, the Dart side reconciles the index from the actual store state, the same as Rename does, and reports the failure. The user's files are never deleted.
- **A cycle (folder into its own descendant)** → A pure domain rule refuses it before any I/O happens, and the picker disables those destinations.
- **Fingerprint precision** (iCloud versus local mtimes) → `contentModifiedAt` is normalised to whole seconds in UTC.
- **A stale thumbnail after an external edit** with the same size and second → This is an accepted, very unlikely trade-off. The reconcilers advance `contentModifiedAt` whenever the size or the store mtime changes.

### Future extensibility (cloud sync)

`moveFolder` is a store-level operation addressed by `LibraryPath` folders, so a future remote store can implement it as a server-side move. `contentModifiedAt` is exactly the content revision marker that a sync engine needs for change detection, and it is kept separate from metadata `updatedAt`.

### Platforms

This change is Android and iOS only. No web or desktop code or dependencies are introduced.
