# Design

## Context

See proposal.md (Why) for the motivation. The current state:

- **Theme**: `lib/core/theme/app_theme.dart` builds `ColorScheme.fromSeed(seedColor: 0xFF3F51B5)` with tonalSpot defaults plus button, card, input, list, divider, snackbar and progress overrides.
- **Typography**: there are no text-style tokens.
- **Hard-coded styling**: 22 colour literals or `Colors.*` uses remain outside previews.
- **Shell**: `AppTabScaffold` switches between a Material `NavigationBar` and a `CupertinoTabBar`, with keys `app_tab_*`.
- **Goldens**: 381 golden PNGs exist across features (alchemist).

The subject is a personal document scanner and library. Its audience is people filing receipts, contracts and IDs on a phone. The app's primary job is to turn paper into tidy, findable PDFs quickly. The "material" of the subject is paper, so the design follows that: pages are the content, and the chrome stays quiet around them.

## Goals / Non-Goals

**Goals:**

- One token system (colour, type, spacing, shape, motion) consumed by every screen, and enforced by `verify.dart`.
- A clear 60-30-10 hierarchy, so the primary action on each screen is obvious.
- Designed light and dark palettes, plus high-contrast variants, all passing AA (7:1 in high contrast).
- No behaviour, route, key or semantics change.

**Non-Goals:**

- New features, navigation restructuring, or tab changes.
- A custom font (the user chose the platform default).
- Material You dynamic colour. The token seam allows it later.
- Redesigning the PDF page rendering itself. Pages always render as they are.

## Decisions

### D1. The token plan (the frontend-design pass)

**Colour.** The user's brief fixes the indigo accent, so the hue is not reopened. These are the named base values:

| Role (allocation) | Light | Dark | Use |
| --- | --- | --- | --- |
| `paper` (60) | `#F6F7FB` | `#11131C` | Scaffold, grids, lists |
| `mist` (30) | `#E4E7F3` | `#1E2233` | Containers, chips, inputs, sheets, unselected navigation |
| `ink` (text) | `#1A1D2B` | `#E7E9F3` | Primary text |
| `slate` (30, text) | `#555A72` | `#A5AAC2` | Secondary text and icons |
| `accent` (10) | `#3F51B5` | `#AEB8FF` | One filled action, selection, focus, progress |
| `onAccent` | `#FFFFFF` | `#141A4A` | Text and icons on the accent |
| `danger` | `#B3261E` | `#F2B8B5` | Destructive actions and errors only |

- These feed `ColorScheme.fromSeed(seedColor: accent, dynamicSchemeVariant: DynamicSchemeVariant.fidelity, …)`. The surface and on-surface roles are overridden to the exact values above (`surface = paper`, `surfaceContainer* = mist` tonal steps, `primary = accent`). That way Material components inherit the allocation automatically.
- `fidelity` keeps the brand indigo recognisable instead of the pastel `tonalSpot` default.
- High contrast is `contrastLevel: 1.0` plus overrides that darken `slate` (light) or lighten it (dark) to reach 7:1. It is selected when `MediaQuery.highContrastOf(context)` is true.
  - The accent pair is raised too, not only `slate`: light `accent #26338A` on `onAccent #FFFFFF`, and dark `accent #D3D8FF` on `onAccent #0A0F33`. Both are above 7:1, up from about 6.9:1 for the default light pair. The default-theme values are unchanged.
- The values in `app_palette.dart` are the *only* colour literals in `lib/` (apart from preview fixtures).

**Type.** The platform default family (Roboto / SF Pro), with five product roles in `AppTypography` set one step above the Material 3 2021 defaults. After the first on-device review the default 14/12 read too small on a phone over large thumbnails, so the roles were raised:

