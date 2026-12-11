/// Golden tests for the design-token gallery, the reference for every screen.
@Tags(['golden'])
library;

import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/design_tokens_previews.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final (name, size, theme) in [
    ('phone_light', const Size(390, 844), AppTheme.light),
    ('phone_dark', const Size(390, 844), AppTheme.dark),
    (
      'phone_high_contrast_light',
      const Size(390, 844),
      AppTheme.highContrastLight,
    ),
    ('tablet_dark', const Size(1024, 768), AppTheme.dark),
  ]) {
    testWidgets('design tokens, $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: const DesignTokensGallery(),
        ),
      );
      await tester.pump();

      await expectLater(
        find.byType(DesignTokensGallery),
        matchesGoldenFile('goldens/design_tokens_$name.png'),
      );
    });
  }
}
