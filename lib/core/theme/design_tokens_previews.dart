/// The design-token gallery: every colour role, type role, radius and the
/// shared paper sheet, on one screen per theme.
///
/// This is the page to review before any screen is restyled — if a role reads
/// wrongly here it reads wrongly everywhere.
library;

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/previews/preview_scaffold.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/app_section_header.dart';
import 'package:doc_scanly/core/widgets/app_state_views.dart';
import 'package:doc_scanly/core/widgets/paper_sheet.dart';
import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';

/// Shows every token of the ambient theme.
class DesignTokensGallery extends StatelessWidget {
  /// Creates the gallery.
  const DesignTokensGallery({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final scheme = Theme.of(context).colorScheme;
    final spacing = tokens.spacing;
    final swatches = <(String, String, Color, Color)>[
      ('paper', '60 — screens, grids, lists', tokens.paper, tokens.ink),
      ('mist', '30 — containers, inputs, sheets', tokens.mist, tokens.ink),
      ('slate', '30 — secondary text', tokens.paper, tokens.slate),
      ('accent', '10 — the one action', tokens.accent, tokens.onAccent),
      ('danger', 'errors and destructive', tokens.paper, tokens.danger),
    ];
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.symmetric(vertical: spacing.l),
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: spacing.l),
              child: Text(
                'DocScanly tokens',
                style: AppTypography.screenTitle(context),
              ),
            ),
            const AppSectionHeader(title: 'Colour, 60-30-10'),
            for (final (name, role, background, foreground) in swatches)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: spacing.l,
                  vertical: spacing.xs,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: background,
                    borderRadius: tokens.radii.containerRadius,
                    border: Border.all(color: tokens.hairline),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(spacing.m),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            style: AppTypography.itemTitle(
                              context,
                            )?.copyWith(color: foreground),
                          ),
                        ),
                        Flexible(
                          flex: 2,
                          child: Text(
                            role,
                            textAlign: TextAlign.end,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.supporting(
                              context,
                            )?.copyWith(color: foreground),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const AppSectionHeader(title: 'Type roles'),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: spacing.l),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: spacing.s,
                children: [
                  Text(
                    'Screen title',
                    style: AppTypography.screenTitle(context),
                  ),
                  Text(
                    'Section title',
                    style: AppTypography.sectionTitle(context),
                  ),
                  Text('Item title', style: AppTypography.itemTitle(context)),
                  Text(
                    'Body text reads at 14 with a 1.45 line height, so a '
                    'paragraph of explanation stays comfortable.',
                    style: AppTypography.body(context),
                  ),
                  Text(
                    'Supporting · 3 pages · 2.4 MB',
                    style: AppTypography.supporting(context),
                  ),
                ],
              ),
            ),
            const AppSectionHeader(title: 'Shape: page, container, sheet'),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: spacing.l),
              child: Row(
                spacing: spacing.l,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const PaperSheet(width: 72, height: 96),
                  const PaperSheet(width: 72, height: 96, selected: true),
                  Container(
                    width: 96,
                    height: 64,
                    decoration: BoxDecoration(
                      color: tokens.mist,
                      borderRadius: tokens.radii.containerRadius,
                    ),
                  ),
                  Expanded(
                    child: Container(
                      height: 64,
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        border: Border.all(color: tokens.hairline),
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(tokens.radii.sheet),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const AppSectionHeader(title: 'Controls'),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: spacing.l),
              child: Wrap(
                spacing: spacing.s,
                runSpacing: spacing.s,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () {},
                    icon: const Icon(Icons.document_scanner_outlined),
                    label: const Text('Scan a document'),
                  ),
                  OutlinedButton(onPressed: () {}, child: const Text('Import')),
                  TextButton(onPressed: () {}, child: const Text('Cancel')),
                  const Chip(label: Text('Receipts')),
                  Switch(value: true, onChanged: (_) {}),
                  Checkbox(value: true, onChanged: (_) {}),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.all(spacing.l),
              child: const TextField(
                decoration: InputDecoration(
                  hintText: 'Search documents',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The gallery on a phone, light: the default review surface.
@Preview(
  name: 'Design tokens — default, phone, light',
  group: 'Core / Design tokens',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
)
Widget designTokensPhoneLight() => const DesignTokensGallery();

/// The gallery on a phone, dark.
@Preview(
  name: 'Design tokens — phone, dark',
  group: 'Core / Design tokens',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget designTokensPhoneDark() => const DesignTokensGallery();

/// The gallery on a tablet, light.
@Preview(
  name: 'Design tokens — tablet, light',
  group: 'Core / Design tokens',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
)
Widget designTokensTabletLight() => const DesignTokensGallery();

/// The gallery on a tablet, dark.
@Preview(
  name: 'Design tokens — tablet, dark',
  group: 'Core / Design tokens',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget designTokensTabletDark() => const DesignTokensGallery();

/// The gallery at twice the text size, to check the type roles wrap.
@Preview(
  name: 'Design tokens — long content, large text',
  group: 'Core / Design tokens',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
  textScaleFactor: 2,
)
Widget designTokensLargeText() => const DesignTokensGallery();

/// The shared loading view on the tokens.
@Preview(
  name: 'Design tokens — loading state',
  group: 'Core / Design tokens',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget designTokensLoading() => const Scaffold(
  body: AppProgressIndicator(completed: 2, total: 5, label: 'Preparing pages'),
);

/// The shared empty view on the tokens: one accent action.
@Preview(
  name: 'Design tokens — empty state',
  group: 'Core / Design tokens',
  theme: appPreviewTheme,
)
Widget designTokensEmpty() => Scaffold(
  body: AppEmptyState(
    title: 'No documents yet',
    message: 'Scan a page or import a PDF to start your library.',
    icon: Icons.description_outlined,
    actionLabel: 'Scan a document',
    onAction: () {},
  ),
);

/// The shared error view on the tokens: what failed, and the fix.
@Preview(
  name: 'Design tokens — error state',
  group: 'Core / Design tokens',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget designTokensError() => Scaffold(
  body: AppErrorView(failure: const Failure.storage(), onRetry: () {}),
);
