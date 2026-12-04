/// Widget previews for the paper sheet and the section header.
library;

import 'package:doc_scanly/core/previews/preview_scaffold.dart';
import 'package:doc_scanly/core/widgets/app_section_header.dart';
import 'package:doc_scanly/core/widgets/paper_sheet.dart';
import 'package:flutter/widget_previews.dart';
import 'package:material_ui/material_ui.dart';

Widget _row(List<Widget> children) =>
    Wrap(spacing: 16, runSpacing: 16, children: children);

/// A page with content.
@Preview(
  name: 'PaperSheet — default',
  group: 'Core / Paper',
  theme: appPreviewTheme,
  wrapper: previewSurface,
)
Widget paperSheetDefault() => const PaperSheet(
  width: 90,
  height: 120,
  child: Center(child: Icon(Icons.description_outlined)),
);

/// A page still rendering.
@Preview(
  name: 'PaperSheet — loading',
  group: 'Core / Paper',
  theme: appPreviewTheme,
  wrapper: previewSurface,
)
Widget paperSheetLoading() => const PaperSheet(
  width: 90,
  height: 120,
  child: Center(
    child: SizedBox.square(
      dimension: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    ),
  ),
);

/// A protected document: a blank sheet with a lock.
@Preview(
  name: 'PaperSheet — protected',
  group: 'Core / Paper',
  theme: appPreviewTheme,
  wrapper: previewSurface,
)
Widget paperSheetProtected() => const PaperSheet(
  width: 90,
  height: 120,
  blank: true,
  child: Center(child: Icon(Icons.lock_outline)),
);

/// A thumbnail that could not be rendered.
@Preview(
  name: 'PaperSheet — error',
  group: 'Core / Paper',
  theme: appPreviewTheme,
  wrapper: previewSurface,
  brightness: Brightness.dark,
)
Widget paperSheetError() => _row(const [
  PaperSheet(
    width: 90,
    height: 120,
    blank: true,
    child: Center(child: Icon(Icons.broken_image_outlined)),
  ),
  PaperSheet(width: 90, height: 120, selected: true),
]);

/// A section header with a long title and an action.
@Preview(
  name: 'AppSectionHeader — long title',
  group: 'Core / Paper',
  theme: appPreviewTheme,
  wrapper: previewSurface,
  textScaleFactor: 2,
)
Widget sectionHeaderLongTitle() => AppSectionHeader(
  title: 'Documents filed this quarter across every folder',
  action: TextButton(onPressed: () {}, child: const Text('See all')),
);

/// A section header, dark.
@Preview(
  name: 'AppSectionHeader — dark',
  group: 'Core / Paper',
  theme: appPreviewTheme,
  wrapper: previewSurface,
  brightness: Brightness.dark,
)
Widget sectionHeaderDark() => const AppSectionHeader(title: 'Recent');

/// A bare sheet with nothing on it yet.
@Preview(
  name: 'PaperSheet — empty',
  group: 'Core / Paper',
  theme: appPreviewTheme,
  wrapper: previewSurface,
)
Widget paperSheetEmpty() => const PaperSheet(width: 90, height: 120);
