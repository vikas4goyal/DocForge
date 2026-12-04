/// The title of a section within a screen, with an optional action.
library;

import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:material_ui/material_ui.dart';

/// A section title in sentence case, with an optional trailing action.
///
/// Replaces the ad-hoc `Row(Text, Spacer, TextButton)` combinations so every
/// section heading in the app has the same weight, spacing and semantics.
class AppSectionHeader extends StatelessWidget {
  /// Creates a header titled [title].
  const AppSectionHeader({
    required this.title,
    this.action,
    this.padding,
    super.key,
  });

  /// The section's name, in sentence case.
  final String title;

  /// A trailing control, such as "See all"; it keeps its own key.
  final Widget? action;

  /// Overrides the default horizontal gutter.
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tokens.spacing;
    return Padding(
      padding:
          padding ??
          EdgeInsets.fromLTRB(spacing.l, spacing.l, spacing.s, spacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: AppTypography.sectionTitle(context),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}
