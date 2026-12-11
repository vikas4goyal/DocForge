/// Widget tests for the tab bar.
library;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/features/app_shell/presentation/screens/app_tab_scaffold.dart';
import 'package:doc_scanly/features/app_shell/presentation/shell_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late List<AppTab> selected;
  late int creates;

  setUp(() {
    selected = [];
    creates = 0;
  });

  Future<void> pumpScaffold(
    WidgetTester tester, {
    AppTab tab = AppTab.dashboard,
    Brightness brightness = Brightness.light,
    double textScale = 1,
    double bottomViewPadding = 0,
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    final baseTheme = brightness == Brightness.dark
        ? AppTheme.dark
        : AppTheme.light;
    await tester.pumpWidget(
      MaterialApp(
        theme: baseTheme.copyWith(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            viewPadding: EdgeInsets.only(bottom: bottomViewPadding),
          ),
          child: child!,
        ),
        home: AppTabScaffold(
          tab: tab,
          onTabSelected: selected.add,
          onCreate: () => creates++,
          child: Text('${tab.name} content'),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('composition', () {
    testWidgets('shows both destinations and the create control', (
      tester,
    ) async {
      await pumpScaffold(tester);

      expect(find.byKey(ShellKeys.tabScaffold), findsOneWidget);
      expect(find.byKey(ShellKeys.dashboardTab), findsOneWidget);
      expect(find.byKey(ShellKeys.settingsTab), findsOneWidget);
      expect(find.byKey(ShellKeys.createTab), findsOneWidget);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('uses a native Cupertino tab bar on iOS', (tester) async {
      await pumpScaffold(tester, platform: TargetPlatform.iOS);

      expect(find.byType(CupertinoTabBar), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('centres each iOS icon-label group in the usable tab bar', (
      tester,
    ) async {
      await pumpScaffold(tester, platform: TargetPlatform.iOS);

      final bar = tester.getRect(find.byType(CupertinoTabBar));
      for (final key in [
        ShellKeys.dashboardTab,
        ShellKeys.createTab,
        ShellKeys.settingsTab,
      ]) {
        final item = tester.getRect(find.byKey(key));
        expect(
          (item.center.dy - bar.center.dy).abs(),
          lessThanOrEqualTo(2),
          reason: '$key should be optically centred in the iOS tab bar',
        );
      }
    });

    testWidgets('centres iOS items across the complete safe-area bar', (
      tester,
    ) async {
      await pumpScaffold(
        tester,
        platform: TargetPlatform.iOS,
        bottomViewPadding: 34,
      );

      final bar = tester.getRect(find.byType(CupertinoTabBar));
      final dashboard = tester.getRect(find.byKey(ShellKeys.dashboardTab));
      expect(bar.height, 84);
      expect((dashboard.center.dy - bar.center.dy).abs(), lessThanOrEqualTo(2));
    });

    testWidgets('renders the selected destination', (tester) async {
      await pumpScaffold(tester, tab: AppTab.settings);

      expect(find.text('settings content'), findsOneWidget);
    });
  });

  group('selecting', () {
    testWidgets('the dashboard destination', (tester) async {
      await pumpScaffold(tester, tab: AppTab.settings);

      await tester.tap(find.byKey(ShellKeys.dashboardTab));
      await tester.pumpAndSettle();

      expect(selected, [AppTab.dashboard]);
    });

    testWidgets('the settings destination', (tester) async {
      await pumpScaffold(tester);

      await tester.tap(find.byKey(ShellKeys.settingsTab));
      await tester.pumpAndSettle();

      // Settings is one tap from anywhere now, rather than reachable only by
      // tapping the storage card.
      expect(selected, [AppTab.settings]);
    });
  });

  group('create', () {
    testWidgets('starts a document rather than selecting a tab', (
      tester,
    ) async {
      await pumpScaffold(tester);

      await tester.tap(find.byKey(ShellKeys.createTab));
      await tester.pumpAndSettle();

      // A Create tab that stayed selected would leave the bar highlighting a
      // screen that is not there.
      expect(creates, 1);
      expect(selected, isEmpty);
    });
  });

  group('accessibility', () {
    testWidgets('each destination announces its selected state', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpScaffold(tester);

      expect(find.bySemanticsLabel(RegExp('Dashboard, tab')), findsOneWidget);
      final semantics = tester.getSemantics(find.byKey(ShellKeys.dashboardTab));
      expect(
        semantics.getSemanticsData().flagsCollection.isSelected.toBoolOrNull(),
        true,
      );

      handle.dispose();
    });

    testWidgets('the unselected destination says so', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScaffold(tester);

      expect(find.bySemanticsLabel(RegExp('Settings, tab')), findsOneWidget);
      final semantics = tester.getSemantics(find.byKey(ShellKeys.settingsTab));
      expect(
        semantics.getSemanticsData().flagsCollection.isSelected.toBoolOrNull(),
        isFalse,
      );

      handle.dispose();
    });

    testWidgets('the create control is labelled', (tester) async {
      await pumpScaffold(tester);

      // Not `find.byTooltip`: flutter_test only recognises the SDK's own
      // Tooltip, and a navigation destination's tooltip is excluded from
      // semantics, so the material_ui Tooltip has to be matched directly.
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Create PDF',
        ),
        findsOneWidget,
      );
    });

    testWidgets('every target meets the minimum touch size', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScaffold(tester);

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));

      handle.dispose();
    });

    testWidgets('scaled destination labels do not overflow the bar', (
      tester,
    ) async {
      await pumpScaffold(tester, textScale: 3);

      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(NavigationBar)).height,
        greaterThanOrEqualTo(80),
      );
    });

    testWidgets('iOS tab labels stop growing at 1.5x text scale', (
      tester,
    ) async {
      await pumpScaffold(
        tester,
        platform: TargetPlatform.iOS,
        textScale: 2,
        bottomViewPadding: 34,
      );

      final label = find.descendant(
        of: find.byType(CupertinoTabBar),
        matching: find.text('Dashboard'),
      );
      expect(MediaQuery.textScalerOf(tester.element(label)).scale(10), 15);
    });

    for (final scale in [1.3, 1.5, 3.0]) {
      testWidgets('iOS items fit with no bottom inset at ${scale}x text', (
        tester,
      ) async {
        await pumpScaffold(
          tester,
          platform: TargetPlatform.iOS,
          textScale: scale,
        );

        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the iOS bar grows with its label at zero inset', (
      tester,
    ) async {
      double barHeight() => tester.getSize(find.byType(CupertinoTabBar)).height;
      await pumpScaffold(tester, platform: TargetPlatform.iOS);
      final base = barHeight();
      await pumpScaffold(tester, platform: TargetPlatform.iOS, textScale: 1.5);

      // Room for a real (≈1.2× line height) label at the 1.5× clamp.
      expect(barHeight() - base, greaterThanOrEqualTo(10 * 0.5 * 1.2));
    });

    testWidgets('the Material bar grows only as far as its capped labels', (
      tester,
    ) async {
      await pumpScaffold(tester, textScale: 1.3);
      final atCap = tester.getSize(find.byType(NavigationBar)).height;
      await pumpScaffold(tester, textScale: 3);
      final beyondCap = tester.getSize(find.byType(NavigationBar)).height;

      expect(beyondCap, atCap);
    });

    testWidgets('passes the contrast guideline in light mode', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScaffold(tester);

      await expectLater(tester, meetsGuideline(textContrastGuideline));

      handle.dispose();
    });
  });

  group('dark mode', () {
    testWidgets('distinguishes the selection by more than colour', (
      tester,
    ) async {
      await pumpScaffold(tester, brightness: Brightness.dark);

      // The filled icon marks the selection, so it survives for anyone who
      // cannot see the colour difference.
      expect(find.byIcon(Icons.folder), findsOneWidget);
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    });
  });
}
