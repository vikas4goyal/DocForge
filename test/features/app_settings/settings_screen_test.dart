/// Widget tests for the settings screens.
library;

import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/theme_mode_controller.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/app_settings/application/usecases/settings_usecases.dart';
import 'package:doc_scanly/features/app_settings/domain/app_settings.dart';
import 'package:doc_scanly/features/app_settings/infrastructure/repositories/preference_settings_repository.dart';
import 'package:doc_scanly/features/app_settings/presentation/cubit/settings_cubit.dart';
import 'package:doc_scanly/features/app_settings/presentation/screens/settings_screen.dart';
import 'package:doc_scanly/features/app_settings/presentation/settings_keys.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A storage reader answering with a fixed summary.
class _Storage implements StorageSummaryReader {
  const _Storage();

  @override
  Future<Result<StorageSummary>> summary() async =>
      const Result<StorageSummary>.success(
        StorageSummary(totalBytes: 2_097_152, documentCount: 8),
      );
}

void main() {
  Future<SettingsCubit> pump(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    Size viewport = const Size(600, 1600),
    PreferenceStore? store,
    ThemeModeController? themeController,
    ValueChanged<bool>? onToggleAppLock,
    VoidCallback? onAbout,
    VoidCallback? onPrivacy,
    VoidCallback? onStorageLocation,
    String? storageLocationSummary,
    Future<String?> Function()? pickSaveLocation,
    bool isTab = false,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final repository = PreferenceSettingsRepository(
      store ?? InMemoryPreferenceStore(),
    );

    final cubit = SettingsCubit(
      LoadSettings(repository),
      UpdateSetting(repository),
      PreviewDocumentName(FixedClock(DateTime.utc(2026, 3, 14, 9, 5))),
      const LoadStorageSummary(_Storage()),
      onThemeChanged: (choice) => themeController?.select(switch (choice) {
        AppThemeChoice.system => ThemeMode.system,
        AppThemeChoice.light => ThemeMode.light,
        AppThemeChoice.dark => ThemeMode.dark,
      }),
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(
      ValueListenableBuilder<ThemeMode>(
        valueListenable: themeController ?? ThemeModeController(),
        builder: (context, mode, _) => MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              platformBrightness: brightness,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          home: BlocProvider<SettingsCubit>.value(
            value: cubit,
            child: SettingsScreen(
              onBack: isTab ? null : () {},
              pickSaveLocation: pickSaveLocation ?? () async => null,
              onAbout: onAbout ?? () {},
              onPrivacyPolicy: onPrivacy ?? () {},
              onToggleAppLock: onToggleAppLock,
              onStorageLocation: onStorageLocation,
              storageLocationSummary: storageLocationSummary,
            ),
          ),
        ),
      ),
    );

    await cubit.load();
    await tester.pump();
    await tester.pump();

    return cubit;
  }

  group('composition', () {
    testWidgets('the settings tab has no meaningless back control', (
      tester,
    ) async {
      await pump(tester, isTab: true);

      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('a pushed settings screen retains its back control', (
      tester,
    ) async {
      await pump(tester);

      expect(find.byType(BackButton), findsOneWidget);
    });

    testWidgets('shows every entry the spec names', (tester) async {
      await pump(tester);

      for (final key in [
        SettingsKeys.screen,
        SettingsKeys.theme,
        SettingsKeys.pdfQuality,
        SettingsKeys.cameraResolution,
        SettingsKeys.fileNaming,
        SettingsKeys.saveLocation,
        SettingsKeys.biometricLock,
        SettingsKeys.storageInfo,
        SettingsKeys.about,
        SettingsKeys.privacyPolicy,
      ]) {
        expect(find.byKey(key), findsOneWidget, reason: '$key is missing');
      }
    });

    testWidgets('each setting shows its current value', (tester) async {
      await pump(tester);

      expect(find.text(AppThemeChoice.system.label), findsOneWidget);
      expect(find.text(SettingsCopy.systemSaveLocation), findsOneWidget);
    });

    testWidgets('Android composition has no iCloud storage entry', (
      tester,
    ) async {
      await pump(tester);

      expect(find.byKey(SettingsKeys.storageLocation), findsNothing);
      expect(find.text('iCloud Drive'), findsNothing);
    });

    testWidgets('iOS composition exposes the storage entry', (tester) async {
      var opened = false;
      await pump(tester, onStorageLocation: () => opened = true);

      await tester.ensureVisible(find.byKey(SettingsKeys.storageLocation));
      await tester.tap(find.byKey(SettingsKeys.storageLocation));

      expect(opened, isTrue);
    });

    testWidgets('the storage entry names where PDFs are stored', (
      tester,
    ) async {
      await pump(
        tester,
        onStorageLocation: () {},
        storageLocationSummary: 'On this device',
      );

      await tester.ensureVisible(find.byKey(SettingsKeys.storageLocation));
      expect(
        find.descendant(
          of: find.byKey(SettingsKeys.storageLocation),
          matching: find.text('On this device'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows the naming preview', (tester) async {
      await pump(tester);

      expect(find.byKey(SettingsKeys.namingPreview), findsOneWidget);
      expect(find.textContaining('Example:'), findsOneWidget);
    });

    testWidgets('shows the storage figure and document count', (tester) async {
      await pump(tester);

      expect(find.textContaining('2.0 MB'), findsOneWidget);
      expect(find.textContaining('8 documents'), findsOneWidget);
    });

    testWidgets('keeps bottom space below Privacy Policy', (tester) async {
      await pump(tester);

      final list = tester.widget<ListView>(find.byType(ListView).first);
      final padding = list.padding! as EdgeInsets;
      expect(padding.bottom, greaterThanOrEqualTo(24));
    });
  });

  group('changing a setting', () {
    testWidgets('Ask each time can be opened and changed to a folder', (
      tester,
    ) async {
      final cubit = await pump(
        tester,
        pickSaveLocation: () async => '/Exports',
      );

      await tester.ensureVisible(find.byKey(SettingsKeys.saveLocation));
      await tester.tap(find.byKey(SettingsKeys.saveLocation));
      await tester.pumpAndSettle();

      expect(find.byKey(SettingsKeys.saveLocationScreen), findsOneWidget);
      expect(find.byKey(SettingsKeys.saveLocationAskEachTime), findsOneWidget);
      await tester.tap(find.byKey(SettingsKeys.saveLocationChooseFolder));
      await tester.pumpAndSettle();

      expect(cubit.state.settings.saveLocation, '/Exports');
    });

    testWidgets('a chosen folder is named, and says what it does', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(
        tester,
        pickSaveLocation: () async => '/storage/emulated/0/Documents/Scans',
      );

      await tester.ensureVisible(find.byKey(SettingsKeys.saveLocation));
      await tester.tap(find.byKey(SettingsKeys.saveLocation));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettingsKeys.saveLocationChooseFolder));
      await tester.pumpAndSettle();

      expect(
        find.bySemanticsLabel(
          'Default save location, Scans, ${SettingsCopy.exportsStartHere}',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('/storage/emulated'), findsNothing);

      // The detail screen keeps the full path, where folders are compared.
      await tester.ensureVisible(find.byKey(SettingsKeys.saveLocation));
      await tester.tap(find.byKey(SettingsKeys.saveLocation));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('/storage/emulated/0/Documents/Scans'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('cancelling the folder picker changes nothing', (tester) async {
      final cubit = await pump(tester, pickSaveLocation: () async => null);

      await tester.ensureVisible(find.byKey(SettingsKeys.saveLocation));
      await tester.tap(find.byKey(SettingsKeys.saveLocation));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(SettingsKeys.saveLocationChooseFolder));
      await tester.pumpAndSettle();

      expect(cubit.state.settings.saveLocation, isNull);
      expect(find.byKey(SettingsKeys.saveLocationScreen), findsOneWidget);
    });

    testWidgets('storage opens visible details and iOS management', (
      tester,
    ) async {
      var managed = false;
      await pump(tester, onStorageLocation: () => managed = true);

      await tester.ensureVisible(find.byKey(SettingsKeys.storageInfo));
      await tester.tap(find.byKey(SettingsKeys.storageInfo));
      await tester.pumpAndSettle();

      expect(find.byKey(SettingsKeys.storageScreen), findsOneWidget);
      expect(find.textContaining('2.0 MB'), findsOneWidget);
      await tester.tap(find.byKey(SettingsKeys.storageManageLocation));
      expect(managed, isTrue);
    });

    testWidgets('Android storage details omit iCloud management', (
      tester,
    ) async {
      await pump(tester);

      await tester.ensureVisible(find.byKey(SettingsKeys.storageInfo));
      await tester.tap(find.byKey(SettingsKeys.storageInfo));
      await tester.pumpAndSettle();

      expect(find.byKey(SettingsKeys.storageScreen), findsOneWidget);
      expect(find.byKey(SettingsKeys.storageRefresh), findsOneWidget);
      expect(find.byKey(SettingsKeys.storageManageLocation), findsNothing);
    });

    testWidgets('PDF quality is an inline slider, not a choice sheet', (
      tester,
    ) async {
      await pump(tester);

      final slider = tester.widget<Slider>(
        find.byKey(SettingsKeys.pdfQualitySlider),
      );
      expect(slider.min, PdfQualityPercent.minimum);
      expect(slider.max, PdfQualityPercent.maximum);
      expect(slider.divisions, 70);
      expect(slider.value, 70);
      expect(
        find.text(
          SettingsCopy.pdfQualityDescription(PdfQualityPercent(value: 70)),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('PDF quality'));
      await tester.pumpAndSettle();
      expect(find.byKey(SettingsKeys.choiceSheet), findsNothing);
    });

    testWidgets('dragging previews live and persists exactly once', (
      tester,
    ) async {
      final cubit = await pump(tester);
      final slider = find.byKey(SettingsKeys.pdfQualitySlider);
      await tester.ensureVisible(slider);

      // Drag from the thumb all the way left: the value clamps at 30%.
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(-120, 0));
      await tester.pump();
      expect(cubit.state.pdfQualityDraft, isNotNull);
      expect(cubit.state.settings.pdfQuality, PdfQualityPercent(value: 70));
      await gesture.moveBy(const Offset(-2000, 0));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(cubit.state.pdfQualityDraft, isNull);
      expect(cubit.state.settings.pdfQuality, PdfQualityPercent(value: 30));
      expect(find.text('30%'), findsOneWidget);
    });

    testWidgets('the slider stays usable at large text without overflow', (
      tester,
    ) async {
      await pump(tester, viewport: const Size(390, 600), textScale: 3);

      await tester.scrollUntilVisible(
        find.byKey(SettingsKeys.pdfQualitySlider),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byKey(SettingsKeys.pdfQualitySlider)).height,
        greaterThanOrEqualTo(48),
      );
    });

    testWidgets('changing the theme re-renders immediately', (tester) async {
      // The requirement is "without a restart", so the assertion is that the
      // rendered theme changed within the same pumped tree.
      final controller = ThemeModeController();
      addTearDown(controller.dispose);

      await pump(tester, themeController: controller);

      final before = Theme.of(
        tester.element(find.byKey(SettingsKeys.screen)),
      ).brightness;

      await tester.tap(find.byKey(SettingsKeys.theme));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AppThemeChoice.dark.label));
      await tester.pumpAndSettle();

      final after = Theme.of(
        tester.element(find.byKey(SettingsKeys.screen)),
      ).brightness;

      expect(before, Brightness.light);
      expect(after, Brightness.dark);
      expect(controller.value, ThemeMode.dark);
    });
  });

  group('app lock', () {
    testWidgets('toggling reports the requested state to the caller', (
      tester,
    ) async {
      // Handled outside settings: enabling the lock requires authentication
      // first, and the flag lives in secure storage.
      final requested = <bool>[];
      await pump(tester, onToggleAppLock: requested.add);

      await tester.ensureVisible(find.byKey(SettingsKeys.biometricLock));
      await tester.tap(find.byKey(SettingsKeys.biometricLock));
      await tester.pumpAndSettle();

      expect(requested, [true]);
    });

    testWidgets('is disabled when no handler is supplied', (tester) async {
      await pump(tester);

      final tile = tester.widget<SwitchListTile>(
        find.descendant(
          of: find.byKey(SettingsKeys.biometricLock),
          matching: find.byType(SwitchListTile),
        ),
      );

      expect(tile.onChanged, isNull);
    });
  });

  group('About and Privacy Policy', () {
    testWidgets('the entries open their screens', (tester) async {
      var about = 0;
      var privacy = 0;
      await pump(tester, onAbout: () => about++, onPrivacy: () => privacy++);

      await tester.ensureVisible(find.byKey(SettingsKeys.about));
      await tester.tap(find.byKey(SettingsKeys.about));
      await tester.pump();
      await tester.ensureVisible(find.byKey(SettingsKeys.privacyPolicy));
      await tester.tap(find.byKey(SettingsKeys.privacyPolicy));
      await tester.pump();

      expect(about, 1);
      expect(privacy, 1);
    });

    testWidgets('About shows the application name and version', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: AboutScreen(version: '1.0.0', onBack: () {}),
        ),
      );

      expect(find.byKey(SettingsKeys.aboutScreen), findsOneWidget);
      expect(find.text('DocScanly'), findsOneWidget);
      expect(find.textContaining('1.0.0'), findsOneWidget);
    });

    testWidgets(
      'the Privacy Policy distinguishes Android and optional iCloud',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: PrivacyPolicyScreen(onBack: () {}),
          ),
        );

        expect(find.byKey(SettingsKeys.privacyScreen), findsOneWidget);
        expect(find.textContaining('On Android'), findsOneWidget);
        expect(find.textContaining('app-owned iCloud Drive'), findsOneWidget);
        expect(find.textContaining('metadata remain local'), findsOneWidget);
      },
    );
  });

  group('accessibility', () {
    testWidgets('each entry announces its name and current value', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester);

      expect(
        find.bySemanticsLabel('Theme, ${AppThemeChoice.system.label}'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('PDF quality, 70%'), findsOneWidget);
      expect(
        find.bySemanticsLabel(SettingsSemantics.pdfQualitySlider(70)),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('App lock, off'), findsOneWidget);

      handle.dispose();
    });

    testWidgets('every control meets the minimum touch target', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester);

      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));

      handle.dispose();
    });

    testWidgets('passes the contrast guideline in dark mode', (tester) async {
      final handle = tester.ensureSemantics();
      final controller = ThemeModeController(ThemeMode.dark);
      addTearDown(controller.dispose);

      await pump(tester, themeController: controller);

      await expectLater(tester, meetsGuideline(textContrastGuideline));

      handle.dispose();
    });

    testWidgets('survives a tablet viewport at double text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repository = PreferenceSettingsRepository(
        InMemoryPreferenceStore(),
      );
      final cubit = SettingsCubit(
        LoadSettings(repository),
        UpdateSetting(repository),
        PreviewDocumentName(FixedClock(DateTime.utc(2026, 3, 14))),
        const LoadStorageSummary(_Storage()),
        onThemeChanged: (_) {},
      );
      addTearDown(cubit.close);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 2,
            maxScaleFactor: 2,
            child: child!,
          ),
          home: BlocProvider<SettingsCubit>.value(
            value: cubit,
            child: SettingsScreen(
              onBack: () {},
              pickSaveLocation: () async => null,
              onAbout: () {},
              onPrivacyPolicy: () {},
            ),
          ),
        ),
      );
      await cubit.load();
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });
}
