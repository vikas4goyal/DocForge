/// A document page shown as paper.
///
/// Every place a document or page appears — thumbnails, the recents strip,
/// the page review strip, the page table and the editor rails — uses this
/// frame, so a page always reads as a page: nearly square corners, a hairline
/// edge and a white face, distinct from the rounded containers around it.
library;

import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:material_ui/material_ui.dart';

/// A page-ratio frame with r4 corners, a hairline border and a white face.
///
/// [child] is the page content (a rendered thumbnail, a placeholder or a
/// loader). The frame takes its key from the caller, so existing widget keys
/// stay where tests and robots expect them.
class PaperSheet extends StatelessWidget {
  /// Creates a paper sheet around [child].
  const PaperSheet({
    this.child,
    this.width,
    this.height,
    this.aspectRatio,
    this.selected = false,
    this.blank = false,
    super.key,
  });

  /// The page content; null shows the bare sheet.
  final Widget? child;

  /// A fixed width, when the caller lays the sheet out itself.
  final double? width;

  /// A fixed height, when the caller lays the sheet out itself.
  final double? height;

  /// Width over height; applied only when no fixed size is given.
  ///
  /// Defaults to none, so the sheet fills what it is given.
  final double? aspectRatio;

  /// Draws the accent selection edge instead of the hairline.
  final bool selected;

  /// Shows the sheet on the mist underlay instead of a white face.
  ///
  /// For a placeholder with nothing rendered yet: a white rectangle with no
  /// content reads as a blank page, which a protected or failed thumbnail is
  /// not.
  final bool blank;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final radius = tokens.radii.pageRadius;
    // The edge is painted in front of the content: a rendered page fills the
    // sheet edge to edge and would otherwise hide the hairline and the
    // selection outline.
    Widget sheet = Container(
      decoration: BoxDecoration(
        color: blank ? tokens.mist : tokens.pageWhite,
        borderRadius: radius,
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: selected ? tokens.accent : tokens.hairline,
          width: selected ? 2 : 1,
        ),
      ),
      child: ClipRRect(borderRadius: radius, child: child),
    );
    final ratio = aspectRatio;
    if (width == null && height == null && ratio != null) {
      sheet = AspectRatio(aspectRatio: ratio, child: sheet);
    }
    return SizedBox(width: width, height: height, child: sheet);
  }
}
