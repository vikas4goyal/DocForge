import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('every text style carries an explicit size', () {
    // A style without a size handed to a component theme falls back to 14:
    // the app bar title once rendered smaller than the body text because of it.
    final theme = AppTheme.light.textTheme;
    for (final style in [
      theme.displayLarge,
      theme.headlineSmall,
      theme.titleLarge,
      theme.titleMedium,
      theme.titleSmall,
      theme.bodyLarge,
      theme.bodyMedium,
      theme.bodySmall,
      theme.labelLarge,
      theme.labelSmall,
    ]) {
      expect(style?.fontSize, isNotNull, reason: '$style');
    }
  });

  test('the product roles are one step above the Material defaults', () {
    final theme = AppTheme.light.textTheme;
    expect(theme.headlineSmall!.fontSize, 28);
    expect(theme.titleMedium!.fontSize, 18);
    expect(theme.titleSmall!.fontSize, 16);
    expect(theme.bodyMedium!.fontSize, 16);
    expect(theme.bodySmall!.fontSize, 14);
  });

  testWidgets('an app bar title renders at title size', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(appBar: AppBar(title: const Text('Settings'))),
      ),
    );

    final title = tester.widget<RichText>(
      find
          .descendant(of: find.byType(AppBar), matching: find.byType(RichText))
          .first,
    );
    expect(title.text.style!.fontSize, 22);
  });

  testWidgets('a list row title is 16 and its subtitle 14', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: ListTile(title: Text('Theme'), subtitle: Text('Dark')),
        ),
      ),
    );

    double sizeOf(String text) => tester
        .widget<RichText>(
          find.descendant(of: find.text(text), matching: find.byType(RichText)),
        )
        .text
        .style!
        .fontSize!;
    expect(sizeOf('Theme'), 16);
    expect(sizeOf('Dark'), 14);
  });
}
