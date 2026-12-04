# Tasks

## 1. Branch and content revision field

- [x] 1.1 Confirm the work is on branch `feature/library-organisation-thumbnail-cache`, created from `main`. Verify with `git branch --show-current`.
- [x] 1.2 Add nullable `contentModifiedAt` (UTC, truncated to seconds) to `Document` (Freezed + json) and to the Isar document entity and its mapper, then regenerate with `build_runner`. Verify that a mapper/serialization unit test round-trips `null` and a value.
- [x] 1.3 Set `contentModifiedAt` in every byte-writing path:
  - save workflow
  - PDF generation
  - import
  - PDF edit save
  - compression
  - `LibraryReconciliation.applyModification` and new index entries
  - iCloud reconciler, only when size or mtime differs

  Verify with a unit test per path asserting that the field advances.
- [x] 1.4 Add a unit test proving that `MoveDocument`, rename, favourite, archive, restore and folder rename leave `contentModifiedAt` unchanged. Verify that the tests pass.

## 2. Thumbnail cache reuse (infrastructure and application)

- [x] 2.1 Change the `DerivedThumbnailCache` fingerprint to `size-(contentModifiedAt ?? createdAt) in seconds`, and add `cachedPathFor`. Verify with unit tests: hit, miss, metadata-only change still hits, content change misses.
- [x] 2.2 Add `sweepStale(Iterable<Document>)`, which deletes non-current fingerprint directories (only names matching `^\d+-\d+$`), including the old `size-updatedAtMs` format. Content writes are covered by this sweep rather than by per-write hooks in other features. Verify with a unit test on a temp directory fixture.
- [x] 2.3 Make `LoadDocumentPageThumbnail` cache-first: check `cachedPathFor` before `DocumentFileResolver.pathFor`. Verify with a mocktail unit test that `pathFor`/`release` are never called on a hit, and are called exactly once on a miss.
- [x] 2.4 Add the synchronous `peek`, backed by `DocumentThumbnailCache.cachedPathFor` (one `existsSync` of the current-fingerprint file, so it also hits on a cold launch; no in-memory index is needed). Expose `DocumentThumbnailSource { peek, load }`. Verify with unit tests for `peek` hit and miss, `peek` without I/O on the PDF, and protected documents never peeked.
- [x] 2.5 Add the `SweepStaleThumbnails` use case (active and archived documents), exposed by `LibraryModule`. Run it unawaited once per launch, after the first reconcile, from the composition root in `doc_scanly.dart`. Verify with a unit test of the use case.
- [x] 2.6 Add dartdoc to `cachedPathFor`, `sweepStale`, `peek`, `DocumentThumbnailSource` and `contentModifiedAt`, plus inline comments on the fingerprint precision and the cache-before-resolve ordering. Verify with `flutter analyze` (public_member_api_docs clean).

## 3. Thumbnail presentation

