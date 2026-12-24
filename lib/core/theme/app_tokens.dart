/// The design tokens every screen reads through `context.tokens`.
///
/// Material's [ColorScheme] has no names for some of DocScanly's roles —
/// the paper and mist surfaces, the slate secondary colour — and nothing at all
/// for spacing, the radius hierarchy or motion. [AppTokens] carries them as a
/// [ThemeExtension], so they switch with the theme (including animated
/// light/dark transitions) and a widget never hard-codes a value.
library;

import 'package:doc_scanly/core/theme/app_palette.dart';
import 'package:material_ui/material_ui.dart';

/// Spacing steps, in logical pixels.
///
/// Every gap and padding in the app is one of these, so rhythm is consistent
/// without per-screen judgement calls.
@immutable
class AppSpacing {
  /// Creates the spacing scale.
  const AppSpacing();

  /// Hairline gaps: an icon and its label.
  double get xs => 4;

  /// Tight gaps inside a component.
  double get s => 8;

  /// Gaps between related items in a group.
  double get m => 12;

  /// The default gap, and the phone screen gutter.
  double get l => 16;

  /// Gaps between sections, and the tablet screen gutter.
  double get xl => 24;

  /// Large separations, such as above an empty-state illustration.
  double get xxl => 32;

  /// The horizontal screen gutter for a layout [width].
  ///
  /// 16 on phones, 24 from 600dp, matching the compact breakpoint.
  double gutterFor(double width) => width >= 600 ? xl : l;

  /// The widest a single column of rows or form controls grows, gutters
  /// included.
  ///
  /// Past this a text field or a button stops reading as one control and the
  /// screen looks like a phone layout stretched over a tablet.
  double get readableWidth => 720;

  /// The space left each side when a single column is centred in [width].
  ///
  /// Zero until the layout is wider than [readableWidth].
  double readableInsetFor(double width) =>
      width > readableWidth ? (width - readableWidth) / 2 : 0;

  /// The horizontal gutter for a screen that is one column of rows or controls.
  ///
  /// [gutterFor] plus [readableInsetFor]. Used as padding inside the scrollable
  /// rather than as a width around it, so the whole screen still scrolls.
  double readableGutterFor(double width) =>
      gutterFor(width) + readableInsetFor(width);
}

/// The three-step radius hierarchy: shape tells the user what a thing is.
@immutable
class AppRadii {
  /// Creates the radius scale.
  const AppRadii();

  /// A document page: nearly square corners, close to real paper.
  double get page => 4;

  /// Groups, chips, inputs and cards.
  double get container => 16;

  /// Bottom sheets and dialogs (the Material 3 large shape).
  double get sheet => 28;

  /// A fully rounded pill, such as the Create action.
  double get pill => 999;

  /// [page] as a border radius.
  BorderRadius get pageRadius => BorderRadius.circular(page);

  /// [container] as a border radius.
  BorderRadius get containerRadius => BorderRadius.circular(container);

  /// [sheet] as a border radius.
  BorderRadius get sheetRadius => BorderRadius.circular(sheet);

  /// [pill] as a border radius.
  BorderRadius get pillRadius => BorderRadius.circular(pill);
}

/// Motion durations.
///
/// Each is zero when the platform asks for reduced motion; read them through
/// [AppTokens.motion] with [AppMotion.resolve] so that setting is honoured.
@immutable
class AppMotion {
  /// Creates motion durations; [reduced] zeroes them all.
  const AppMotion({this.reduced = false});

  /// Whether the platform asked for reduced motion.
  final bool reduced;

  /// A state change inside a control, such as a selection tick.
  Duration get quick =>
      reduced ? Duration.zero : const Duration(milliseconds: 120);

  /// A thumbnail or content fading in.
  Duration get standard =>
      reduced ? Duration.zero : const Duration(milliseconds: 200);

  /// A sheet or panel entering.
  Duration get emphasised =>
      reduced ? Duration.zero : const Duration(milliseconds: 320);

  /// The easing every transition uses.
  Curve get curve => Curves.easeOutCubic;

  /// These durations, zeroed when [context] asks for reduced motion.
  AppMotion resolve(BuildContext context) =>
      AppMotion(reduced: MediaQuery.maybeDisableAnimationsOf(context) ?? false);
}

