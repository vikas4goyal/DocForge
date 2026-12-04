import 'package:doc_scanly/core/theme/app_palette.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/widgets/app_section_header.dart';
import 'package:doc_scanly/core/widgets/paper_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget child, {ThemeData? theme}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: theme ?? AppTheme.light,
          home: Scaffold(body: Center(child: child)),
        ),
      );

  Container frameOf(WidgetTester tester) => tester.widget<Container>(
    find.descendant(
      of: find.byType(PaperSheet),
      matching: find.byType(Container),
    ),
  );

  BoxDecoration decorationOf(WidgetTester tester) =>
      frameOf(tester).decoration! as BoxDecoration;

  Border edgeOf(WidgetTester tester) =>
      (frameOf(tester).foregroundDecoration! as BoxDecoration).border!
          as Border;

  group('PaperSheet', () {
    testWidgets('is a white page with r4 corners and a hairline', (
      tester,
    ) async {
      await pump(tester, const PaperSheet(width: 60, height: 80));

      final decoration = decorationOf(tester);
      expect(decoration.color, AppPalette.pageWhite);
      expect(decoration.borderRadius, BorderRadius.circular(4));
      expect(edgeOf(tester).top.color, AppPalette.light.hairline);
      expect(tester.getSize(find.byType(PaperSheet)), const Size(60, 80));
    });

    testWidgets('stays white in dark mode, because pages print white', (
      tester,
    ) async {
      await pump(
        tester,
        const PaperSheet(width: 60, height: 80),
        theme: AppTheme.dark,
      );

      expect(decorationOf(tester).color, AppPalette.pageWhite);
    });

    testWidgets('a blank sheet sits on mist, and selection is accent', (
      tester,
    ) async {
      await pump(
        tester,
        const PaperSheet(width: 60, height: 80, blank: true, selected: true),
      );

      final decoration = decorationOf(tester);
      expect(decoration.color, AppPalette.light.mist);
      expect(edgeOf(tester).top.color, AppPalette.light.accent);
    });

    testWidgets('keeps the caller key and honours an aspect ratio', (
      tester,
    ) async {
      await pump(
        tester,
        const SizedBox(
          width: 100,
          child: PaperSheet(key: Key('page_1'), aspectRatio: 0.5),
        ),
      );

      expect(
        tester.getSize(find.byKey(const Key('page_1'))),
        const Size(100, 200),
      );
    });
  });

  group('AppSectionHeader', () {
    testWidgets('is announced as a header and keeps its action', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pump(
        tester,
        AppSectionHeader(
          title: 'Recent',
          action: TextButton(
            key: const Key('see_all'),
            onPressed: () {},
            child: const Text('See all'),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.text('Recent')),
        matchesSemantics(label: 'Recent', isHeader: true),
      );
      expect(
        tester.getSize(find.byKey(const Key('see_all'))).height,
        greaterThanOrEqualTo(48),
      );
      semantics.dispose();
    });

    testWidgets('a long title wraps without overflow at large text', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(
        tester,
        const AppSectionHeader(
          title: 'Documents filed this quarter across every folder you made',
        ),
        theme: AppTheme.dark,
      );

      expect(tester.takeException(), isNull);
    });
  });
}
