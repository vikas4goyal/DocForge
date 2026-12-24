import 'package:doc_scanly/core/theme/app_palette.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('palette contrast', () {
    final palettes = {
      'light': (AppPalette.light, 4.5),
      'dark': (AppPalette.dark, 4.5),
      'high contrast light': (AppPalette.highContrastLight, 7.0),
      'high contrast dark': (AppPalette.highContrastDark, 7.0),
    };

    for (final MapEntry(key: name, value: (palette, body))
        in palettes.entries) {
      test('$name text pairs meet ${body.toStringAsFixed(1)}:1', () {
        final pairs = {
          'ink on paper': (palette.ink, palette.paper),
          'ink on mist': (palette.ink, palette.mist),
          'ink on mistHigh': (palette.ink, palette.mistHigh),
          'slate on paper': (palette.slate, palette.paper),
          'slate on mist': (palette.slate, palette.mist),
          'slate on mistHigh': (palette.slate, palette.mistHigh),
          'onAccent on accent': (palette.onAccent, palette.accent),
          'onAccentContainer on accentContainer': (
            palette.onAccentContainer,
            palette.accentContainer,
          ),
          'onDanger on danger': (palette.onDanger, palette.danger),
          'danger on paper': (palette.danger, palette.paper),
          'danger on mist': (palette.danger, palette.mist),
        };
        for (final MapEntry(key: label, value: (fg, bg)) in pairs.entries) {
          expect(
            _contrast(fg, bg),
            greaterThanOrEqualTo(body),
            reason: '$name: $label',
          );
        }
      });

      test('$name accent icons meet 3:1 on paper and mist', () {
        expect(
          _contrast(palette.accent, palette.paper),
          greaterThanOrEqualTo(3),
        );
        expect(
          _contrast(palette.accent, palette.mist),
          greaterThanOrEqualTo(3),
        );
      });
    }

    test('camera controls are legible on their scrim over a white page', () {
      final scrimOverWhite = Color.alphaBlend(
        AppPalette.cameraScrim,
        AppPalette.pageWhite,
      );
      expect(
        _contrast(AppPalette.cameraOnScrim, scrimOverWhite),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('AppTokens', () {
    final light = AppTokens.fromPalette(AppPalette.light);
    final dark = AppTokens.fromPalette(AppPalette.dark);

    test('lerp interpolates colours and keeps the end points', () {
      expect(light.lerp(dark, 0), light);
      expect(light.lerp(dark, 1), dark);
      expect(
        light.lerp(dark, 0.5).paper,
        Color.lerp(light.paper, dark.paper, 0.5),
      );
      expect(light.lerp(null, 0.5), light);
    });

    test('copyWith replaces only what it is given', () {
      final changed = light.copyWith(accent: dark.accent);
      expect(changed.accent, dark.accent);
      expect(changed.paper, light.paper);
    });

    test('the radius hierarchy is page < container < sheet', () {
      const radii = AppRadii();
      expect(radii.page, 4);
      expect(radii.container, 16);
      expect(radii.sheet, 28);
    });

    test('the gutter widens at the compact breakpoint', () {
      const spacing = AppSpacing();
      expect(spacing.gutterFor(390), 16);
      expect(spacing.gutterFor(600), 24);
    });

    test('a single column stops growing at the readable width', () {
      const spacing = AppSpacing();
      expect(spacing.readableGutterFor(390), spacing.gutterFor(390));
      expect(spacing.readableGutterFor(720), spacing.gutterFor(720));
      for (final width in [744.0, 1032.0, 1376.0]) {
        expect(
          width - spacing.readableInsetFor(width) * 2,
          spacing.readableWidth,
        );
      }
    });

    testWidgets('resolve from the theme, and fall back without one', (
      tester,
    ) async {
      late AppTokens themed;
      late AppTokens bare;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Builder(
            builder: (context) {
              themed = context.tokens;
              return Theme(
                data: ThemeData(),
                child: Builder(
                  builder: (context) {
                    bare = context.tokens;
                    return const SizedBox();
                  },
                ),
              );
            },
          ),
        ),
      );

      expect(themed, dark);
      expect(bare, light);
    });

    testWidgets('motion is zero when animations are disabled', (tester) async {
      late AppMotion motion;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(
            builder: (context) {
              motion = const AppMotion().resolve(context);
              return const SizedBox();
            },
          ),
        ),
      );

      expect(motion.quick, Duration.zero);
      expect(motion.standard, Duration.zero);
      expect(motion.emphasised, Duration.zero);
      expect(const AppMotion().standard, greaterThan(Duration.zero));
    });
  });

  group('AppTheme', () {
    test('is deterministic', () {
      // ThemeData equality also compares the state-resolver closures, which
      // are new instances on every build, so compare what they resolve to.
      for (final build in [
        () => AppTheme.light,
        () => AppTheme.dark,
        () => AppTheme.highContrastDark,
      ]) {
        final a = build();
        final b = build();
        expect(a.colorScheme, b.colorScheme);
        expect(a.textTheme, b.textTheme);
        expect(a.extension<AppTokens>(), b.extension<AppTokens>());
        const selected = {WidgetState.selected};
        expect(
          a.navigationBarTheme.iconTheme!.resolve(selected),
          b.navigationBarTheme.iconTheme!.resolve(selected),
        );
        expect(
          a.checkboxTheme.fillColor!.resolve(selected),
          b.checkboxTheme.fillColor!.resolve(selected),
        );
      }
    });

    for (final (name, theme, palette) in [
      ('light', AppTheme.light, AppPalette.light),
      ('dark', AppTheme.dark, AppPalette.dark),
      (
        'high contrast light',
        AppTheme.highContrastLight,
        AppPalette.highContrastLight,
      ),
      (
        'high contrast dark',
        AppTheme.highContrastDark,
        AppPalette.highContrastDark,
      ),
    ]) {
      test('$name pins the 60-30-10 roles to the palette', () {
        final scheme = theme.colorScheme;
        expect(scheme.surface, palette.paper);
        expect(scheme.surfaceContainer, palette.mist);
        expect(scheme.primary, palette.accent);
        expect(scheme.onSurface, palette.ink);
        expect(scheme.onSurfaceVariant, palette.slate);
        expect(scheme.error, palette.danger);
        expect(theme.scaffoldBackgroundColor, palette.paper);
        expect(theme.extension<AppTokens>()?.accent, palette.accent);
      });
    }

    test('sheets and dialogs use the sheet radius', () {
      final dialog =
          AppTheme.light.dialogTheme.shape! as RoundedRectangleBorder;
      expect(dialog.borderRadius, BorderRadius.circular(28));
    });
  });
}
