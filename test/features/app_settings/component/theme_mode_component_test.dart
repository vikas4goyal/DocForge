/// Tier 2 — choosing a theme recolours the shell through the real Cubit.
///
/// The theme choice travels screen → Cubit → use case → repository → store,
/// and only once the write succeeds is it published to the
/// [ThemeModeController] the app root listens to. These tests mount that whole
/// chain under the real shell and assert on the token colours the shell
/// actually paints, so a choice that persisted but never reached the theme (or
/// a theme whose tokens were not wired) fails here rather than on a device.
library;

import 'dart:async';

import 'package:doc_scanly/app/settings_module.dart';
import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/theme_mode_controller.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/app_settings/domain/app_settings.dart';
import 'package:doc_scanly/features/app_settings/presentation/cubit/settings_cubit.dart';
import 'package:doc_scanly/features/app_settings/presentation/screens/settings_screen.dart';
import 'package:doc_scanly/features/app_settings/presentation/settings_keys.dart';
import 'package:doc_scanly/features/app_shell/presentation/screens/app_tab_scaffold.dart';
import 'package:doc_scanly/features/app_shell/presentation/shell_keys.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/component_harness.dart';

class _FixedStorageReader implements StorageSummaryReader {
  const _FixedStorageReader();

  @override
  Future<Result<StorageSummary>> summary() async =>
      const Result<StorageSummary>.success(
        StorageSummary(documentCount: 3, totalBytes: 2048),
      );
}

final _lightTokens = AppTheme.light.extension<AppTokens>()!;
final _darkTokens = AppTheme.dark.extension<AppTokens>()!;

void main() {
  late InMemoryPreferenceStore preferences;
  late ThemeModeController themeMode;

  setUp(() {
    preferences = InMemoryPreferenceStore();
    themeMode = ThemeModeController();
  });

  tearDown(() => themeMode.dispose());

  Future<void> pumpShell(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final module = buildSettingsModule(
      preferences: preferences,
      storageReader: const _FixedStorageReader(),
      clock: FixedClock(DateTime.utc(2026, 7, 26)),
    );
    final cubit = SettingsCubit(
      module.load,
      module.update,
      module.previewName,
      module.storage,
      // Exactly what the composition root wires in `settings_screens.dart`.
      onThemeChanged: (choice) => themeMode.select(themeModeFor(choice)),
    );
    addTearDown(cubit.close);
    unawaited(cubit.load());

    await tester.pumpWidget(
      ValueListenableBuilder<ThemeMode>(
        valueListenable: themeMode,
        builder: (context, mode, _) => MaterialApp(
          theme: AppTheme.light.copyWith(platform: TargetPlatform.android),
          darkTheme: AppTheme.dark.copyWith(platform: TargetPlatform.android),
          themeMode: mode,
          home: BlocProvider.value(
            value: cubit,
            child: AppTabScaffold(
              tab: AppTab.settings,
              onTabSelected: (_) {},
              onCreate: () {},
              child: SettingsScreen(
                onBack: () {},
                pickSaveLocation: () async => null,
                onAbout: () {},
                onPrivacyPolicy: () {},
                onToggleAppLock: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await settleComponent(tester);
  }

  Future<void> choose(WidgetTester tester, AppThemeChoice choice) async {
    await tester.tap(find.byKey(SettingsKeys.theme));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(SettingsKeys.choiceOption(SettingsKeys.optionNameOf(choice))),
    );
    await tester.pumpAndSettle();
    await settleComponent(tester);
  }

  /// Asserts the shell is painted from [expected]'s tokens.
  void expectShellPaintedWith(WidgetTester tester, AppTokens expected) {
    final context = tester.element(find.byKey(ShellKeys.tabScaffold));
    expect(context.tokens.paper, expected.paper);
    expect(context.tokens.accent, expected.accent);

    // What is actually painted, not just what the theme says: the shell's
    // scaffold surface and the navigation bar's surface are both paper.
    final scaffoldSurface = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(ShellKeys.tabScaffold),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(scaffoldSurface.color, expected.paper);

    final barSurface = tester.widget<Material>(
      find
          .descendant(
            of: find.byType(NavigationBar),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(barSurface.color, expected.paper);

    // The Create pill carries this theme's accent.
    expect(
      find.descendant(
        of: find.byKey(ShellKeys.createTab),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              (widget.decoration as BoxDecoration?)?.color == expected.accent,
        ),
      ),
      findsOneWidget,
    );
  }

  test('the light and dark tokens are actually different', () {
    expect(_lightTokens.paper, isNot(_darkTokens.paper));
    expect(_lightTokens.accent, isNot(_darkTokens.accent));
  });

  testWidgets('dark then light recolours the shell and persists', (
    tester,
  ) async {
    await pumpShell(tester);
    expectShellPaintedWith(tester, _lightTokens);

    await choose(tester, AppThemeChoice.dark);
    expect(themeMode.value, ThemeMode.dark);
    expectShellPaintedWith(tester, _darkTokens);
    expect(
      (await preferences.readString(PreferenceKeys.themeMode)).valueOrNull,
      AppThemeChoice.dark.name,
    );

    await choose(tester, AppThemeChoice.light);
    expect(themeMode.value, ThemeMode.light);
    expectShellPaintedWith(tester, _lightTokens);
  });

  testWidgets('system follows the platform brightness', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await pumpShell(tester);
    await choose(tester, AppThemeChoice.light);
    expectShellPaintedWith(tester, _lightTokens);

    await choose(tester, AppThemeChoice.system);
    expect(themeMode.value, ThemeMode.system);
    expectShellPaintedWith(tester, _darkTokens);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expectShellPaintedWith(tester, _lightTokens);
  });
}
