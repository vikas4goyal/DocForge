/// Material 3 light and dark themes for DocScanly.
///
/// Dark mode is mandatory, not optional, and every screen must meet WCAG AA
/// contrast in both themes while remaining usable at the maximum system text
/// scale. Centralising the themes here means those guarantees are made once
/// rather than re-derived per screen, and the golden tests exercise both.
library;

import 'package:doc_scanly/core/theme/app_palette.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:material_ui/material_ui.dart';

/// Builds the application's themes.
///
/// Stateless and deterministic: the same inputs always produce the same
/// [ThemeData], which is what keeps golden tests byte-stable.
abstract final class AppTheme {
  /// Seed colour the Material 3 palettes are generated from: the brand indigo.
  static const seedColour = Color(0xFF3F51B5);

  /// Minimum interactive target size, in logical pixels.
  ///
  /// The accessibility requirements mandate at least 48dp on both axes for
  /// every control; applying it through the theme means individual widgets
  /// cannot silently fall below it.
  static const minimumTouchTarget = 48.0;

  /// The light theme.
  static ThemeData get light => build(AppPalette.light, Brightness.light);

  /// The dark theme.
  static ThemeData get dark => build(AppPalette.dark, Brightness.dark);

  /// The light theme for the system's increased-contrast setting.
  static ThemeData get highContrastLight =>
      build(AppPalette.highContrastLight, Brightness.light, contrastLevel: 1);

  /// The dark theme for the system's increased-contrast setting.
  static ThemeData get highContrastDark =>
      build(AppPalette.highContrastDark, Brightness.dark, contrastLevel: 1);

  /// Builds a theme from [palette].
  static ThemeData build(
    AppPalette palette,
    Brightness brightness, {
    double contrastLevel = 0,
  }) {
    final tokens = AppTokens.fromPalette(palette);
    final radii = tokens.radii;
    // `fidelity` keeps the generated tones close to the brand indigo instead of
    // tonalSpot's pastel. The surface and foreground roles are then pinned to
    // the palette so the 60-30-10 allocation is exact rather than whatever the
    // tonal algorithm happens to produce: every Material component that reads
    // `surface`, `surfaceContainer*` or `primary` inherits the allocation.
    final scheme =
        ColorScheme.fromSeed(
          seedColor: seedColour,
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
          contrastLevel: contrastLevel,
        ).copyWith(
          primary: palette.accent,
          onPrimary: palette.onAccent,
          primaryContainer: palette.accentContainer,
          onPrimaryContainer: palette.onAccentContainer,
          secondaryContainer: palette.accentContainer,
          onSecondaryContainer: palette.onAccentContainer,
          surface: palette.paper,
          onSurface: palette.ink,
          onSurfaceVariant: palette.slate,
          surfaceContainerLowest: palette.paper,
          surfaceContainerLow: palette.mist,
          surfaceContainer: palette.mist,
          surfaceContainerHigh: palette.mist,
          surfaceContainerHighest: palette.mistHigh,
          outline: palette.slate,
          outlineVariant: palette.hairline,
          error: palette.danger,
          onError: palette.onDanger,
        );
    final base = ThemeData(brightness: brightness, useMaterial3: true);
    // Built on the full 2021 size table rather than `base.textTheme` alone:
    // ThemeData only merges the sizes in when it is resolved in the tree, so
    // a style handed straight to a component theme (the app bar title, a list
    // row's title) would otherwise carry no size and fall back to 14.
    final textTheme = AppTypography.textTheme(
      Typography.englishLike2021.merge(base.textTheme),
      palette,
    );
    const touch = Size(minimumTouchTarget, minimumTouchTarget);
    final containerShape = RoundedRectangleBorder(
      borderRadius: radii.containerRadius,
    );

    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      visualDensity: VisualDensity.standard,
      scaffoldBackgroundColor: palette.paper,
      canvasColor: palette.paper,
      // Enforces the 48dp floor for every Material tap target rather than
      // relying on each widget to remember.
      materialTapTargetSize: MaterialTapTargetSize.padded,
      textTheme: textTheme,
      extensions: [tokens],

      appBarTheme: AppBarTheme(
        backgroundColor: palette.paper,
        foregroundColor: palette.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
      ),

      // The one accent per screen: only a filled button carries it. The
      // colour comes from `primary` (pinned to the accent) rather than being
      // set here, because a theme-level background would also paint
      // `FilledButton.tonal` solid accent instead of its quieter container.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: touch,
          shape: RoundedRectangleBorder(borderRadius: radii.pillRadius),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: touch,
          foregroundColor: palette.ink,
          side: BorderSide(color: palette.hairline),
          shape: RoundedRectangleBorder(borderRadius: radii.pillRadius),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: touch,
          foregroundColor: palette.ink,
          shape: RoundedRectangleBorder(borderRadius: radii.pillRadius),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: touch,
          foregroundColor: palette.slate,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(borderRadius: radii.containerRadius),
      ),

