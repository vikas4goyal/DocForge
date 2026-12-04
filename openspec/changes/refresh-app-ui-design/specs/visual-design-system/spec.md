# Spec Delta

## Purpose

Defines the shared visual language: colour allocation, type, spacing, shape and motion tokens. It gives every screen a consistent look in light and dark, and lets the user find the primary action at a glance.

## ADDED Requirements

### Requirement: 60-30-10 colour allocation
Every screen SHALL draw colour from three token roles: a neutral paper surface covering roughly 60% of the visible area, indigo-tinted mist containers and secondary content covering roughly 30%, and a single indigo accent limited to roughly 10%.

#### Scenario: Neutral surface dominates
- **WHEN** any screen is rendered in light or dark mode
- **THEN** its scaffold, list and grid backgrounds use the paper surface token, and grouped content, chips, inputs, sheets, and unselected navigation use mist container tokens

#### Scenario: Accent is reserved
- **WHEN** a screen is rendered outside selection mode
- **THEN** at most one control is drawn as a filled accent control, and the accent otherwise appears only for the current selection, the selected navigation destination, focus indication, and progress of a running action

#### Scenario: Selection mode accent
- **WHEN** document selection mode is active
- **THEN** selected tiles and the selection toolbar's primary action use the accent, and no other control on the screen does

### Requirement: Tokens are the only source of visual style
Screens and widgets SHALL obtain colours, text styles, spacing, corner radii, elevation and motion durations only from the theme and its design tokens, never from literals.

#### Scenario: Literal colours refused
- **WHEN** `tool/verify.dart` runs its design-token stage
- **THEN** it fails and names the file and line of any colour literal, `Colors` constant, or literal font size in `lib/` outside the theme directory and preview fixtures

#### Scenario: Theme change propagates everywhere
- **WHEN** a token value changes
- **THEN** every screen that uses that role reflects the change without any per-screen edit

### Requirement: Light and dark parity
The design tokens SHALL define a designed dark palette, not an inverted light one, with the same role allocation, and SHALL switch with the existing light, dark, and system theme setting.

#### Scenario: Dark palette applies to every surface
- **WHEN** the theme is dark
- **THEN** every screen, sheet, dialog, the platform-adaptive tab bar, and the camera and crop chrome use dark token values, and no surface renders with a light-palette colour

#### Scenario: Paper sheets in dark mode
- **WHEN** document thumbnails are shown in dark mode
- **THEN** each page sheet keeps the page's own light rendering inside a tonal frame so documents still read as paper

### Requirement: Contrast and high contrast
Every token pairing used for text or essential icons SHALL meet WCAG AA in both themes, and a high-contrast request SHALL raise contrast through the token layer.

#### Scenario: Default contrast
- **WHEN** text or an essential icon is drawn on its intended surface token in light or dark mode
- **THEN** body text meets at least 4.5:1, and large text and essential icons meet at least 3:1

#### Scenario: High contrast request
- **WHEN** the device requests high contrast
- **THEN** the application switches to the high-contrast token set, in which body text meets at least 7:1, without any layout change

### Requirement: Type scale on the platform typeface
Text SHALL use the platform default typeface through one shared type scale with distinct roles for screen title, section title, item title, body, and supporting text, and SHALL honour the system text scale.

#### Scenario: Consistent hierarchy
- **WHEN** any two screens display a screen title, section title, or item title
- **THEN** they use the same type role for the same purpose

#### Scenario: Large text
- **WHEN** the system text scale is at the maximum supported value
- **THEN** every screen keeps its hierarchy, text remains reachable by scrolling, and no overflow occurs

#### Scenario: Offline typography
- **WHEN** the application runs with no network connection
- **THEN** all text renders in the platform typeface without any download

### Requirement: Spacing, shape, and touch targets
Layouts SHALL use a shared 4dp-based spacing scale and a corner-radius hierarchy in which document pages have the smallest radius, content containers a medium radius, and sheets and dialogs the largest, and every interactive control SHALL keep a 48dp minimum touch target.

#### Scenario: Shape signals hierarchy
- **WHEN** a document thumbnail, a content container, and a bottom sheet are visible together
- **THEN** their corner radii are visibly ordered small, medium, and large respectively

#### Scenario: Touch targets preserved
- **WHEN** any restyled interactive control is rendered
- **THEN** its touch target measures at least 48dp on each axis

### Requirement: Motion respects user preference
Motion SHALL be used only in response to a user's action or to reveal a change, with token-defined durations, and SHALL be removed when the platform requests reduced motion.

#### Scenario: Reduced motion
- **WHEN** the platform requests reduced or disabled animations
- **THEN** transitions, fades, and the thumbnail reveal complete instantly with no intermediate frames

#### Scenario: No ambient motion
- **WHEN** a screen is idle
- **THEN** no element animates except an indicator for a running operation

### Requirement: Action-led empty and error states
Shared empty, error, and loading views SHALL tell the user plainly what happened and offer the next action, in sentence case, without apology or vague wording, and SHALL keep their existing keys.

#### Scenario: Empty state offers the next step
- **WHEN** an empty state such as `document_list_empty_state` is shown
- **THEN** it states what is missing in one sentence and presents the single action that fills it as the screen's accent control

#### Scenario: Error state names the problem and the fix
- **WHEN** an error view such as `document_list_error_view` is shown
- **THEN** it states what failed and how to resolve it and offers a retry control with its existing key and semantics label

### Requirement: Behaviour, keys, and semantics are unchanged by restyling
The visual refresh SHALL NOT change routes, user-visible behaviour, widget keys, or semantics labels, so existing automated flows keep driving the application unchanged.

#### Scenario: Existing flows pass unchanged
- **WHEN** every end-to-end flow in `integration_test/flows/` runs after the refresh
- **THEN** each flow passes using its existing robots and keys, with edits only to assertions on deliberately rewritten copy

#### Scenario: Design token gallery preview
- **WHEN** a reviewer opens the `DesignTokensGallery` widget preview
- **THEN** every colour role, type role, spacing step, and corner radius is shown in light and dark from fixtures with no live services
