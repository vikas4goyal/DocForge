import 'dart:io';

import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/contracts/models/page_draft.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/document_creation/application/usecases/render_page.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_cubits.dart';
import 'package:doc_scanly/features/document_scanning/presentation/scan_keys.dart';
import 'package:doc_scanly/features/document_scanning/presentation/screens/crop_screen.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

PageQuad box(double left, double top, double right, double bottom) => PageQuad(
  topLeft: NormalisedPoint(x: left, y: top),
  topRight: NormalisedPoint(x: right, y: top),
  bottomRight: NormalisedPoint(x: right, y: bottom),
  bottomLeft: NormalisedPoint(x: left, y: bottom),
);

void main() {
  late Directory cache;
  late RenderPage renderPage;
  late List<PageDraft> continued;
  late int cancelled;

  PageDraft draft() => const PageDraft(
    id: PageId('page-1'),
    originalImagePath: '/staging/page-1.jpg',
  );

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('docscanly_crop_ui_');
    continued = [];
    cancelled = 0;

    renderPage = RenderPage(
      cacheDirectory: cache,
      sizeOf: (path) async => const Result<({int width, int height})>.success((
        width: 1000,
        height: 800,
      )),
      render: (plan, {required destinationPath, transform, scope}) async {
        File(destinationPath).writeAsStringSync('rendered');
        return const Result<void>.success(null);
      },
    );
  });

  tearDown(() async {
    if (cache.existsSync()) await cache.delete(recursive: true);
  });

  /// Lets a Cubit emission reach the widget tree.
  ///
  /// A single pump builds the frame before the emission's microtask has been
  /// delivered, so an assertion straight after a synchronous Cubit call would
  /// read the previous frame.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  /// A renderer whose every render fails, as a full disk would make it.
  RenderPage failingRender() => RenderPage(
    cacheDirectory: cache,
    sizeOf: (path) async => const Result<({int width, int height})>.success((
      width: 1000,
      height: 800,
    )),
    render: (plan, {required destinationPath, transform, scope}) async =>
        const Result<void>.failure(Failure.storage()),
  );

  Future<CropCubit> pumpCrop(
    WidgetTester tester, {
    PageDraft? page,
    RenderPage? renderer,
  }) async {
    final cubit = CropCubit(page ?? draft(), renderer ?? renderPage);
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<CropCubit>.value(
          value: cubit,
          child: CropScreen(
            onNext: continued.add,
            onCancelled: () => cancelled++,
          ),
        ),
      ),
    );
    await tester.pump();
    return cubit;
  }

  /// Drags [finder] by [movement], as the existing handle tests do: through
  /// the detector's own callbacks, because the handles' hit areas overlap and
  /// a synthesised pointer would be claimed by whichever is on top.
  Future<void> dragHandle(
    WidgetTester tester,
    Finder finder,
    Offset movement,
  ) async {
    final detector = tester.widget<GestureDetector>(finder);
    const grab = Offset(32, 32);
    detector.onPanDown!(
      DragDownDetails(globalPosition: grab, localPosition: grab),
    );
    detector.onPanStart!(
      DragStartDetails(globalPosition: grab, localPosition: grab),
    );
    detector.onPanUpdate!(
      DragUpdateDetails(
        globalPosition: grab + movement,
        localPosition: grab + movement,
        delta: movement,
      ),
    );
    detector.onPanEnd!(DragEndDetails());
    await settle(tester);
  }

  /// Where the picture on screen shows the page point [point].
  ///
  /// Read from the drawn image itself — its box, through the transform it is
  /// painted with — so it knows about every flip and turn the picture has, and
  /// nothing about where the selection believes the page is.
  Offset shownAt(WidgetTester tester, NormalisedPoint point) {
    final image = tester.renderObject<RenderBox>(
      find.descendant(
        of: find.byKey(ScanKeys.cropPreview),
        matching: find.byType(Image),
      ),
    );
    return image.localToGlobal(
      Offset(point.x * image.size.width, point.y * image.size.height),
    );
  }

  /// Every corner handle sits on the part of the picture its corner names.
  void expectHandlesOnThePicture(WidgetTester tester, CropCubit cubit) {
    final corners = cubit.state.quad.corners;
    for (var i = 0; i < 4; i++) {
      final handle = tester.getCenter(find.byKey(ScanKeys.cropHandle(i)));
      final shown = shownAt(tester, corners[i]);
      expect(
        (handle - shown).distance,
        lessThan(0.5),
        reason: 'corner $i is drawn away from the page point it will crop at',
      );
    }
  }

  group('a mirrored page', () {
    testWidgets('keeps every handle on the part of the picture it crops', (
      tester,
    ) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.1, 0.2, 0.6, 0.9));
      await settle(tester);
      expectHandlesOnThePicture(tester, cubit);

      await tester.tap(find.byKey(ScanKeys.cropFlipHorizontalButton));
      await settle(tester);
      // The selection was over the left of the page. The page is mirrored, so
      // that part of it is now on the right — and so must the selection be.
      expectHandlesOnThePicture(tester, cubit);

      await tester.tap(find.byKey(ScanKeys.cropFlipVerticalButton));
      await settle(tester);
      expectHandlesOnThePicture(tester, cubit);
    });

    testWidgets('the corner called top left is at the top left of the screen', (
      tester,
    ) async {
      await pumpCrop(tester);
      await tester.tap(find.byKey(ScanKeys.cropFlipHorizontalButton));
      await settle(tester);

      final topLeft = tester.getCenter(find.byKey(ScanKeys.cropHandle(0)));
      final topRight = tester.getCenter(find.byKey(ScanKeys.cropHandle(1)));
      final bottomLeft = tester.getCenter(find.byKey(ScanKeys.cropHandle(3)));

      // The output is built from these names. A "top left" drawn at the top
      // right would be announced, dragged and cropped as the wrong corner.
      expect(topLeft.dx, lessThan(topRight.dx));
      expect(topLeft.dy, lessThan(bottomLeft.dy));
    });

    testWidgets('trimming the edge on the left of the screen removes what is '
        'shown there', (tester) async {
      final cubit = await pumpCrop(tester);
      await tester.tap(find.byKey(ScanKeys.cropFlipHorizontalButton));
      await settle(tester);

      final leftEdge = find.byKey(ScanKeys.cropEdgeHandle(3));
      final rightEdge = find.byKey(ScanKeys.cropEdgeHandle(1));
      final left = tester.getCenter(leftEdge).dx;
      final right = tester.getCenter(rightEdge).dx;
      expect(left, lessThan(right));

      await dragHandle(tester, leftEdge, Offset((right - left) * 0.2, 0));

      // The picture is mirrored, so the left fifth of the screen is showing
      // the page's right fifth. That is what the user trimmed away, so the
      // selection must now end 0.8 of the way across the page — not start 0.2
      // of the way in, which would cut the opposite side.
      final quad = cubit.state.quad;
      expect(quad.topLeft.x, closeTo(0.8, 1e-6));
      expect(quad.bottomLeft.x, closeTo(0.8, 1e-6));
      expect(quad.topRight.x, closeTo(0, 1e-6));
      expect(quad.bottomRight.x, closeTo(0, 1e-6));
      expectHandlesOnThePicture(tester, cubit);
    });

    testWidgets('stays on the picture when it is then turned', (tester) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.7, 0.8));
      await settle(tester);
      await tester.tap(find.byKey(ScanKeys.cropFlipHorizontalButton));
      await settle(tester);

      tester.widget<Slider>(find.byKey(ScanKeys.cropRotationSlider)).onChanged!(
        20,
      );
      await settle(tester);

      // Flip then turn is the order that used to crop a page turned the other
      // way from the one on screen.
      expectHandlesOnThePicture(tester, cubit);
    });

    testWidgets(
      'holds the selection still on screen as a mirrored page turns',
      (tester) async {
        // A real image, so the screen knows the page's size and rewrites the
        // selection as the page turns beneath it — the path a device takes.
        late final File picture;
        await tester.runAsync(() async {
          picture = File('${cache.path}/page.png');
          await picture.writeAsBytes(
            img.encodePng(img.Image(width: 300, height: 400)),
          );
        });
        final cubit = await pumpCrop(
          tester,
          page: PageDraft(
            id: const PageId('page-1'),
            originalImagePath: picture.path,
          ),
        );
        // The decode is real work off the test's fake clock.
        for (var i = 0; i < 50; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await settle(tester);
          final image = tester.getSize(
            find.descendant(
              of: find.byKey(ScanKeys.cropPreview),
              matching: find.byType(Image),
            ),
          );
          if ((image.width / image.height - 0.75).abs() < 0.01) break;
        }
        await settle(tester);
        final loaded = tester.getSize(
          find.descendant(
            of: find.byKey(ScanKeys.cropPreview),
            matching: find.byType(Image),
          ),
        );
        expect(
          loaded.width / loaded.height,
          closeTo(0.75, 0.01),
          reason: 'the picture never decoded, so the turn was not exercised',
        );

        cubit.adjust(box(0.2, 0.2, 0.7, 0.8));
        await settle(tester);
        await tester.tap(find.byKey(ScanKeys.cropFlipHorizontalButton));
        await settle(tester);

        final held = [
          for (var i = 0; i < 4; i++)
            tester.getCenter(find.byKey(ScanKeys.cropHandle(i))),
        ];

        tester
            .widget<Slider>(find.byKey(ScanKeys.cropRotationSlider))
            .onChanged!(15);
        await settle(tester);

        for (var i = 0; i < 4; i++) {
          final now = tester.getCenter(find.byKey(ScanKeys.cropHandle(i)));
          // The frame belongs to the canvas: the page turns under it.
          expect((now - held[i]).distance, lessThan(0.5), reason: 'corner $i');
        }
        // And what is under each corner of the frame is what will be cropped:
        // the page as it is drawn, mirrored and turned the way it looks.
        expectHandlesOnThePicture(tester, cubit);
      },
    );
  });

  group('a selection that is not a page', () {
    testWidgets('a corner dragged across the others stops short', (
      tester,
    ) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);
      final before = cubit.state.quad;

      // The top-left corner hauled far past the bottom-right one.
      await dragHandle(
        tester,
        find.byKey(ScanKeys.cropHandle(0)),
        const Offset(4000, 4000),
      );

      // Following the finger would have made a bow-tie, and the correction
      // would have made a page of it.
      expect(cubit.state.quad, before);
    });

    testWidgets('an edge pushed through the one opposite stops short', (
      tester,
    ) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);
      final before = cubit.state.quad;

      await dragHandle(
        tester,
        find.byKey(ScanKeys.cropEdgeHandle(3)),
        const Offset(4000, 0),
      );

      // Inside out is a mirror image the user never asked for.
      expect(cubit.state.quad, before);
    });

    testWidgets('a selection cannot be squeezed to nothing', (tester) async {
      final cubit = await pumpCrop(tester);
      final left = tester.getCenter(find.byKey(ScanKeys.cropEdgeHandle(3))).dx;
      final right = tester.getCenter(find.byKey(ScanKeys.cropEdgeHandle(1))).dx;

      // Exactly onto the opposite edge: a selection with no width.
      await dragHandle(
        tester,
        find.byKey(ScanKeys.cropEdgeHandle(3)),
        Offset(right - left, 0),
      );

      expect(cubit.state.quad, PageQuad.full);
    });

    testWidgets('an ordinary drag still moves the corner', (tester) async {
      final cubit = await pumpCrop(tester);

      await dragHandle(
        tester,
        find.byKey(ScanKeys.cropHandle(0)),
        const Offset(40, 30),
      );

      expect(cubit.state.quad.topLeft.x, greaterThan(0));
      expect(cubit.state.quad.topLeft.y, greaterThan(0));
    });
  });

  group('controls', () {
    testWidgets('shows apply, revert and next', (tester) async {
      await pumpCrop(tester);

      expect(find.byKey(ScanKeys.cropConfirmButton), findsOneWidget);
      expect(find.byKey(ScanKeys.cropResetButton), findsOneWidget);
      expect(find.byKey(ScanKeys.cropNextButton), findsOneWidget);
    });

    testWidgets('offers no undo control', (tester) async {
      await pumpCrop(tester);

      // Deliberate: an undo that only ever unwinds to the bottom is a flag
      // pretending to be a stack, and revert already does that job.
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('apply is disabled until something is pending', (tester) async {
      await pumpCrop(tester);

      final apply = tester.widget<FilledButton>(
        find.byKey(ScanKeys.cropConfirmButton),
      );
      expect(apply.onPressed, isNull);
    });

    testWidgets('apply becomes available once the selection moves', (
      tester,
    ) async {
      final cubit = await pumpCrop(tester);

      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);

      final apply = tester.widget<FilledButton>(
        find.byKey(ScanKeys.cropConfirmButton),
      );
      expect(apply.onPressed, isNotNull);
    });

    testWidgets('flip updates the preview before Apply', (tester) async {
      await pumpCrop(tester);
      await tester.tap(find.byKey(ScanKeys.cropFlipHorizontalButton));
      await settle(tester);

      final preview = tester.widget<Transform>(
        find.byKey(ScanKeys.cropPreview),
      );
      expect(preview.transform.entry(0, 0), -1);
    });

    testWidgets('crop handles use forgiving 64 point hit regions', (
      tester,
    ) async {
      await pumpCrop(tester);
      final handle = tester.getSize(find.byKey(ScanKeys.cropHandle(0)));
      final edge = tester.getSize(find.byKey(ScanKeys.cropEdgeHandle(0)));
      expect(handle, const Size.square(64));
      expect(edge, const Size.square(64));
    });

    testWidgets('a corner follows the finger without snapping to it', (
      tester,
    ) async {
      await pumpCrop(tester);
      final finder = find.byKey(ScanKeys.cropHandle(0));
      final before = tester.getCenter(finder);
      var detector = tester.widget<GestureDetector>(finder);
      const grabPoint = Offset(50, 44);
      const firstMovement = Offset(10, 8);
      const fingerMovement = Offset(24, 18);

      // Grab away from the visual centre, as a real fingertip usually does.
      detector.onPanDown!(
        DragDownDetails(globalPosition: grabPoint, localPosition: grabPoint),
      );
      detector.onPanStart!(
        DragStartDetails(globalPosition: grabPoint, localPosition: grabPoint),
      );
      detector.onPanUpdate!(
        DragUpdateDetails(
          globalPosition: grabPoint + firstMovement,
          localPosition: grabPoint + firstMovement,
          delta: firstMovement,
        ),
      );
      await tester.pump();

      // A rebuild moves the handle between pointer events. The next update
      // must still be measured from the original touch-down position.
      detector = tester.widget<GestureDetector>(finder);
      detector.onPanUpdate!(
        DragUpdateDetails(
          globalPosition: grabPoint + fingerMovement,
          localPosition: grabPoint + fingerMovement,
          delta: fingerMovement - firstMovement,
        ),
      );
      await tester.pump();

      expect(tester.getCenter(finder) - before, fingerMovement);
    });

    testWidgets('an edge follows the finger without snapping to it', (
      tester,
    ) async {
      await pumpCrop(tester);
      final finder = find.byKey(ScanKeys.cropEdgeHandle(0));
      final before = tester.getCenter(finder);
      var detector = tester.widget<GestureDetector>(finder);
      const grabPoint = Offset(50, 44);
      const firstMovement = Offset(0, 10);
      const fingerMovement = Offset(0, 24);

      detector.onPanDown!(
        DragDownDetails(globalPosition: grabPoint, localPosition: grabPoint),
      );
      detector.onPanStart!(
        DragStartDetails(globalPosition: grabPoint, localPosition: grabPoint),
      );
      detector.onPanUpdate!(
        DragUpdateDetails(
          globalPosition: grabPoint + firstMovement,
          localPosition: grabPoint + firstMovement,
          delta: firstMovement,
        ),
      );
      await tester.pump();

      detector = tester.widget<GestureDetector>(finder);
      detector.onPanUpdate!(
        DragUpdateDetails(
          globalPosition: grabPoint + fingerMovement,
          localPosition: grabPoint + fingerMovement,
          delta: fingerMovement - firstMovement,
        ),
      );
      await tester.pump();

      expect(tester.getCenter(finder) - before, fingerMovement);
    });

    testWidgets('revert is disabled until a crop has been applied', (
      tester,
    ) async {
      await pumpCrop(tester);

      final revert = tester.widget<TextButton>(
        find.byKey(ScanKeys.cropResetButton),
      );
      // Disabled means "nothing of my own layer to revert", not "nothing has
      // been done" — the distinction the two-layer model rests on.
      expect(revert.onPressed, isNull);
    });

    testWidgets('revert becomes available after applying', (tester) async {
      final cubit = await pumpCrop(tester);

      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await cubit.apply();
      await tester.pump();

      final revert = tester.widget<TextButton>(
        find.byKey(ScanKeys.cropResetButton),
      );
      expect(revert.onPressed, isNotNull);
    });
  });

  group('apply', () {
    testWidgets('stays on the crop screen', (tester) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);

      await tester.tap(find.byKey(ScanKeys.cropConfirmButton));
      await tester.pumpAndSettle();

      // The whole point: the result is on screen, ready to be cropped again.
      expect(find.byKey(ScanKeys.cropScreen), findsOneWidget);
      expect(continued, isEmpty);
    });

    testWidgets('records the crop on the page', (tester) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);

      await tester.tap(find.byKey(ScanKeys.cropConfirmButton));
      await tester.pumpAndSettle();

      expect(cubit.state.page.geometry, hasLength(1));
    });

    testWidgets('a failed apply leaves the page turned as it was', (
      tester,
    ) async {
      final cubit = await pumpCrop(tester, renderer: failingRender());
      await tester.tap(find.byKey(ScanKeys.cropFlipHorizontalButton));
      await settle(tester);

      await tester.tap(find.byKey(ScanKeys.cropConfirmButton));
      await tester.pumpAndSettle();

      // The flip is still pending. Squaring the picture here would leave the
      // pending selection drawn for a page that no longer looks the way it did
      // when the selection was made.
      final preview = tester.widget<Transform>(
        find.byKey(ScanKeys.cropPreview),
      );
      expect(preview.transform.entry(0, 0), -1);
      expect(cubit.state.hasUnappliedChanges, isTrue);
      expectHandlesOnThePicture(tester, cubit);
    });

    testWidgets('a successful apply squares the page again', (tester) async {
      await pumpCrop(tester);
      await tester.tap(find.byKey(ScanKeys.cropFlipHorizontalButton));
      await settle(tester);

      await tester.tap(find.byKey(ScanKeys.cropConfirmButton));
      await tester.pumpAndSettle();

      final preview = tester.widget<Transform>(
        find.byKey(ScanKeys.cropPreview),
      );
      expect(preview.transform.entry(0, 0), 1);
    });

    testWidgets('can be applied twice in a row', (tester) async {
      final cubit = await pumpCrop(tester);

      for (var i = 0; i < 2; i++) {
        cubit.adjust(box(0.1, 0.1, 0.9, 0.9));
        await settle(tester);
        await tester.tap(find.byKey(ScanKeys.cropConfirmButton));
        await tester.pumpAndSettle();
      }

      expect(cubit.state.page.geometry, hasLength(2));
    });
  });

  group('next', () {
    testWidgets('continues when nothing is pending', (tester) async {
      await pumpCrop(tester);

      await tester.tap(find.byKey(ScanKeys.cropNextButton));
      await tester.pumpAndSettle();

      expect(continued, hasLength(1));
      expect(find.byKey(ScanKeys.cropApplyPrompt), findsNothing);
    });

    testWidgets('prompts when a change was never applied', (tester) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);

      await tester.tap(find.byKey(ScanKeys.cropNextButton));
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.cropApplyPrompt), findsOneWidget);
      expect(continued, isEmpty);
    });

    testWidgets('confirming applies and then continues', (tester) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);
      await tester.tap(find.byKey(ScanKeys.cropNextButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.cropPromptApply));
      await tester.pumpAndSettle();

      expect(continued.single.geometry, hasLength(1));
    });

    testWidgets('a failed apply does not continue', (tester) async {
      final cubit = await pumpCrop(tester, renderer: failingRender());
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);
      await tester.tap(find.byKey(ScanKeys.cropNextButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.cropPromptApply));
      await tester.pumpAndSettle();

      // The user said "apply, then continue". Continuing anyway would carry
      // the uncropped page into enhancement as though the crop had worked.
      expect(continued, isEmpty);
      expect(find.byKey(ScanKeys.cropScreen), findsOneWidget);
      // Still pending, so it can be tried again.
      expect(cubit.state.hasUnappliedChanges, isTrue);
      expect(cubit.state.page.hasGeometry, isFalse);
    });

    testWidgets('declining continues without applying', (tester) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);
      await tester.tap(find.byKey(ScanKeys.cropNextButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.cropPromptSkip));
      await tester.pumpAndSettle();

      expect(continued, hasLength(1));
      expect(continued.single.hasGeometry, isFalse);
    });

    testWidgets('dismissing the prompt stays put with the change intact', (
      tester,
    ) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);
      await tester.tap(find.byKey(ScanKeys.cropNextButton));
      await tester.pumpAndSettle();

      // Tapping the barrier dismisses without answering.
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      expect(continued, isEmpty);
      expect(find.byKey(ScanKeys.cropScreen), findsOneWidget);
      expect(cubit.state.hasUnappliedChanges, isTrue);
    });

    testWidgets('does not prompt after everything has been applied', (
      tester,
    ) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);
      await tester.tap(find.byKey(ScanKeys.cropConfirmButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.cropNextButton));
      await tester.pumpAndSettle();

      expect(find.byKey(ScanKeys.cropApplyPrompt), findsNothing);
      expect(continued, hasLength(1));
    });
  });

  group('revert', () {
    testWidgets('clears the geometry', (tester) async {
      final cubit = await pumpCrop(tester);
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      await settle(tester);
      await tester.tap(find.byKey(ScanKeys.cropConfirmButton));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ScanKeys.cropResetButton));
      await tester.pumpAndSettle();

      expect(cubit.state.page.hasGeometry, isFalse);
    });

    testWidgets('is labelled for the layer it affects', (tester) async {
      await pumpCrop(tester);

      // Not "Reset": with two revertible layers, a bare Reset reads as
      // undo-everything, which is exactly what it must not do.
      expect(find.text('Revert to original'), findsOneWidget);
    });
  });

  group('cancel', () {
    testWidgets('leaves without continuing', (tester) async {
      await pumpCrop(tester);

      await tester.tap(find.byKey(const Key('scan_crop_cancel_button')));
      await tester.pumpAndSettle();

      expect(cancelled, 1);
      expect(continued, isEmpty);
    });
  });
}
