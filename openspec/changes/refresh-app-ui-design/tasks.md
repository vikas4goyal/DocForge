# Tasks

## 1. Branch and dependencies

- [x] 1.1 Create `feature/ui-refresh` from `feature/library-organisation-thumbnail-cache` once that change is committed. Its host stages, coverage and every Tier-3 flow passed; `tool/verify.dart` stopped only at `flutter analyze`, whose 195 findings all predate it, and the user chose to clear them on this branch (1.3, 1.4). Verify with `git branch --show-current` and `git merge-base --is-ancestor feature/library-organisation-thumbnail-cache HEAD`.
- [x] 1.2 Bump `cupertino_icons` to ^2.0.0 and `alchemist` to ^0.15.0 through the dart MCP `pub add`, then run `flutter pub get`. Verify that `pub outdated` shows both as latest and that `flutter analyze` is clean, fixing any renamed `CupertinoIcons` symbols.

- [x] 1.3 Migrate off the Flutter 3.50 deprecated framework libraries: add `material_ui` and `cupertino_ui` at their latest versions, and replace every `package:flutter/material.dart` and `package:flutter/cupertino.dart` import in `lib/`, `test/`, `integration_test/` and `tool/`. Verify that `flutter analyze` reports no `deprecated_member_use` and the host tests stay green.
- [x] 1.4 Clear the remaining pre-existing analyzer findings: the 24 unneeded `@override` annotations on fields in the Freezed models (`camera_resolution.dart`, `compression_candidate.dart`, `pdf_jobs.dart`, `pdf_quality.dart`) and the import-order and cascade infos in `integration_test/store_assets/`. Verify that `flutter analyze` exits 0.

## 2. Design tokens and theme (foundation)

- [x] 2.1 Add `app_palette.dart`: the light, dark and high-contrast hex values from design D1, plus `pageWhite`, `cameraScrim` and `cameraOnScrim`. Verify with a unit test that every text/surface pair meets ≥ 4.5:1 (body), every icon or large-text pair meets ≥ 3:1, and the high-contrast pairs meet ≥ 7:1.
- [x] 2.2 Add `app_tokens.dart` (`ThemeExtension<AppTokens>` with colour roles, spacing, radii and motion, plus `copyWith`/`lerp`) and the `context.tokens` extension. Verify with a unit test that `lerp` is correct and that tokens resolve from `Theme`.
- [x] 2.3 Add `app_typography.dart` (the five product roles on the platform family) and rebuild `AppTheme` with `fromSeed(fidelity)` and the surface overrides, the component themes from design D2, and the high-contrast light and dark themes. Wire `highContrastTheme` and `highContrastDarkTheme` in `doc_scanly.dart`. Verify with unit tests that `ThemeData` is deterministic (two builds are equal), `surface == paper`, `primary == accent`, and that motion durations are zero under `disableAnimations`.
- [x] 2.4 Add the `DesignTokensGallery` `@Preview()` (light and dark, phone and tablet). Verify that it renders in `flutter widget-preview start`.
- [x] 2.5 Add `tool/check_design_tokens.dart` and its stage in `tool/verify.dart`. Verify with a unit test over fixture files (detects `Color(0x`, `Colors.`, `fontSize:` and numeric `BorderRadius.circular`; ignores the theme directory and previews) and that the stage currently lists the existing violations.
- [x] 2.6 Add dartdoc to `AppTokens`, `AppPalette`, `AppTypography` and the checker, plus inline comments on the fidelity overrides and the high-contrast derivation. Verify with `flutter analyze`.

## 3. Shared widgets

- [x] 3.1 Add `PaperSheet` and `AppSectionHeader` in `lib/core/widgets/`, with keys from the caller. Verify with widget tests for the radius hierarchy, hairline, 48dp targets and dark mode.
- [x] 3.2 Add `@Preview()` entries for `PaperSheet` (default, loading, protected, error, long title) and `AppSectionHeader`. Verify that the previews render.
- [x] 3.3 Restyle `app_state_views.dart` and rewrite its copy to be action-led (one accent action in empty states; the problem plus the fix in errors), keeping every key and semantics label. Verify that the existing widget tests pass with updated copy assertions, and update the previews.

## 4. App shell

- [ ] 4.1 Restyle `AppTabScaffold`: Create (`app_tab_create`) as the single accent pill, the selected destination with an accent indicator, and unselected destinations in slate, on both the Material and Cupertino bars. Keys and labels stay unchanged. Verify that `test/features/app_shell/component/app_tab_scaffold_component_test.dart` passes, and add an assertion that exactly one filled-accent control is present.
- [ ] 4.2 Add `test/features/app_settings/component/theme_mode_component_test.dart`, which uses the real settings cubit to switch light, dark and system and asserts the shell's token colours. Verify that it passes.
- [ ] 4.3 Complete the shell previews (phone and tablet, light and dark) and regenerate the `app_shell` goldens, including max text scale. Verify that the goldens pass.

