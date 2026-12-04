/// Tier 2 coverage for the adaptive top-level tab shell.
library;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/features/app_shell/presentation/screens/app_tab_scaffold.dart';
import 'package:doc_scanly/features/app_shell/presentation/shell_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/component_harness.dart';

class _StatefulShell extends StatefulWidget {
  const _StatefulShell({required this.onCreate});

  final VoidCallback onCreate;

  @override
  State<_StatefulShell> createState() => _StatefulShellState();
}

class _StatefulShellState extends State<_StatefulShell> {
  AppTab tab = AppTab.dashboard;

  @override
  Widget build(BuildContext context) => AppTabScaffold(
    tab: tab,
    onTabSelected: (value) => setState(() => tab = value),
    onCreate: widget.onCreate,
    child: IndexedStack(
      index: tab.index,
      children: const [
        Text('Dashboard state', key: Key('dashboard_state')),
        Text('Settings state', key: Key('settings_state')),
      ],
    ),
  );
}

/// Every control painted with the solid accent fill.
///
/// Counts filled buttons plus any box whose fill is exactly the accent, which
/// is how the Create pill (and any ad-hoc accent control) is drawn.
Finder _filledAccentControls(Color accent) => find.byWidgetPredicate(
  (widget) =>
      widget is FilledButton ||
      (widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).color == accent) ||
      (widget is ColoredBox && widget.color == accent),
);

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      '$platform preserves destination state and Create is an action',
      (tester) async {
        var creates = 0;
        final baseTheme = AppTheme.light.copyWith(platform: platform);
        await pumpComponent(
          tester,
          _StatefulShell(onCreate: () => creates++),
          theme: baseTheme,
        );

        expect(find.byKey(const Key('dashboard_state')), findsOneWidget);
        await tester.tap(find.byKey(ShellKeys.settingsTab));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings_state')), findsOneWidget);

        await tester.tap(find.byKey(ShellKeys.createTab));
        await tester.pumpAndSettle();
        expect(creates, 1);
        expect(find.byKey(const Key('settings_state')), findsOneWidget);

        await tester.tap(find.byKey(ShellKeys.dashboardTab));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('dashboard_state')), findsOneWidget);
        expect(
          platform == TargetPlatform.iOS
              ? find.byType(CupertinoTabBar)
              : find.byType(NavigationBar),
          findsOneWidget,
        );
      },
    );

    for (final brightness in Brightness.values) {
      testWidgets(
        '$platform ${brightness.name} has exactly one filled accent control: '
        'Create',
        (tester) async {
          final base = brightness == Brightness.dark
              ? AppTheme.dark
              : AppTheme.light;
          await pumpComponent(
            tester,
            _StatefulShell(onCreate: () {}),
            theme: base.copyWith(platform: platform),
          );
          final accent = tester
              .element(find.byKey(ShellKeys.tabScaffold))
              .tokens
              .accent;

          for (final key in [ShellKeys.dashboardTab, ShellKeys.settingsTab]) {
            await tester.tap(find.byKey(key));
            await tester.pumpAndSettle();

            final filled = _filledAccentControls(accent);
            expect(filled, findsOneWidget);
            expect(
              find.descendant(
                of: find.byKey(ShellKeys.createTab),
                matching: filled,
              ),
              findsOneWidget,
              reason: 'the one accent control is Create',
            );
          }
        },
      );
    }
  }
}
