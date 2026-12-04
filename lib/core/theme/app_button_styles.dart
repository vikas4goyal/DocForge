/// Button styles the theme cannot express on its own.
library;

import 'package:material_ui/material_ui.dart';

/// Named button styles shared across features.
abstract final class AppButtonStyles {
  /// A filled button that confirms a permanent, unrecoverable deletion.
  ///
  /// The danger colour is kept for what cannot be undone, so only a permanent
  /// delete takes it; a recoverable move to Trash keeps the accent. Defined
  /// once here so every feature's delete confirmation looks the same.
  static ButtonStyle destructive(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(
      backgroundColor: scheme.error,
      foregroundColor: scheme.onError,
    );
  }
}
