/// Golden coverage for the import options sheet.
///
/// Rendered from the feature's previews, so the goldens and the previews show
/// the same fixtures and neither opens a picker or a file browser.
@Tags(['golden'])
library;

import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/features/document_import/presentation/import_keys.dart';
import 'package:doc_scanly/features/document_import/presentation/import_previews.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _phone = Size(390, 844);
const _tablet = Size(1024, 768);

void main() {
  Future<void> match(
    WidgetTester tester,
    Widget child,
    String fileName, {
    Size size = _phone,
    Brightness brightness = Brightness.light,
    double textScale = 1,
    Key? shows,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: MaterialApp(
          theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
          home: Scaffold(
            body: Align(alignment: Alignment.bottomCenter, child: child),
          ),
        ),
      ),
    );
    await tester.pump();

    // Proves the image is of the intended state, not a leftover one.
    if (shows != null) expect(find.byKey(shows), findsOneWidget);
    await expectLater(
      find.byKey(ImportKeys.sheet),
      matchesGoldenFile('goldens/$fileName'),
    );
  }

  testWidgets('phone sources, light', (tester) async {
    await match(tester, importPhoneLight(), 'import_phone_light.png');
  });

  testWidgets('phone sources, dark', (tester) async {
    await match(
      tester,
      importPhoneDark(),
      'import_phone_dark.png',
      brightness: Brightness.dark,
    );
  });

  testWidgets('tablet sources, dark', (tester) async {
    await match(
      tester,
      importTabletDark(),
      'import_tablet_dark.png',
      size: _tablet,
      brightness: Brightness.dark,
    );
  });

  testWidgets('sources at large text', (tester) async {
    await match(
      tester,
      importDefault(),
      'import_sources_large_text.png',
      textScale: 2,
    );
  });

  testWidgets('long progress at large text', (tester) async {
    await match(
      tester,
      importLongContent(),
      'import_long_large_text.png',
      textScale: 2,
    );
  });

  testWidgets('copy progress', (tester) async {
    await match(tester, importLoading(), 'import_importing.png');
  });

  // One golden per test: a second pump with a new theme would capture the
  // theme animation's first frame rather than the dark theme.
  testWidgets('password prompt, light', (tester) async {
    await match(tester, importPassword(), 'import_password_light.png');
  });

  testWidgets('password prompt, dark', (tester) async {
    await match(
      tester,
      importPassword(),
      'import_password_dark.png',
      brightness: Brightness.dark,
    );
  });

  // Separate tests: the frozen fixture Cubit is created once per provider,
  // so re-pumping the same tree would keep showing the first state.
  testWidgets('failure', (tester) async {
    await match(tester, importError(), 'import_error.png');
  });

  testWidgets('permission denied', (tester) async {
    await match(
      tester,
      importPermissionDenied(),
      'import_permission_denied.png',
      shows: ImportKeys.permissionDeniedView,
    );
  });
}
