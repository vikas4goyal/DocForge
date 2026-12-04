/// DocScanly's five product type roles on the platform default family.
///
/// The user chose the platform face (Roboto on Android, SF Pro on iOS), so
/// hierarchy comes from size, weight and colour alone. Screens use these roles
/// by name rather than picking Material styles ad hoc, which is what keeps one
/// screen's titles looking like another's.
library;

import 'package:doc_scanly/core/theme/app_palette.dart';
import 'package:material_ui/material_ui.dart';

/// Builds the text theme and names the product roles within it.
abstract final class AppTypography {
  /// The Material 3 text theme re-weighted onto the product roles.
  ///
  /// | Role           | Material style  | Size | Weight |
  /// | -------------- | --------------- | ---- | ------ |
  /// | screen title   | headlineSmall   | 24   | 600    |
  /// | section title  | titleMedium     | 16   | 600    |
  /// | item title     | titleSmall      | 14   | 500    |
  /// | body           | bodyMedium      | 14   | 400    |
  /// | supporting     | bodySmall       | 12   | 400    |
  ///
  /// Sizes are left to the Material 2021 scale; only weight, line height and
  /// colour change, so the platform's own type metrics are kept.
  static TextTheme textTheme(TextTheme base, AppPalette palette) {
    final themed = base.apply(
      bodyColor: palette.ink,
      displayColor: palette.ink,
    );
    return themed.copyWith(
      headlineSmall: themed.headlineSmall?.copyWith(
        fontWeight: FontWeight.w600,
      ),
      titleLarge: themed.titleLarge?.copyWith(fontWeight: FontWeight.w600),
      titleMedium: themed.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: themed.titleSmall?.copyWith(fontWeight: FontWeight.w500),
      bodyMedium: themed.bodyMedium?.copyWith(height: 1.45),
      bodySmall: themed.bodySmall?.copyWith(color: palette.slate),
      labelSmall: themed.labelSmall?.copyWith(color: palette.slate),
    );
  }

  /// The title at the top of a screen.
  static TextStyle? screenTitle(BuildContext context) =>
      Theme.of(context).textTheme.headlineSmall;

  /// The title of a section within a screen.
  static TextStyle? sectionTitle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium;

  /// The name of a document, folder or row.
  static TextStyle? itemTitle(BuildContext context) =>
      Theme.of(context).textTheme.titleSmall;

  /// Running text.
  static TextStyle? body(BuildContext context) =>
      Theme.of(context).textTheme.bodyMedium;

  /// Metadata and hints, in slate.
  static TextStyle? supporting(BuildContext context) =>
      Theme.of(context).textTheme.bodySmall;
}
