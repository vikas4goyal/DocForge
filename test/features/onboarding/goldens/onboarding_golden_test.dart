/// Golden coverage for both onboarding steps.
///
/// Rendered from the feature's own previews, so the goldens and the previews
/// cannot drift apart: phone and tablet, light and dark, and the largest
/// supported text scale.
@Tags(['golden'])
library;

import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/features/onboarding/presentation/screens/onboarding_previews.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _phone = Size(390, 844);
const _tablet = Size(1024, 1366);

void main() {
  Future<void> pumpAt(
    WidgetTester tester,
    Widget preview, {
    Size size = _phone,
    Brightness brightness = Brightness.light,
    double textScale = 1,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: preview,
      ),
    );
    await tester.pumpAndSettle();
  }

  final cases = <String, ({Widget Function() build, Size size})>{
    'welcome_phone': (build: onboardingWelcome, size: _phone),
    'welcome_tablet': (build: onboardingWelcomeTablet, size: _tablet),
    'privacy_phone': (build: onboardingPrivacy, size: _phone),
    'privacy_tablet': (build: onboardingPrivacyTablet, size: _tablet),
  };

  for (final MapEntry(key: name, value: entry) in cases.entries) {
    for (final brightness in Brightness.values) {
      testWidgets('$name ${brightness.name}', (tester) async {
        await pumpAt(
          tester,
          entry.build(),
          size: entry.size,
          brightness: brightness,
        );

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('onboarding_${name}_${brightness.name}.png'),
        );
      });
    }
  }

  testWidgets('privacy at max text scale', (tester) async {
    await pumpAt(tester, onboardingPrivacy(), textScale: 2);

    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('onboarding_privacy_phone_max_text.png'),
    );
  });

  testWidgets('privacy on iCloud, tablet dark at max text scale', (
    tester,
  ) async {
    await pumpAt(
      tester,
      onboardingPrivacyICloudTabletDark(),
      size: _tablet,
      brightness: Brightness.dark,
      textScale: 2,
    );

    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('onboarding_privacy_icloud_tablet_dark_max_text.png'),
    );
  });
}