/// DocScanly's design tokens, delivered through the theme.
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  /// Creates tokens from their colour roles.
  const AppTokens({
    required this.paper,
    required this.mist,
    required this.mistHigh,
    required this.hairline,
    required this.ink,
    required this.slate,
    required this.accent,
    required this.onAccent,
    required this.danger,
    this.spacing = const AppSpacing(),
    this.radii = const AppRadii(),
    this.motion = const AppMotion(),
  });

  /// Tokens for [palette].
  factory AppTokens.fromPalette(AppPalette palette) => AppTokens(
    paper: palette.paper,
    mist: palette.mist,
    mistHigh: palette.mistHigh,
    hairline: palette.hairline,
    ink: palette.ink,
    slate: palette.slate,
    accent: palette.accent,
    onAccent: palette.onAccent,
    danger: palette.danger,
  );

  /// The 60%: scaffold, grid and list background.
  final Color paper;

  /// The 30%: containers, chips, inputs and sheets.
  final Color mist;

  /// A raised step of [mist], for a container inside a container.
  final Color mistHigh;

  /// The 1dp separator around paper sheets.
  final Color hairline;

  /// Primary text and icons.
  final Color ink;

  /// Secondary text and icons; part of the 30%.
  final Color slate;

  /// The 10%: the one filled action, selection, focus and progress.
  final Color accent;

  /// Text and icons on [accent].
  final Color onAccent;

  /// Destructive actions and errors only.
  final Color danger;

  /// The spacing scale.
  final AppSpacing spacing;

  /// The radius hierarchy.
  final AppRadii radii;

  /// Motion durations; resolve against the context for reduced motion.
  final AppMotion motion;

  /// The background a PDF page is drawn on in every theme.
  Color get pageWhite => AppPalette.pageWhite;

  /// The scrim behind camera and crop controls.
  Color get cameraScrim => AppPalette.cameraScrim;

  /// Text and icons on [cameraScrim].
  Color get cameraOnScrim => AppPalette.cameraOnScrim;

  @override
  AppTokens copyWith({
    Color? paper,
    Color? mist,
    Color? mistHigh,
    Color? hairline,
    Color? ink,
    Color? slate,
    Color? accent,
    Color? onAccent,
    Color? danger,
    AppSpacing? spacing,
    AppRadii? radii,
    AppMotion? motion,
  }) => AppTokens(
    paper: paper ?? this.paper,
    mist: mist ?? this.mist,
    mistHigh: mistHigh ?? this.mistHigh,
    hairline: hairline ?? this.hairline,
    ink: ink ?? this.ink,
    slate: slate ?? this.slate,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    danger: danger ?? this.danger,
    spacing: spacing ?? this.spacing,
    radii: radii ?? this.radii,
    motion: motion ?? this.motion,
  );

  @override
  AppTokens lerp(covariant AppTokens? other, double t) {
    if (other == null) return this;
    // Only colours animate; the scales are identical in every theme, so the
    // nearer side's value is taken rather than interpolated.
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppTokens(
      paper: mix(paper, other.paper),
      mist: mix(mist, other.mist),
      mistHigh: mix(mistHigh, other.mistHigh),
      hairline: mix(hairline, other.hairline),
      ink: mix(ink, other.ink),
      slate: mix(slate, other.slate),
      accent: mix(accent, other.accent),
      onAccent: mix(onAccent, other.onAccent),
      danger: mix(danger, other.danger),
      spacing: t < 0.5 ? spacing : other.spacing,
      radii: t < 0.5 ? radii : other.radii,
      motion: t < 0.5 ? motion : other.motion,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppTokens &&
      other.paper == paper &&
      other.mist == mist &&
      other.mistHigh == mistHigh &&
      other.hairline == hairline &&
      other.ink == ink &&
      other.slate == slate &&
      other.accent == accent &&
      other.onAccent == onAccent &&
      other.danger == danger &&
      other.motion.reduced == motion.reduced;

  @override
  int get hashCode => Object.hash(
    paper,
    mist,
    mistHigh,
    hairline,
    ink,
    slate,
    accent,
    onAccent,
    danger,
    motion.reduced,
  );
}

/// Reads [AppTokens] from the ambient theme.
extension AppTokensContext on BuildContext {
  /// The tokens of the current theme.
  ///
  /// Falls back to the light tokens when a theme without them is in scope
  /// (a bare widget test), so a missing extension never crashes a screen.
  AppTokens get tokens =>
      Theme.of(this).extension<AppTokens>() ??
      AppTokens.fromPalette(AppPalette.light);
}
