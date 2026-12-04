# Proposal

## Why

The app works, but it looks dated and does not guide the user well. Its theme is a bare `ColorScheme.fromSeed(indigo)` with a handful of component overrides, and 22 hard-coded colours bypass even that. Screens grew independently, so spacing, corner radii, emphasis and empty or error copy vary from screen to screen. Nothing tells the eye where the primary action is: on a typical library screen, indigo appears on chips, icons, progress bars, placeholders and buttons alike.

This refresh turns the look into a small, enforced design system. It uses a 60-30-10 colour split so that one accent marks the one thing to do, and it then applies the system to every screen. It is planned to land after `improve-library-organisation-and-thumbnail-cache`, so the new move sheet and thumbnail behaviour are restyled once rather than twice.

## What Changes

- **A design-token layer** in `lib/core/theme/`:
  - **Colour roles allocated 60-30-10**:
    - 60% neutral "paper" surfaces;
    - 30% indigo-tinted "mist" containers and secondary text;
    - 10% the indigo accent, reserved for the primary action on each screen, the current selection, and focus.
  - A typography scale on the platform default typeface (Roboto on Android, SF Pro on iOS); no font assets are added.
  - Spacing, corner-radius and elevation scales, and motion durations that respect reduced-motion.
  - Exposed through `ThemeData` plus a `ThemeExtension` (`AppTokens`). Light and dark are both designed rather than derived.
- **A lint gate**: a new `tool/check_design_tokens.dart`, added to `tool/verify.dart`, refuses `Color(0x…)`, `Colors.*` and literal `fontSize:` outside `lib/core/theme/` and preview fixtures.
- **A whole-app restyle** of every screen and sheet onto the tokens:
  - the app shell and tab bar, where Create becomes the single accent action in the bar;
  - the dashboard and folder grid, document tiles shown as paper sheets, recents, collections and search;
  - document detail, the viewer chrome, and trash;
  - scan capture, crop and page review;
  - the page table, the save and compress PDF flows, and the PDF editor;
  - import and share sheets, settings and its sub-screens, storage location and migration gate, onboarding, and unlock;
  - the shared `app_state_views` (loading, empty, error, progress) with rewritten, action-led copy.
- **Behaviour, routes, widget keys and semantics labels are unchanged.** Every existing Tier-3 flow must keep passing without robot edits, apart from text assertions whose copy is deliberately rewritten.
- **Dependency refresh** limited to UI and golden tooling: `cupertino_icons` ^2.0.0 and `alchemist` ^0.15.0, the latest resolvable versions found by `pub outdated`. Context7's current Flutter API docs confirm the `ColorScheme.fromSeed` role overrides, `DynamicSchemeVariant` and `contrastLevel` that the token layer uses. No new runtime UI package is needed.
- No **BREAKING** user-data changes. All 381 golden images are regenerated, which is intended.

## Capabilities

### New Capabilities

- `visual-design-system`: the colour allocation, type, spacing, shape and motion tokens, the rule that screens consume tokens only, light and dark parity, contrast, and the action-led empty and error copy that every screen must follow.

### Modified Capabilities

- `app-shell`:
  - "Material 3 theming and dark mode" now requires the shell to render from the design tokens, and the high-contrast mode to raise contrast through the token layer.
  - "Tab bar navigation" is not modified: its keys and destinations stay as they are.

## Impact

### Architecture

Presentation-only. Tokens live in `lib/core/theme/` (shared), and each feature's `presentation/screens` and `presentation/widgets` consume them. No application, domain or infrastructure code changes. No feature imports another.

```
lib/core/theme/
  app_theme.dart            (rebuilt from tokens)
  app_tokens.dart           NEW  ThemeExtension<AppTokens>: colour roles, spacing, radii, motion
  app_palette.dart          NEW  the light/dark hex palette (the only place colours are written)
  app_typography.dart       NEW  TextTheme on the platform default family
lib/core/widgets/
  app_state_views.dart      (restyled, copy rewritten)
  paper_sheet.dart          NEW  the shared document-thumbnail frame
lib/features/*/presentation/{screens,widgets}/   restyled, tokens only
tool/check_design_tokens.dart                    NEW
tool/verify.dart                                 (+ design-token stage)
```