| Product role | Material style | Size | Weight | Notes |
| --- | --- | --- | --- | --- |
| `screenTitle` | `headlineSmall` | 28 | 600 | |
| `sectionTitle` | `titleMedium` | 18 | 600 | Sentence case, no all-caps labels |
| `itemTitle` | `titleSmall` | 16 | 500 | |
| `body` | `bodyMedium` | 16 | — | Line height 1.45 |
| `supporting` | `bodySmall` | 14 | — | Uses `slate`; never below 14 because it is the lower-contrast colour |

List rows take `bodyLarge` (16) for the title and `bodySmall` (14, slate) for the subtitle.

Hierarchy comes from weight and colour, not from extra decoration.

**Layout and shape.**

- **Spacing**: `xs 4, s 8, m 12, l 16, xl 24, xxl 32`. Screen gutters are 16 on phones and 24 at 600dp and up.
- **Radius hierarchy**, which encodes what a thing is:
  - `page 4`: a document sheet, close to real paper;
  - `container 16`: groups, chips, inputs, cards;
  - `sheet 28`: bottom sheets and dialogs (the M3 large shape).
- **Elevation**: tonal only. A 1dp `outlineVariant` hairline separates the paper sheets, and blurred shadows are not used anywhere except the modal scrim.
- **Alignment**: content is left-aligned. The only centred content is the empty and error states and onboarding.

```
Dashboard (phone)                         Tab bar
┌──────────────────────────────┐          ┌──────────────────────────────┐
│ DocScanly            ⌕  ⋯     │ paper    │  ▢ Library   [ ＋ Create ]  ⚙ │
│ ┌──────────────────────────┐ │          └──────────────────────────────┘
│ │ ⌕ Search documents       │ │ mist       Create = the one accent pill
│ └──────────────────────────┘ │
│ Recent                       │ sectionTitle
│ ▯ ▯ ▯ ▯ ▯  →                 │ paper sheets (r4, hairline)
│ Folders                      │
│ ┌────────┐ ┌────────┐        │ mist containers (r16)
│ │ 📁 Tax │ │ 📁 IDs │        │
│ └────────┘ └────────┘        │
│ Documents                    │
│ ▯▯ ▯▯ ▯▯                     │ sheets with itemTitle + supporting
└──────────────────────────────┘
```

**Principles.**

1. Pages are the hero. A document is always shown as a paper sheet, and the chrome stays tonal and quiet around it.
2. One accent per screen marks the one thing to do.
3. Shape tells you what a thing is: page, container or sheet.
4. Copy names the action ("Scan a document", "Try again") and never apologises.

**Review against the brief.**

- The first draft used `tonalSpot` with default M3 surfaces and the same 12dp radius everywhere. That is essentially today's theme and the generic "SaaS card kit". It was revised in two ways:
  - to `fidelity` with overridden paper and mist surfaces, so the 60-30-10 split is exact and deliberate;
  - to the three-step radius hierarchy, so document pages visibly read as paper rather than as cards.
- A gradient header was considered and cut, because decoration does not serve a filing tool.
- The single bold move is spent on the Create pill in the bar. Everything else stays quiet.

### D2. Delivering the tokens through the theme

- `AppTokens extends ThemeExtension<AppTokens>` holds the colour roles that `ColorScheme` lacks names for (`paper`, `mist`, `slate`, `danger`), the spacing, radii and motion durations. It implements `copyWith`/`lerp` for animated theme switches. It is accessed with `context.tokens` (an extension method on `BuildContext`).
- `AppTheme.light`, `.dark`, `.highContrastLight` and `.highContrastDark` stay pure static builders with no state, so goldens stay byte-stable.
- `MaterialApp.highContrastTheme` and `highContrastDarkTheme` are wired in `doc_scanly.dart`.
- Component themes covered:
  - `NavigationBar`, the Cupertino bar via a `CupertinoThemeData` derived from the tokens, and `FilledButton` (accent);
  - `OutlinedButton` and `TextButton` (ink/slate), `IconButton`, `Chip`, `SearchBar` / `InputDecoration` (mist, r16);
  - `BottomSheet` and `Dialog` (r28), `ListTile`, `SnackBar`, `ProgressIndicator`, `Checkbox`, `Switch`, `SegmentedButton`.
