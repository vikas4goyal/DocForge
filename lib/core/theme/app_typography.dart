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
  /// The Material 3 text theme with the product roles one step up the scale.
  ///
  /// | Role           | Material style  | Size | Weight |
  /// | -------------- | --------------- | ---- | ------ |
  /// | screen title   | headlineSmall   | 28   | 600    |
  /// | section title  | titleMedium     | 18   | 600    |
  /// | item title     | titleSmall      | 16   | 500    |
  /// | body           | bodyMedium      | 16   | 400    |
  /// | supporting     | bodySmall       | 14   | 400    |
  ///
  /// One step above the Material 2021 defaults: the app is read on a phone at
  /// arm's length over large page thumbnails, and at the default 14/12 the
  /// names and metadata read small. 16 is what both platforms use for primary
  /// list text, and supporting text never drops below 14 because it is also
  /// the lower-contrast slate. The platform family's own metrics are kept.
  static TextTheme textTheme(TextTheme base, AppPalette palette) {
    final themed = base.apply(
      bodyColor: palette.ink,
      displayColor: palette.ink,
    );
    return themed.copyWith(
      headlineSmall: themed.headlineSmall?.copyWith(
        fontSize: 28,
        height: 1.25,
        fontWeight: FontWeight.w600,
      ),
      titleLarge: themed.titleLarge?.copyWith(fontWeight: FontWeight.w600),
      titleMedium: themed.titleMedium?.copyWith(
        fontSize: 18,
        height: 1.35,
        fontWeight: FontWeight.w600,
      ),
      titleSmall: themed.titleSmall?.copyWith(
        fontSize: 16,
        height: 1.35,
        fontWeight: FontWeight.w500,
      ),
      bodyLarge: themed.bodyLarge?.copyWith(height: 1.45),
      bodyMedium: themed.bodyMedium?.copyWith(fontSize: 16, height: 1.45),
      bodySmall: themed.bodySmall?.copyWith(
        fontSize: 14,
        height: 1.4,
        color: palette.slate,
      ),
      labelLarge: themed.labelLarge?.copyWith(fontSize: 15),
      labelMedium: themed.labelMedium?.copyWith(fontSize: 13),
      labelSmall: themed.labelSmall?.copyWith(
        fontSize: 12,
        color: palette.slate,
      ),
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
