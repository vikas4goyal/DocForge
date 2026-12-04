/// The reusable controls of the enhancement screen.
library;

import 'dart:io';

import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/features/image_enhancement/domain/enhancement_rules.dart';
import 'package:doc_scanly/features/image_enhancement/presentation/enhance_keys.dart';
import 'package:material_ui/material_ui.dart';

/// A selectable enhancement filter.
///
/// Named `EnhancementFilterChip` rather than `FilterChip` because Material
/// already ships a widget by that name; a screen importing both would not
/// compile, and the ambiguity would be resolved differently in each file.
///
/// Announces its name and whether it is selected, which the spec requires of
/// the filter list under a screen reader.
class EnhancementFilterChip extends StatelessWidget {
  /// Creates a chip for [filter].
  const EnhancementFilterChip({
    required this.filter,
    required this.selected,
    super.key,
    this.onSelected,
  });

  /// The filter this chip selects.
  final EnhancementFilter filter;

  /// Whether this filter is the active one.
  final bool selected;

  /// Called when the chip is activated.
  final ValueChanged<EnhancementFilter>? onSelected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: filter.label,
      hint: filter.description,
      child: ExcludeSemantics(
        child: ChoiceChip(
          key: EnhanceKeys.forFilter(filter),
          label: Text(filter.label),
          selected: selected,
          onSelected: onSelected == null
              ? null
              : (_) => onSelected!.call(filter),
        ),
      ),
    );
  }
}

/// A labelled slider for one enhancement adjustment.
///
/// Exposes its current value to screen readers as a percentage rather than as
/// the raw decimal offset: "brightness, 30%" is something a listener can
/// act on, where "brightness, 0.3" requires knowing the scale.
class AdjustmentSlider extends StatelessWidget {
  /// Creates a slider for the adjustment named [label].
  const AdjustmentSlider({
    required this.label,
    required this.value,
    required this.onChanged,
    super.key,
    this.min = EnhancementRules.minBrightness,
    this.max = EnhancementRules.maxBrightness,
    this.enabled = true,
  });

  /// The adjustment's name.
  final String label;

  /// The current value.
  final double value;

  /// Called as the value changes.
  final ValueChanged<double> onChanged;

  /// The lowest selectable value.
  final double min;

  /// The highest selectable value.
  final double max;

  /// Whether the control accepts input.
  final bool enabled;

  double get _boundedValue => value.clamp(min, max);

  /// The bounded adjustment value as a percentage, for display and semantics.
  String get _displayValue => '${(_boundedValue * 100).round()}%';

  @override
  Widget build(BuildContext context) {
    return Semantics(
      slider: true,
      enabled: enabled,
      label: label,
      value: _displayValue,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(label, style: AppTypography.itemTitle(context)),
                ),
                SizedBox(width: context.tokens.spacing.s),
                Text(_displayValue, style: AppTypography.supporting(context)),
              ],
            ),
            // Deliberately unkeyed. The key belongs to this widget, which is
            // what the spec names and what a test targets; repeating it on the
            // inner Slider would put two widgets under one key and make every
            // finder for it ambiguous.
            Slider(
              value: _boundedValue,
              min: min,
              max: max,
              onChanged: enabled ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// The page image as the current settings would render it.
///
/// Always drawn on a neutral surface rather than on the theme's background:
/// judging an enhancement against a dark surround makes every result look
/// brighter than it is, and the spec requires the preview to be accurate in
/// dark mode specifically.
class EnhancementPreview extends StatefulWidget {
  /// Creates a preview of the image at [imagePath].
  const EnhancementPreview({
    required this.imagePath,
    super.key,
    this.isRendering = false,
    this.onPhysicalLongestEdgeChanged,
  });

  /// The image to display, or null when there is nothing to show.
  final String? imagePath;

  /// Whether a newer preview is currently being rendered.
  final bool isRendering;

  /// Reports the rounded physical-pixel longest edge of this preview view.
  final ValueChanged<int>? onPhysicalLongestEdgeChanged;

  @override
  State<EnhancementPreview> createState() => _EnhancementPreviewState();
}

class _EnhancementPreviewState extends State<EnhancementPreview> {
  int? _lastReportedDimension;

  @override
  Widget build(BuildContext context) {
    final path = widget.imagePath;

    return LayoutBuilder(
      builder: (context, constraints) {
        _reportPhysicalDimension(context, constraints);
        return Semantics(
          image: true,
          label: EnhanceSemantics.pagePreview,
          child: ExcludeSemantics(
            child: ColoredBox(
              // A fixed neutral grey in both themes, so the same enhancement
              // is judged against the same surround whichever theme is active.
              color: _neutralSurround(context.tokens),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (path != null)
                    Image.file(
                      File(path),
                      key: EnhanceKeys.preview,
                      fit: BoxFit.contain,
                      // A preview file that cannot be read is not fatal: the
                      // settings remain valid and the next render may succeed.
                      errorBuilder: (context, error, stackTrace) =>
                          const _PreviewPlaceholder(),
                    )
                  else
                    const _PreviewPlaceholder(),
                  // Keep the previous preview visible while its replacement
                  // renders so slider changes never make the image blink.
                  if (widget.isRendering)
                    Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: EdgeInsets.all(context.tokens.spacing.m),
                        child: const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _reportPhysicalDimension(
    BuildContext context,
    BoxConstraints constraints,
  ) {
    final callback = widget.onPhysicalLongestEdgeChanged;
    if (callback == null) return;
    final dimension = EnhancementRules.previewDimensionFor(
      logicalLongestEdge: constraints.biggest.longestSide,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    if (_lastReportedDimension == dimension) return;
    _lastReportedDimension = dimension;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _lastReportedDimension == dimension) callback(dimension);
    });
  }
}

/// The mid grey the page preview sits on, identical in every theme.
///
/// The palette has no neutral-grey role, so it is mixed from the two colours
/// that never change with the theme: the page white and the camera scrim at
/// full opacity. 54% of the way to black gives #757575, within a step of the
/// 18%-reflectance mid grey a photo is conventionally judged against: neither
/// so dark that every result looks brighter than it is, nor so light that it
/// does the opposite.
Color _neutralSurround(AppTokens tokens) => Color.lerp(
  tokens.pageWhite,
  tokens.cameraScrim.withValues(alpha: 1),
  0.54,
)!;

/// Stands in for a page image that cannot be displayed.
class _PreviewPlaceholder extends StatelessWidget {
  const _PreviewPlaceholder();

  @override
  Widget build(BuildContext context) => Center(
    child: Icon(
      Icons.image_outlined,
      size: 48,
      color: context.tokens.cameraOnScrim.withValues(alpha: 0.7),
    ),
  );
}