- **Alternatives considered**:
  - `flex_color_scheme`: rejected because it is a new dependency for what roughly 300 lines of first-party theme do.
  - A bundled font: rejected by the user.

### D3. Shared building blocks

- **`PaperSheet`** (`core/widgets/paper_sheet.dart`): a page-ratio frame with r4 corners, a hairline border and a `mist` underlay. `DocumentThumbnail`, the recent tiles, the page review strip, the page table and the PDF editor rails all use it. Its keys come from the caller.
- **`AppStateViews`**: restyled, with rewritten copy. Each empty state offers one accent action. Each error states what failed and the fix, with a retry using the existing keys.
- **`AppSectionHeader`**: the section title with an optional trailing action, which replaces the ad-hoc `Text` + `Row` combinations.

### D4. Enforcement

`tool/check_design_tokens.dart` scans `lib/**/*.dart`, excluding `lib/core/theme/**`, `*_previews.dart` and `lib/core/previews/fixtures/**`, for `Color(0x`, `Colors.`, `fontSize:` and `BorderRadius.circular(<number>)`. It prints `file:line` for each hit and exits non-zero. It runs as a new stage in `tool/verify.dart`, after layering and before tests. Camera and crop overlays legitimately need black or white scrims; those come from the `AppTokens.cameraScrim` and `cameraOnScrim` tokens, not from exceptions.

### D5. Rollout order and goldens

The restyle runs foundation first, then each feature, one commit per feature, with its goldens regenerated in the same commit:

1. tokens, theme, gallery preview and the checker;
2. shell;
3. library;
4. viewer and detail;
5. capture, crop and review;
6. creation, save and compress;
7. edit;
8. import and share;
9. settings, cloud, onboarding and unlock.

Golden tests add a max-text-scale variant for the major screens where it is missing.

### D6. Architecture and constraints

- Presentation only. No Cubit, State, use case, repository, Isar or route changes. The dependency direction is untouched, and there is no feature-to-feature import: features import only `core/theme` and `core/widgets`.
- No hidden state: tokens are `const` and resolved from `Theme`. The theme mode stays in the existing settings cubit and preference key.
- Previews: every restyled screen and widget keeps or completes its preview matrix of default, loading, empty, error and long content; phone and tablet; light and dark. `DesignTokensGallery` and `PaperSheet` previews are added. All previews are fed from `core/previews/fixtures`.
- Widget keys and semantics labels are unchanged. New shared widgets take their keys from the caller.
- Dartdoc covers `AppTokens` (every field states its role and allocation), `AppPalette`, `AppTypography`, `PaperSheet`, `AppSectionHeader` and the checker. Inline comments explain the palette overrides of fidelity, the high-contrast derivation, and the camera-scrim exception.

### D7. Branching

`feature/ui-refresh` is created from `feature/library-organisation-thumbnail-cache` once that branch passes `tool/verify.dart`. If the functionality branch gets review fixes later, `feature/ui-refresh` is rebased onto it.

## Risks / Trade-offs

- **[Large golden churn hides a visual regression]** → Per-feature commits, gallery-first review, and a widget test per major screen asserting at most one filled-accent control.
- **[Dark `accent #AEB8FF` with `onAccent #141A4A` fails AA at a small size]** → The contrast unit test covers every pair. The values are adjusted there if a pair fails, not per screen.
- **[Cupertino and Material divergence]** → One token source. Only the control shapes differ, and both appear in the goldens.
- **[Copy rewrites break text-based asserts]** → Flows use keys and semantics. The few text assertions are updated in the same task as the copy.
- **[The checker flags legitimate code]** (for example, the PDF page background, which must stay white) → Expressed as the named token `AppTokens.pageWhite`, never as an allow-list entry.

## Migration Plan

There is no data migration. The rollout is the per-feature commit order in D5. To roll back, revert the branch. Theme mode preferences are untouched.