- [x] 3.1 Update `DocumentThumbnail` to take `DocumentThumbnailSource`. Render `Image.file` on the first frame when `peek` returns a path (with `gaplessPlayback`; the fade belongs to the UI refresh's motion tokens). Re-request only on a content change (size or revision), not on rename or move. Otherwise keep the existing `FutureBuilder`. Update every call site (dashboard tile, recent tile, document card, folder detail). Verify with a widget unit test that `document_thumbnail_loading_<id>` is absent on frame 1 for a peeked document.
- [x] 3.2 Add or update `@Preview()` entries for `DocumentThumbnail`: cached first frame, loading, empty placeholder, protected, error, and long content dark, all from fixtures. Verify that `test/features/touched_previews_test.dart` builds every one of them.
- [x] 3.3 Tier 2: extend `test/features/document_library/component/dashboard_component_test.dart` with the real cubit and use cases plus a faked repository/store, where a pre-seeded cached thumbnail shows with no loading key and no resolver call. Verify that the test passes.

## 4. Folder move: domain, store and use case

- [x] 4.1 Add pure `FolderMoveRules` in `domain/folder_move_rules.dart`: self or descendant, no-op (current parent), and case-insensitive collision. Verify with unit tests at ≥ 90% branch coverage.
- [x] 4.2 Add `PublicFileStore.moveFolder(from, toParent)` to the contract and to `InMemoryPublicFileStore`, with pending-failure injection. Verify with unit tests.
- [x] 4.3 Implement `moveFolder` in `FilesystemPublicFileStore` (iOS local and iCloud container) with `Directory.rename` and existence checks. Verify with unit tests on a temp directory: moves nested files and empty subfolders, and refuses an existing target.
- [x] 4.4 Android `moveFolder`: the native `MediaStorePlugin.moveFolder` (directory rename, then `RELATIVE_PATH` re-pointed per row) and `MediaStoreChannel.moveFolder` already exist for Trash and are reused unchanged; add `MediaStorePublicFileStore.moveFolder`. A partial native failure is repaired on the Dart side by `MoveLibraryFolder`'s forced reconcile. Verify with a Dart channel unit test using the fake channel, and on an Android emulator with a device test in `integration_test/public_library_test.dart`.
- [x] 4.5 Implement `MoveLibraryFolder`: rules → store → re-path documents by prefix → re-path the folder record and its descendants → on store failure, scoped `ReconcileLibrary` and then return the failure. Verify with unit tests: success, collision, cycle, store failure leaving a consistent index, and documents' `contentModifiedAt` untouched.
- [x] 4.6 Add `LoadMoveDestinations` (Root plus active folders with eligibility and a reason, for both a document selection and a folder source). Verify with unit tests.
- [x] 4.7 Add dartdoc to every new public API in this group, plus inline comments on the Kotlin batch partial-failure handling. Verify with `flutter analyze`.

## 5. Bulk move: application

- [x] 5.1 Extend `BulkDocumentRequest` with `destinationFolders` (null = no reviewed destination, empty = Root), regenerate Freezed, and add `BulkMoveDocuments` over the path-addressed `MoveDocument.toFolder` (folders created from the file browser have no record). Verify with unit tests: ordered execution, already-at-destination counts as success with no I/O, a collision fails only that item, and refusal without a chosen destination.

## 6. Move UI: keys, sheet, Dashboard cubit and screen

- [x] 6.1 Add the new keys to `library_dashboard_keys.dart` / `library_keys.dart` and the semantics labels to `LibrarySemantics`, as listed in design D5. Add `bulkMove`, `moveFolder` and `chooseDestination` to `DashboardRobot` in `integration_test/support/robots/app_robots.dart`. Verify that the robot compiles and that `flutter analyze` is clean.
- [x] 6.2 Build `LibraryMoveDestinationSheet`: loading, error with retry, empty, a list with disabled ineligible rows and reasons, and confirm disabled until an eligible row is chosen. Use 48dp targets, text scaling and dark mode. Verify with a widget unit test.
- [x] 6.3 Add `@Preview()` entries for `LibraryMoveDestinationSheet`: default, loading, empty, error and long content; phone and tablet; light and dark. Verify that the previews render.
- [x] 6.4 Add `DashboardBulkAction.move` and `bulkMoveDestination` to `DashboardState` (in `props`), and `moveSelected`, `moveFolderPath`, `loadSelectionMoveDestinations` and `loadFolderMoveDestinations` to `DashboardCubit`, with the use cases injected through the constructor from `library_module.dart`. Verify with `bloc_test`: idle→working→completed, working→partialFailure with the failed ids still selected, repeated submit ignored while working, and the folder move success and refusal paths.
- [x] 6.5 Wire `dashboard_bulk_move` into the selection toolbar and `dashboard_folder_move` into the folder action menu in `dashboard_screen.dart` (also used by open folders). Show the partial-failure summary naming the action and `dashboard_folder_move_failure`. Verify with a widget unit test using a seeded fake cubit.
- [x] 6.6 Update the `DashboardScreen` previews: selection mode with Move (phone and tablet, light and dark) and a Move partial failure. An open popup menu cannot be shown by a static preview; the folder menu's Move entry is covered by the Tier-2 tests instead. Verify that the previews render.
- [x] 6.7 Tier 2: extend `dashboard_component_test.dart` with the real `DashboardCubit` and the real `BulkMoveDocuments`, `MoveLibraryFolder` and `LoadMoveDestinations` over the in-memory store and fake repositories. Cover bulk move success, partial collision failure with retry, folder move into a sibling, folder move to Root, and the cycle destination disabled. Verify that the tests pass.
- [x] 6.8 Golden tests: Dashboard selection toolbar with Move, and the move destination sheet (light and dark, phone and tablet), under `test/features/document_library/goldens`. Verify that the goldens are generated and pass.

## 7. End-to-end flows (Tier 3)

- [x] 7.1 Extend `integration_test/flows/organise_test.dart`:
  - select several documents on the Dashboard and move them into a folder in one action;
  - inside an open folder, select documents and move them to Root;
  - create two folders and move one into the other, then open it and find its document.

  Use robots only. Verify that the flow passes on an Android emulator.
- [x] 7.2 Extend `integration_test/flows/browse_and_view_test.dart` (or add `thumbnail_reuse` steps there): save a document, observe `document_thumbnail_<id>`, rebuild the composed app with the same storage, and assert that `document_thumbnail_loading_<id>` never appears. Then move the document and assert that it still does not appear. Verify that the flow passes on an Android emulator.

## 8. Quality gate

- [x] 8.1 Run `dart format --set-exit-if-changed .` and `flutter analyze`, and fix every finding. Verify that both exit 0.
- [x] 8.2 Run `dart run tool/check_coverage.dart`. Verify overall ≥ 80% and ≥ 90% on `folder_move_rules.dart`, `library_folder_usecases.dart`, `bulk_document_lifecycle.dart` and `document_thumbnails.dart`.
- [x] 8.3 Run `dart run tool/verify.dart` and report its per-stage result. The change is not done while any stage fails, and a run that reports Tier 3 as SKIPPED does not count as verified.

> 8.1 and 8.3 were blocked only by analyzer findings that predate this change. They were cleared on `feature/ui-refresh`, which contains this change, and `tool/verify.dart` passes every stage there, including all eleven Tier-3 flows on an Android emulator.

## Workflow follow-up

- After 8.3 passes, commit on `feature/library-organisation-thumbnail-cache`. Then create `feature/ui-refresh` from it to implement `refresh-app-ui-design`.
- Archive this change after review.
