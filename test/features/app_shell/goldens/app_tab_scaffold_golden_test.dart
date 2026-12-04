/// Golden coverage for the platform-adaptive application tab bar.
@Tags(['golden'])
library;

import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/features/app_shell/presentation/screens/app_tab_scaffold.dart';
import 'package:doc_scanly/features/app_shell/presentation/shell_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pumpShell(
    WidgetTester tester, {
    required Size size,
    required TargetPlatform platform,
    required Brightness brightness,
    AppTab tab = AppTab.dashboard,
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final base = brightness == Brightness.dark ? AppTheme.dark : AppTheme.light;
    await tester.pumpWidget(
      MaterialApp(
        theme: base.copyWith(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            viewPadding: EdgeInsets.only(
              bottom: platform == TargetPlatform.iOS ? 34 : 0,
            ),
          ),
          child: child!,
        ),
        home: AppTabScaffold(
          tab: tab,
          onTabSelected: (_) {},
          onCreate: () {},
          child: const Center(child: Text('Dashboard')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    testWidgets('iOS phone ${brightness.name}', (tester) async {
      await pumpShell(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
        brightness: brightness,
      );

      await expectLater(
        find.byKey(ShellKeys.tabScaffold),
        matchesGoldenFile('app_tab_ios_phone_${brightness.name}.png'),
      );
    });

    testWidgets('Android tablet ${brightness.name}', (tester) async {
      await pumpShell(
        tester,
        size: const Size(1024, 768),
        platform: TargetPlatform.android,
        brightness: brightness,
      );

      await expectLater(
        find.byKey(ShellKeys.tabScaffold),
        matchesGoldenFile('app_tab_android_tablet_${brightness.name}.png'),
      );
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('Android phone settings ${brightness.name}', (tester) async {
      await pumpShell(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.android,
        brightness: brightness,
        tab: AppTab.settings,
      );

      await expectLater(
        find.byKey(ShellKeys.tabScaffold),
        matchesGoldenFile('app_tab_android_phone_${brightness.name}.png'),
      );
    });

    testWidgets('iOS tablet settings ${brightness.name}', (tester) async {
      await pumpShell(
        tester,
        size: const Size(1024, 768),
        platform: TargetPlatform.iOS,
        brightness: brightness,
        tab: AppTab.settings,
      );

      await expectLater(
        find.byKey(ShellKeys.tabScaffold),
        matchesGoldenFile('app_tab_ios_tablet_${brightness.name}.png'),
      );
    });
  }

  // The largest text scale the app supports: labels must grow without
  // clipping or overflow stripes on either bar.
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('${platform.name} phone max text scale', (tester) async {
      await pumpShell(
        tester,
        size: const Size(390, 844),
        platform: platform,
        brightness: Brightness.light,
        textScale: 2,
      );

      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(ShellKeys.tabScaffold),
        matchesGoldenFile(
          'app_tab_${platform.name.toLowerCase()}_phone_max_text.png',
        ),
      );
    });
  }
}