## 5. Library (dashboard, folders, detail, trash)

- [ ] 5.1 Restyle `dashboard_screen.dart` and its widgets (grid tile, recents, collections, search, selection toolbar, the move destination sheet from the previous change) onto the tokens, with `PaperSheet` for thumbnails. Verify that `check_design_tokens` reports no hits in `document_library/presentation`.
- [ ] 5.2 Restyle `folder_list_screen`, `folder_detail_screen`, `document_list_screen`, `document_detail_screen` and `trash_screen`. Verify with `check_design_tokens` and that the existing library widget tests pass.
- [ ] 5.3 Add a widget test per major library screen asserting at most one filled-accent control outside selection mode. Verify that the tests pass.
- [ ] 5.4 Complete the library previews and regenerate the `document_library` goldens (light and dark, phone and tablet, max text). Verify that the goldens pass, and that the Tier-2 tests in `test/features/document_library/component/` stay green.

## 6. Viewer

- [ ] 6.1 Restyle the `viewer_screen` chrome (app bar, page indicator, actions) on the tokens. Pages render unchanged on `pageWhite`. Verify that `viewer_component_test.dart` passes and that the check reports no hits.
- [ ] 6.2 Update the viewer previews and goldens. Verify that the goldens pass.

## 7. Capture, crop and review

- [ ] 7.1 Restyle `scan_capture_screen`, `crop_screen` and `page_review_screen` using `cameraScrim`, `cameraOnScrim` and accent, with the capture shutter as the single accent control. Verify with `check_design_tokens` and that the existing scanning widget tests pass.
- [ ] 7.2 Restyle `enhancement_screen`. Verify that the existing tests pass and the check is clean.
- [ ] 7.3 Update the previews and regenerate the `document_scanning` and `image_enhancement` goldens. Verify that the goldens pass.

## 8. Creation, save and compress

- [ ] 8.1 Restyle `page_table_screen`, `save_name_dialog`, `save_pdf_screen` and `pdf_preview_screen`. Verify that `page_table_component_test.dart` passes and the check is clean.
- [ ] 8.2 Restyle `compress_pdf_screen`. Verify that `compress_pdf_golden_test.dart` passes after regeneration and the check is clean.
- [ ] 8.3 Update the previews and the creation, generation and compress goldens. Verify that the goldens pass.

## 9. PDF editor

- [ ] 9.1 Restyle `pdf_edit_screen` and `pdf_edit_widgets` (page rail on `PaperSheet`, toolbar, dialogs at r28). Verify that the existing pdf_editing tests pass and the check is clean.
- [ ] 9.2 Update the previews and regenerate the `pdf_editing` goldens. Verify that the goldens pass.

## 10. Import, share, search

- [ ] 10.1 Restyle `import_options_sheet`, `share_options_sheet` and `search_screen`. Verify that `share_export_component_test.dart`, the search tests and the check pass.
- [ ] 10.2 Update the previews and regenerate the `document_sharing`, `document_import` and `document_search` goldens. Verify that the goldens pass.

## 11. Settings, cloud, onboarding, unlock

- [ ] 11.1 Restyle `settings_screen`, `settings_detail_screens` and `camera_resolution_screen`. Verify that `settings_component_test.dart` and `camera_resolution_component_test.dart` pass and the check is clean.
- [ ] 11.2 Restyle `storage_location_screen` and `cloud_migration_gate_screen`. Verify that the `cloud_storage` component tests pass and the check is clean.
- [ ] 11.3 Restyle `onboarding_screen` and `unlock_screen`. Verify that `onboarding_component_test.dart` and the app_security tests pass and the check is clean.
- [ ] 11.4 Update the previews and regenerate the `app_settings`, `cloud_storage`, `onboarding` and `app_security` goldens. Verify that the goldens pass.

## 12. End-to-end and quality gate

- [ ] 12.1 Run every flow in `integration_test/flows/` on an Android emulator. Only update text assertions whose copy was deliberately rewritten (keys and robots stay unchanged). Extend `settings_and_app_lock_test.dart` to toggle dark mode and observe `app_tab_scaffold`. Verify that all flows pass.
- [ ] 12.2 Confirm that `dart run tool/check_design_tokens.dart` reports zero violations across `lib/`. Verify an exit code of 0.
- [ ] 12.3 Run `dart format --set-exit-if-changed .`, `flutter analyze` and `dart run tool/check_coverage.dart`. Verify that all exit 0 and coverage is ≥ 80%.
- [ ] 12.4 Run `dart run tool/verify.dart` and report its per-stage result. The change is not done while any stage fails, and a run that reports Tier 3 as SKIPPED does not count as verified.

## Workflow follow-up

- Review the `DesignTokensGallery` preview with the user before the per-feature restyle commits (after group 2).
- After 12.4 passes, open a pull request from `feature/ui-refresh` (based on the functionality branch, or on `main` once that merges), then archive the change.
