/// Golden tests for the document viewer.
///
/// Tagged `golden` and run on one canonical configuration in CI: rendering the
/// same widget on two platforms produces font-antialiasing diffs that are noise
/// rather than regressions.
///
/// The page surface is a flat placeholder. A golden of a real rendered page
/// would be a golden of PDFium's output, which is not this project's code and
/// which no CI machine has a file to produce.
@Tags(['golden'])
library;

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/theme/app_palette.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/paper_sheet.dart';
import 'package:doc_scanly/features/document_viewer/infrastructure/repositories/pdfrx_renderer.dart';
import 'package:doc_scanly/features/document_viewer/presentation/cubit/viewer_cubit.dart';
import 'package:doc_scanly/features/document_viewer/presentation/cubit/viewer_state.dart';
import 'package:doc_scanly/features/document_viewer/presentation/screens/viewer_screen.dart';
import 'package:doc_scanly/features/document_viewer/presentation/viewer_keys.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'viewer_test_support.dart';

/// A phone viewport, in logical pixels at a device pixel ratio of one.
const _phone = Size(390, 844);

/// A tablet viewport.
const _tablet = Size(1024, 1366);

/// Stands in for the page-rendering surface.
Widget goldenSurface(
  BuildContext context, {
  required String filePath,
  required String? password,
  required int page,
  required ValueChanged<int> onPageChanged,
}) => ColoredBox(
  key: ViewerKeys.pageView,
  color: context.tokens.paper,
  child: Padding(
    padding: EdgeInsets.all(context.tokens.spacing.l),
    child: Center(
      child: PaperSheet(
        aspectRatio: 1 / 1.414,
        child: Center(
          child: Text(
            'Page $page',
            // The page face is white in every theme, so its text is the
            // light theme's ink rather than the current one.
            style: AppTypography.sectionTitle(
              context,
            )?.copyWith(color: AppPalette.light.ink),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  Future<void> pumpAt(
    WidgetTester tester,
    Size size, {
    Brightness brightness = Brightness.light,
    ViewerHarness? harness,
    ViewerState Function(ViewerState state)? seed,
    bool load = true,
  }) async {
    tester.view.physicalSize = size;
    // One logical pixel per physical pixel, so the golden's dimensions are the
    // viewport's rather than whatever the host machine reports.
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final cubit = (harness ?? ViewerHarness()).cubit();
    addTearDown(cubit.close);
    if (load) await cubit.load();
    if (seed != null) cubit.emit(seed(cubit.state));

    await tester.pumpWidget(
      MaterialApp(
        theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
        home: BlocProvider<ViewerCubit>.value(
          value: cubit,
          child: ViewerScreen(
            surfaceBuilder: goldenSurface,
            onBack: () {},
            onShare: () {},
            onShowDetails: () async {},
            onAction: (_) {},
          ),
        ),
      ),
    );

    // Bounded rather than `pumpAndSettle`: the loading state shows an
    // indefinite progress indicator, which never settles.
    await tester.pump();
    await tester.pump();
  }

  group('viewer goldens', () {
    testWidgets('phone, light', (tester) async {
      await pumpAt(tester, _phone);

      await expectLater(
        find.byType(ViewerScreen),
        matchesGoldenFile('goldens/viewer_phone_light.png'),
      );
    });

    testWidgets('phone, dark', (tester) async {
      await pumpAt(tester, _phone, brightness: Brightness.dark);

      await expectLater(
        find.byType(ViewerScreen),
        matchesGoldenFile('goldens/viewer_phone_dark.png'),
      );
    });

    testWidgets('phone favourite, light', (tester) async {
      await pumpAt(
        tester,
        _phone,
        seed: (state) => state.copyWith(
          document: state.document!.copyWith(isFavourite: true),
        ),
      );

      await expectLater(
        find.byType(ViewerScreen),
        matchesGoldenFile('goldens/viewer_phone_favourite_light.png'),
      );
    });

    testWidgets('phone overflow, light', (tester) async {
      await pumpAt(tester, _phone);
      await tester.tap(find.byKey(ViewerKeys.actionsMenu));
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/viewer_overflow_phone_light.png'),
      );
    });

    testWidgets('tablet, light', (tester) async {
      await pumpAt(tester, _tablet, harness: ViewerHarness());

      await expectLater(
        find.byType(ViewerScreen),
        matchesGoldenFile('goldens/viewer_tablet_light.png'),
      );
    });

    testWidgets('tablet, dark', (tester) async {
      await pumpAt(
        tester,
        _tablet,
        brightness: Brightness.dark,
        harness: ViewerHarness(),
      );

      await expectLater(
        find.byType(ViewerScreen),
        matchesGoldenFile('goldens/viewer_tablet_dark.png'),
      );
    });

    testWidgets('locked, light', (tester) async {
      await pumpAt(
        tester,
        _phone,
        harness: ViewerHarness(
          renderer: FakePdfRenderer(requiredPassword: 'secret'),
        ),
      );

      await expectLater(
        find.byType(ViewerScreen),
        matchesGoldenFile('goldens/viewer_locked_light.png'),
      );
    });

    testWidgets('locked, dark', (tester) async {
      await pumpAt(
        tester,
        _phone,
        brightness: Brightness.dark,
        harness: ViewerHarness(
          renderer: FakePdfRenderer(requiredPassword: 'secret'),
        ),
      );

      await expectLater(
        find.byType(ViewerScreen),
        matchesGoldenFile('goldens/viewer_locked_dark.png'),
      );
    });

    testWidgets('error, light', (tester) async {
      await pumpAt(
        tester,
        _phone,
        harness: ViewerHarness(
          renderer: FakePdfRenderer(failure: const Failure.corruptFile()),
        ),
      );

      await expectLater(
        find.byType(ViewerScreen),
        matchesGoldenFile('goldens/viewer_error_light.png'),
      );
    });
  });
}
