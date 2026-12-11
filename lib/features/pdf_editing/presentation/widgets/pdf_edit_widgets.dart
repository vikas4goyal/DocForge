/// The building blocks of the PDF editor.
library;

import 'package:doc_scanly/core/formatting/display_formatting.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/paper_sheet.dart';
import 'package:doc_scanly/features/pdf_editing/domain/pdf_edit_rules.dart';
import 'package:doc_scanly/features/pdf_editing/presentation/pdf_edit_keys.dart';
import 'package:material_ui/material_ui.dart';

/// Builds the thumbnail image for a page.
///
/// Injected from the composition root because rendering a PDF page is
/// plugin-backed and cannot happen in a test or a preview — the same reason the
/// viewer's page surface is injected. The editor stays previewable and
/// golden-testable with a coloured placeholder.
typedef PageThumbnailBuilder =
    Widget Function(BuildContext context, int pageIndex);

/// One selectable page in the editor's grid.
///
/// Announces its page number *and* its selection state, which the
/// accessibility scenario requires — a thumbnail that only said "page 3" would
/// give a screen-reader user no way to know what they had chosen.
class PdfPageTile extends StatelessWidget {
  /// Creates a tile for the page at [index].
  const PdfPageTile({
    required this.index,
    required this.pageCount,
    required this.isSelected,
    required this.thumbnailBuilder,
    super.key,
    this.onTap,
  });

  /// Zero-based position of the page.
  final int index;

  /// How many pages the document has.
  final int pageCount;

  /// Whether this page is selected.
  final bool isSelected;

  /// Builds the page image.
  final PageThumbnailBuilder thumbnailBuilder;

  /// Invoked when the page is tapped.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final spacing = tokens.spacing;

    return Semantics(
      button: true,
      selected: isSelected,
      label: PdfEditRules.pageSemanticsLabel(
        index + 1,
        pageCount: pageCount,
        isSelected: isSelected,
      ),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: tokens.radii.pageRadius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // The page reads as paper: r4, hairline, and the accent edge only
            // when selected.
            PaperSheet(
              selected: isSelected,
              child: thumbnailBuilder(context, index),
            ),
            Positioned(
              left: spacing.xs,
              bottom: spacing.xs,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.mist,
                  borderRadius: tokens.radii.pillRadius,
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: spacing.s,
                    vertical: spacing.xs / 2,
                  ),
                  child: Text(
                    '${index + 1}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ),
            ),
            if (isSelected)
              Positioned(
                right: spacing.xs,
                top: spacing.xs,
                // A paper disc behind the check keeps the accent legible on
                // the white page face in both themes.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.paper,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.check_circle, color: tokens.accent),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One editing action in the editor's toolbar.
class PdfEditActionButton extends StatelessWidget {
  /// Creates a button for [operation].
  const PdfEditActionButton({
    required this.operation,
    required this.icon,
    super.key,
    this.onPressed,
  });

  /// The operation this button invokes.
  final PdfEditOperation operation;

  /// The icon shown.
  final IconData icon;

  /// Invoked when pressed. A null handler disables the button.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      // The semantics label goes on the Icon, not in `tooltip`: a tooltip is
      // announced as a tooltip, which leaves an icon-only button with nothing
      // actionable to say.
      icon: Icon(icon, semanticLabel: operation.semanticsLabel),
      tooltip: operation.label,
    );
  }
}

/// The preview of how a watermark will look.
///
/// Required by the spec before the watermark is applied: a user who cannot see
/// what "DRAFT" will look like across their document has to apply it to find
/// out, and applying it rewrites the file.
class WatermarkPreview extends StatelessWidget {
  /// Creates a preview of [text].
  const WatermarkPreview({required this.text, super.key, this.page});

  /// The watermark text.
  final String text;

  /// First-page thumbnail shown beneath the watermark when available.
  final Widget? page;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.tokens;
    final spacing = tokens.spacing;