### Cubits, states, use cases, repositories, Isar, navigation

| Area | Change |
| --- | --- |
| Cubits / States | None |
| Use cases | None |
| Repositories | None |
| Isar | None |
| Navigation | None |
| Theme mode preference | Existing key unchanged |

### Dependencies

| Package | Change | Reason |
| --- | --- | --- |
| `cupertino_icons` | ^1.0.9 → ^2.0.0 | Current iOS symbol set for the refreshed Cupertino tab bar. MIT licence. |
| `alchemist` (dev) | ^0.14.0 → ^0.15.0 | Latest golden tooling, because every golden is regenerated anyway. MIT licence. |

### Migration

- No storage, preference, secure-storage or route changes.
- The golden baselines are replaced in one commit per feature, so the review diff stays legible.

### Performance

- Tokens are `const`, and `AppTokens` is resolved once per theme, so they add no rebuild cost.
- The paper-sheet frame drops per-tile `BoxShadow` blur (the current tiles use borders) in favour of a 1dp hairline plus a tonal surface. That is cheaper to raster while scrolling large grids.
- Motion durations collapse to zero when `MediaQuery.disableAnimations` is set, which also saves battery.

### Security

No sensitive data is involved. The unlock and app-lock screens keep their behaviour and are only restyled.

### Testing strategy

- **Unit**:
  - Every light and dark token pair meets its contrast target (WCAG AA 4.5:1 for text, 3:1 for icons and large text).
  - `contrastLevel` high-contrast variants pass AA.
  - The `check_design_tokens` script detects violations in fixtures.
- **Widget**: `AppStateViews` copy and actions; `PaperSheet` in its states.
- **Cubit / repository / serialization / navigation**: no behaviour change, so the existing suites must stay green unchanged.
- **Component (Tier 2)**: the existing component tests stay green. A new `test/features/app_settings/component/theme_mode_component_test.dart` switches theme mode with the real settings cubit and asserts the token-driven colours on the shell.
- **Integration (Tier 3)**: every flow in `integration_test/flows/` passes unchanged, and `settings_and_app_lock` additionally toggles dark mode and asserts that the shell renders.
- **Golden**: every major screen in light and dark, phone and tablet, at 1.0× and the maximum supported text scale.

### Preview coverage

Every restyled screen keeps its existing `@Preview()` set. Previews that are missing any of the mandatory states (default, loading, empty, error, long content; phone and tablet; light and dark) are completed. New `@Preview()` entries:

- `PaperSheet`: default, loading, protected, error and long title;
- a `DesignTokensGallery` preview showing every colour role, type style and radius in light and dark, for design review.

### Definition of Done

- Every screen renders only from tokens: `check_design_tokens` passes with zero allow-listed exceptions outside `core/theme` and previews.
- Light and dark both pass the contrast unit tests.
- All goldens are regenerated and reviewed.
- `tool/verify.dart` passes every stage, including Tier 3 on an Android emulator or device or an iOS Simulator, and coverage stays at least 80%.
- The work is on branch `feature/ui-refresh`, created from `feature/library-organisation-thumbnail-cache` after that change is verified.

### Risks and mitigations

- **381 golden diffs hide a regression** → The goldens are regenerated per feature in separate commits, and the `DesignTokensGallery` preview is reviewed first.
- **Accent creep** (indigo spreading back across the UI) → `AppTokens.accent` is documented as "one per screen". A widget test per major screen counts the filled-accent controls, and that count must be at most 1 outside selection mode.
- **iOS and Android divergence** → The adaptive widgets stay. Tokens are shared, so only shapes and controls differ by platform.
- **Copy changes break flow text assertions** → Flows assert by key and semantics label. The few text assertions are updated in the same task as the copy.

### Future extensibility

The token layer is the single seam for future brand themes, dynamic colour (Material You), or per-user accent choice. A cloud-sync status indicator will use the existing `mist` and `accent` roles without new colours.

### Platforms

This change is Android and iOS only. No web or desktop code or dependencies are introduced.