      cardTheme: CardThemeData(
        elevation: 0,
        color: palette.mist,
        surfaceTintColor: Colors.transparent,
        shape: containerShape,
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.mist,
        selectedColor: palette.accentContainer,
        side: BorderSide.none,
        shape: containerShape,
        labelStyle: TextStyle(color: palette.ink),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.mist,
        hintStyle: TextStyle(color: palette.slate),
        border: OutlineInputBorder(
          borderRadius: radii.containerRadius,
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radii.containerRadius,
          borderSide: BorderSide(color: palette.accent, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: radii.containerRadius,
          borderSide: BorderSide(color: palette.danger),
        ),
      ),
      searchBarTheme: SearchBarThemeData(
        backgroundColor: WidgetStatePropertyAll(palette.mist),
        elevation: const WidgetStatePropertyAll(0),
        shape: WidgetStatePropertyAll(containerShape),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.paper,
        modalBackgroundColor: palette.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(radii.sheet),
          ),
        ),
        dragHandleColor: palette.hairline,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: radii.sheetRadius),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.paper,
        surfaceTintColor: Colors.transparent,
        shape: containerShape,
      ),

      listTileTheme: ListTileThemeData(
        // A row's subtitle is supporting text: without this it would take
        // bodyMedium, which is now the same size as the title.
        titleTextStyle: textTheme.bodyLarge,
        subtitleTextStyle: textTheme.bodySmall,
        minVerticalPadding: 12,
        // Keeps a row tappable at the required size even when its text is
        // short enough to render smaller.
        minTileHeight: minimumTouchTarget,
        iconColor: palette.slate,
        textColor: palette.ink,
        selectedColor: palette.accent,
        selectedTileColor: palette.accentContainer,
        shape: containerShape,
      ),

      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: palette.paper,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: palette.accentContainer,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? palette.onAccentContainer
                : palette.slate,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? palette.ink
                : palette.slate,
          ),
        ),
      ),

      dividerTheme: DividerThemeData(
        color: palette.hairline,
        space: 1,
        thickness: 1,
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: containerShape,
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.accent,
        linearTrackColor: palette.mist,
        circularTrackColor: Colors.transparent,
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? palette.accent : null,
        ),
        checkColor: WidgetStatePropertyAll(palette.onAccent),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? palette.onAccent : null,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? palette.accent : null,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: palette.accentContainer,
          selectedForegroundColor: palette.onAccentContainer,
          foregroundColor: palette.ink,
          side: BorderSide(color: palette.hairline),
        ),
      ),
    );
  }
}

/// Layout breakpoints used to adapt screens across form factors.
///
/// Every screen must adapt to phone and tablet in both orientations without
/// clipping or horizontal overflow, so the thresholds are defined once here
/// rather than as magic numbers scattered through the widget tree.
abstract final class Breakpoints {
  /// Width below which the compact, single-column phone layout applies.
  static const compact = 600.0;

  /// Width at or above which the expanded tablet layout applies.
  static const expanded = 840.0;

  /// Whether [width] should use the compact phone layout.
  static bool isCompact(double width) => width < compact;

  /// Whether [width] should use the expanded tablet layout.
  static bool isExpanded(double width) => width >= expanded;

  /// Number of grid columns appropriate for [width].
  ///
  /// Used by document and folder grids so a tablet uses its extra width rather
  /// than stretching phone-width rows across it.
  static int gridColumnsFor(double width) {
    if (width >= expanded) return 3;
    if (width >= compact) return 2;
    return 1;
  }
}
