/// The named colour values every DocScanly theme is built from.
///
/// These are the only colour literals in `lib/` outside preview fixtures:
/// `tool/check_design_tokens.dart` rejects a `Color(0x…)` or `Colors.*`
/// anywhere else. Screens never read this file directly; they read the
/// resolved roles from `Theme.of(context).colorScheme` or `context.tokens`, so
/// light, dark and high contrast all come from one switch.
library;

import 'package:material_ui/material_ui.dart';

/// One complete set of colour roles for a brightness and contrast level.
///
/// The 60-30-10 allocation is: [paper] for 60% of every screen (scaffolds,
/// grids, lists), [mist] and [slate] for the 30% (containers, chips, inputs,
/// sheets, secondary text), and [accent] for the 10% (the one filled action,
/// selection, focus and progress).
@immutable
class AppPalette {
  /// Creates a palette from its roles.
  const AppPalette({
    required this.paper,
    required this.mist,
    required this.mistHigh,
    required this.hairline,
    required this.ink,
    required this.slate,
    required this.accent,
    required this.onAccent,
    required this.accentContainer,
    required this.onAccentContainer,
    required this.danger,
    required this.onDanger,
  });

  /// The 60%: scaffold, grid and list background.
  final Color paper;

  /// The 30%: containers, chips, inputs, sheets and unselected navigation.
  final Color mist;

  /// A raised step of [mist], for a container inside a container.
  final Color mistHigh;

  /// The 1dp separator around paper sheets and between groups.
  final Color hairline;

  /// Primary text and icons.
  final Color ink;

  /// Secondary text and icons; part of the 30%.
  final Color slate;

  /// The 10%: one filled action, selection, focus and progress.
  final Color accent;

  /// Text and icons drawn on [accent].
  final Color onAccent;

  /// A quiet accent tint, for a selected chip or row.
  final Color accentContainer;

  /// Text and icons drawn on [accentContainer].
  final Color onAccentContainer;

  /// Destructive actions and errors only.
  final Color danger;

  /// Text and icons drawn on [danger].
  final Color onDanger;

  /// The light palette.
  static const light = AppPalette(
    paper: Color(0xFFF6F7FB),
    mist: Color(0xFFE4E7F3),
    mistHigh: Color(0xFFD9DDEC),
    hairline: Color(0xFFC9CDDD),
    ink: Color(0xFF1A1D2B),
    slate: Color(0xFF555A72),
    accent: Color(0xFF3F51B5),
    onAccent: Color(0xFFFFFFFF),
    accentContainer: Color(0xFFDDE1FF),
    onAccentContainer: Color(0xFF14206B),
    danger: Color(0xFFB3261E),
    onDanger: Color(0xFFFFFFFF),
  );

  /// The dark palette.
  static const dark = AppPalette(
    paper: Color(0xFF11131C),
    mist: Color(0xFF1E2233),
    mistHigh: Color(0xFF282D42),
    hairline: Color(0xFF3A3F57),
    ink: Color(0xFFE7E9F3),
    slate: Color(0xFFA5AAC2),
    accent: Color(0xFFAEB8FF),
    onAccent: Color(0xFF141A4A),
    accentContainer: Color(0xFF2E3A8C),
    onAccentContainer: Color(0xFFDDE1FF),
    danger: Color(0xFFF2B8B5),
    onDanger: Color(0xFF601410),
  );

  /// The light palette for the system's increased-contrast setting.
  ///
  /// Derived from [light] by darkening every foreground role until it reaches
  /// 7:1 on [paper] and on [mist]; the surfaces stay the same so the layout
  /// reads identically.
  static const highContrastLight = AppPalette(
    paper: Color(0xFFF6F7FB),
    mist: Color(0xFFE4E7F3),
    mistHigh: Color(0xFFD9DDEC),
    hairline: Color(0xFF6A6F86),
    ink: Color(0xFF0B0D16),
    slate: Color(0xFF33374C),
    accent: Color(0xFF26338A),
    onAccent: Color(0xFFFFFFFF),
    accentContainer: Color(0xFFDDE1FF),
    onAccentContainer: Color(0xFF0A124A),
    danger: Color(0xFF7F1510),
    onDanger: Color(0xFFFFFFFF),
  );

  /// The dark palette for the system's increased-contrast setting.
  ///
  /// Derived from [dark] by lightening every foreground role until it reaches
  /// 7:1 on [paper] and on [mist].
  static const highContrastDark = AppPalette(
    paper: Color(0xFF11131C),
    mist: Color(0xFF1E2233),
    mistHigh: Color(0xFF282D42),
    hairline: Color(0xFF9DA2BA),
    ink: Color(0xFFFFFFFF),
    slate: Color(0xFFD3D6E6),
    accent: Color(0xFFD3D8FF),
    onAccent: Color(0xFF0A0F33),
    accentContainer: Color(0xFF2E3A8C),
    onAccentContainer: Color(0xFFFFFFFF),
    danger: Color(0xFFFFD9D6),
    onDanger: Color(0xFF400B08),
  );

  /// The background a PDF page is drawn on, whatever the theme.
  ///
  /// A page is the user's document: it renders as it would print, so it stays
  /// white in dark mode rather than taking the [paper] surface.
  static const pageWhite = Color(0xFFFFFFFF);

  /// The scrim behind camera and crop controls.
  ///
  /// The camera preview is a live image of unknown brightness, so controls
  /// over it sit on a fixed dark scrim rather than a theme surface.
  static const cameraScrim = Color(0xB3000000);

  /// Text and icons drawn on [cameraScrim].
  static const cameraOnScrim = Color(0xFFFFFFFF);
}