    return Container(
      key: PdfEditKeys.watermarkPreview,
      height: 240,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tokens.mist,
        border: Border.all(color: tokens.hairline),
        borderRadius: tokens.radii.containerRadius,
      ),
      // The page is a paper sheet centred on the mist container, so the
      // preview reads as "this page, watermarked" rather than as a card.
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(spacing.l),
          child: PaperSheet(
            aspectRatio: _pageAspectRatio,
            blank: page == null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ?page,
                if (page == null)
                  Center(
                    child: Icon(
                      Icons.picture_as_pdf_outlined,
                      size: 48,
                      color: tokens.slate,
                    ),
                  ),
                ColoredBox(color: tokens.paper.withValues(alpha: 0.12)),
                Center(
                  child: Transform.rotate(
                    angle: -0.4,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: spacing.s),
                      // The preview must show the whole watermark: a long
                      // label scales down to the sheet, a short one keeps
                      // its full size.
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: tokens.paper,
                            borderRadius: tokens.radii.pillRadius,
                          ),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: spacing.m,
                              vertical: spacing.xs,
                            ),
                            child: Text(
                              text.trim().isEmpty ? 'DRAFT' : text.trim(),
                              maxLines: 1,
                              softWrap: false,
                              style: theme.textTheme.titleLarge?.copyWith(
                                color: tokens.ink,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Width over height of a portrait page (close to A4 and US Letter).
  static const double _pageAspectRatio = 0.72;
}

/// The document's metadata, as the metadata view shows it.
class PdfMetadataView extends StatelessWidget {
  /// Creates the view over [metadata].
  const PdfMetadataView({required this.metadata, super.key});

  /// What to display.
  final PdfMetadata metadata;

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[
      ('Title', metadata.title),
      ('Pages', '${metadata.pageCount}'),
      ('Size', DisplayFormatting.fileSize(metadata.sizeInBytes)),
      ('Created', DisplayFormatting.date(metadata.createdAt)),
      ('Modified', DisplayFormatting.date(metadata.updatedAt)),
      ('Protected', metadata.isProtected ? 'Yes' : 'No'),
    ];

    return Column(
      key: PdfEditKeys.metadataView,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (label, value) in rows)
          Semantics(
            // Name and value together, so a screen reader announces "Pages, 7"
            // rather than reading a label and a number as separate items the
            // user has to associate themselves.
            label: PdfEditSemantics.metadataRow(label, value),
            excludeSemantics: true,
            child: ListTile(
              dense: true,
              title: Text(label),
              // A bare Text rather than a Flexible one: a ListTile's trailing
              // slot is not a Flex, so a Flexible there is a parent-data error
              // at runtime. The width bound comes from the ConstrainedBox.
              trailing: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The list of documents being merged, in the order chosen.
///
/// Reorderable, because "merge order is user-controlled" is a requirement in
/// its own right and a fixed list would satisfy neither half of it.
class MergeOrderList extends StatelessWidget {
  /// Creates the list over [titles], in their current order.
  const MergeOrderList({
    required this.titles,
    required this.onReorder,
    super.key,
  });

  /// The document titles, in merge order.
  final List<String> titles;

  /// Invoked with the old and new index when the user reorders.
  final void Function(int oldIndex, int newIndex) onReorder;

  @override
  Widget build(BuildContext context) {
    return ReorderableListView.builder(
      key: PdfEditKeys.mergeOrderList,
      shrinkWrap: true,
      itemCount: titles.length,
      // `onReorderItem` rather than the deprecated `onReorder`: it adjusts the
      // new index for the removed item, which `onReorder` left to every caller
      // to get right.
      onReorderItem: onReorder,
      itemBuilder: (context, index) => ListTile(
        key: ValueKey('merge_item_$index'),
        leading: Text('${index + 1}', style: AppTypography.supporting(context)),
        title: Text(
          titles[index],
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(
          Icons.drag_handle,
          semanticLabel: 'Drag to reorder',
        ),
      ),
    );
  }
}
