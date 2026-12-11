# Spec Delta

## MODIFIED Requirements

### Requirement: Material 3 theming and dark mode
The application SHALL use Material 3 on Android and adaptive Cupertino affordances on iOS where platform conventions materially differ, SHALL render every surface from the shared design tokens, and SHALL support light, dark and system-following theme modes.

#### Scenario: System dark mode
- **WHEN** the theme setting is set to follow the system and the device switches to dark mode
- **THEN** the entire application, including the platform-adaptive bottom bar, re-renders using the platform-appropriate dark colour scheme without requiring a restart

#### Scenario: Explicit theme selection
- **WHEN** the user selects the light or dark theme explicitly in settings
- **THEN** that theme is applied to Material and adaptive Cupertino surfaces regardless of the system setting and persists across launches

#### Scenario: Create is the shell's accent action
- **WHEN** the tab bar with key `app_tab_scaffold` is shown on Android or iOS in light or dark mode
- **THEN** the Create control `Key('app_tab_create')` is the bar's only filled-accent control, the selected destination uses the accent indicator, unselected destinations use the secondary token role, and the existing tab keys and semantics labels are unchanged

#### Scenario: High-contrast shell
- **WHEN** the device requests high contrast
- **THEN** the shell and every destination render with the high-contrast token set in both light and dark themes
