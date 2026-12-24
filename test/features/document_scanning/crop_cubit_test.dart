import 'dart:async';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:doc_scanly/core/contracts/geometry/page_geometry.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/contracts/models/page_draft.dart';
import 'package:doc_scanly/core/contracts/models/page_render_plan.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/document_creation/application/usecases/render_page.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_cubits.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_states.dart';
import 'package:flutter_test/flutter_test.dart';

PageQuad box(double left, double top, double right, double bottom) => PageQuad(
  topLeft: NormalisedPoint(x: left, y: top),
  topRight: NormalisedPoint(x: right, y: top),
  bottomRight: NormalisedPoint(x: right, y: bottom),
  bottomLeft: NormalisedPoint(x: left, y: bottom),
);

const enhancement = EnhancementSettings(
  filter: EnhancementFilter.blackAndWhite,
  contrast: 0.4,
);

void main() {
  late Directory cache;
  late List<PageRenderPlan> renders;
  late Failure? renderFailure;
  late RenderPage renderPage;
  late List<String?> renderScopes;
  late List<String> cancelledScopes;

  PageDraft draft({EnhancementSettings? withEnhancement}) => PageDraft(
    id: const PageId('page-1'),
    originalImagePath: '/staging/page-1.jpg',
    enhancement: withEnhancement ?? EnhancementSettings.none,
  );

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('docscanly_crop_');
    renders = [];
    renderFailure = null;
    renderScopes = [];
    cancelledScopes = [];

    renderPage = RenderPage(
      cacheDirectory: cache,
      sizeOf: (path) async => const Result<({int width, int height})>.success((
        width: 1000,
        height: 800,
      )),
      render: (plan, {required destinationPath, transform, scope}) async {
        renders.add(plan);
        renderScopes.add(scope);
        final configured = renderFailure;
        if (configured != null) return Result<void>.failure(configured);
        File(destinationPath).writeAsStringSync('rendered');
        return const Result<void>.success(null);
      },
      cancelRender: (scope) async => cancelledScopes.add(scope),
    );
  });

  tearDown(() async {
    if (cache.existsSync()) await cache.delete(recursive: true);
  });

  CropCubit build({PageDraft? page}) => CropCubit(page ?? draft(), renderPage);

  group('initial state', () {
    test('starts with nothing pending', () {
      final state = CropState.adjusting(draft());

      expect(state.quad, PageQuad.full);
      expect(state.rotationDegrees, 0);
      expect(state.hasUnappliedChanges, isFalse);
      expect(state.canApply, isFalse);
    });

    test('revert is unavailable on a page with no crop', () {
      expect(CropState.adjusting(draft()).canRevert, isFalse);
    });

    test('revert is available on a page that was already cropped', () {
      final cropped = draft().withCrop(CropOp(quad: box(0.1, 0.1, 0.9, 0.9)));

      expect(CropState.adjusting(cropped).canRevert, isTrue);
    });
  });

  group('adjusting', () {
    blocTest<CropCubit, CropState>(
      'moving a handle marks the change as unapplied',
      build: build,
      act: (cubit) => cubit.adjust(box(0.2, 0.2, 0.8, 0.8)),
      verify: (cubit) {
        expect(cubit.state.hasUnappliedChanges, isTrue);
        expect(cubit.state.canApply, isTrue);
      },
    );

    blocTest<CropCubit, CropState>(
      'rotating alone counts as an unapplied change',
      build: build,
      act: (cubit) => cubit.rotate(7),
      verify: (cubit) => expect(cubit.state.hasUnappliedChanges, isTrue),
    );

    blocTest<CropCubit, CropState>(
      'adjusting does not touch the page',
      build: build,
      act: (cubit) => cubit.adjust(box(0.2, 0.2, 0.8, 0.8)),
      verify: (cubit) {
        // Leaving without applying has to leave the page exactly as it was.
        expect(cubit.state.page.hasGeometry, isFalse);
      },
    );
  });

  group('apply', () {
    blocTest<CropCubit, CropState>(
      'uses one cancellable scope and cancels it on close',
      build: build,
      act: (cubit) async {
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
      },
      verify: (cubit) async {
        expect(renderScopes, isNotEmpty);
        expect(renderScopes.toSet(), {'crop:page-1'});
        await cubit.close();
        expect(cancelledScopes, isNotEmpty);
        expect(cancelledScopes, everyElement('crop:page-1'));
      },
    );

    blocTest<CropCubit, CropState>(
      'appends to the geometry rather than replacing the original',
      build: build,
      act: (cubit) async {
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
      },
      verify: (cubit) {
        expect(cubit.state.page.geometry, hasLength(1));
        expect(cubit.state.page.originalImagePath, '/staging/page-1.jpg');
      },
    );

    blocTest<CropCubit, CropState>(
      'resets the view so the result can be cropped again',
      build: build,
      act: (cubit) async {
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        cubit.rotate(5);
        await cubit.apply();
      },
      verify: (cubit) {
        // The crop just made is part of the picture now, not still pending.
        expect(cubit.state.quad, PageQuad.full);
        expect(cubit.state.rotationDegrees, 0);
        expect(cubit.state.hasUnappliedChanges, isFalse);
      },
    );

    blocTest<CropCubit, CropState>(
      'applying twice accumulates two operations',
      build: build,
      act: (cubit) async {
        cubit.adjust(box(0.1, 0.1, 0.9, 0.9));
        await cubit.apply();
        cubit.adjust(box(0.1, 0.1, 0.9, 0.9));
        await cubit.apply();
      },
      verify: (cubit) => expect(cubit.state.page.geometry, hasLength(2)),
    );

    blocTest<CropCubit, CropState>(
      'carries the rotation into the recorded operation',
      build: build,
      act: (cubit) async {
        cubit.rotate(12);
        await cubit.apply();
      },
      verify: (cubit) =>
          expect(cubit.state.page.geometry.single.rotationDegrees, 12),
    );

    blocTest<CropCubit, CropState>(
      'does nothing when there is nothing pending',
      build: build,
      act: (cubit) => cubit.apply(),
      verify: (cubit) => expect(cubit.state.page.hasGeometry, isFalse),
    );

    blocTest<CropCubit, CropState>(
      'leaves the enhancement untouched',
      build: () => build(page: draft(withEnhancement: enhancement)),
      act: (cubit) async {
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
      },
      verify: (cubit) => expect(cubit.state.page.enhancement, enhancement),
    );

    blocTest<CropCubit, CropState>(
      'renders the enhanced result, not raw pixels',
      build: () => build(page: draft(withEnhancement: enhancement)),
      act: (cubit) async {
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
      },
      verify: (cubit) {
        // The row thumbnail is enhanced; a crop screen showing raw pixels
        // would read as though the enhancement had been lost.
        expect(renders.last.enhancement, enhancement);
      },
    );
  });

  group('a selection that is not a page', () {
    PageQuad bowTie() => const PageQuad(
      topLeft: NormalisedPoint(x: 0.1, y: 0.1),
      topRight: NormalisedPoint(x: 0.9, y: 0.1),
      bottomRight: NormalisedPoint(x: 0.1, y: 0.9),
      bottomLeft: NormalisedPoint(x: 0.9, y: 0.9),
    );

    test('is not applied when its corners have crossed', () async {
      final cubit = build();
      addTearDown(cubit.close);
      cubit.adjust(bowTie());

      final applied = await cubit.apply();

      // The correction would have rendered a folded smear and called it the
      // page. Nothing is rendered and nothing is appended.
      expect(applied, isFalse);
      expect(cubit.state.page.hasGeometry, isFalse);
      expect(renders, isEmpty);
      expect(cubit.state.canApply, isFalse);
    });

    test('is not applied when it has been squeezed to a line', () async {
      final cubit = build();
      addTearDown(cubit.close);
      cubit.adjust(box(0.5, 0.1, 0.5, 0.9));

      expect(await cubit.apply(), isFalse);
      expect(cubit.state.page.hasGeometry, isFalse);
      expect(renders, isEmpty);
    });

    test('a mirrored selection is still applied', () async {
      final cubit = build();
      addTearDown(cubit.close);
      // What a horizontal flip leaves pending: the same outline with its left
      // and right corners exchanged.
      cubit.adjust(
        const PageQuad(
          topLeft: NormalisedPoint(x: 0.8, y: 0.2),
          topRight: NormalisedPoint(x: 0.2, y: 0.2),
          bottomRight: NormalisedPoint(x: 0.2, y: 0.8),
          bottomLeft: NormalisedPoint(x: 0.8, y: 0.8),
        ),
      );

      expect(await cubit.apply(), isTrue);
      expect(cubit.state.page.geometry, hasLength(1));
    });
  });

  group('a selection turned away and back', () {
    test('is the whole page again, not a change waiting to be applied', () {
      final cubit = build();
      addTearDown(cubit.close);

      // What holding the selection still through a turn and its reverse leaves
      // behind: the whole page, give or take the arithmetic.
      cubit.adjust(
        const PageQuad(
          topLeft: NormalisedPoint(x: 2e-13, y: -1e-13),
          topRight: NormalisedPoint(x: 1 - 4e-13, y: 3e-14),
          bottomRight: NormalisedPoint(x: 1 + 2e-13, y: 1 - 1e-13),
          bottomLeft: NormalisedPoint(x: -3e-14, y: 1 + 5e-14),
        ),
      );

      expect(cubit.state.quad, PageQuad.full);
      // Otherwise Apply lights up and Next asks about a change nobody made.
      expect(cubit.state.hasUnappliedChanges, isFalse);
      expect(cubit.state.canApply, isFalse);
    });

    test('a real adjustment is kept exactly as placed', () {
      final cubit = build();
      addTearDown(cubit.close);

      cubit.adjust(box(0.001, 0.2, 0.8, 0.8));

      expect(cubit.state.quad, box(0.001, 0.2, 0.8, 0.8));
      expect(cubit.state.hasUnappliedChanges, isTrue);
    });
  });

  group('a render that has been overtaken', () {
    test('is not shown over the page that replaced it', () async {
      // The opening render of a cropped page is slow; the user reverts the
      // crop before it lands.
      final held = Completer<void>();
      final slow = RenderPage(
        cacheDirectory: cache,
        sizeOf: (path) async => const Result<({int width, int height})>.success(
          (width: 1000, height: 800),
        ),
        render: (plan, {required destinationPath, transform, scope}) async {
          await held.future;
          File(destinationPath).writeAsStringSync('rendered');
          return const Result<void>.success(null);
        },
      );
      final cropped = draft().withCrop(CropOp(quad: box(0.2, 0.2, 0.8, 0.8)));
      final cubit = CropCubit(cropped, slow);
      addTearDown(cubit.close);

      await cubit.revertToOriginal();
      final afterRevert = cubit.state.renderPath;
      expect(afterRevert, draft().originalImagePath);

      held.complete();
      await pumpEventQueue();

      // The cropped render landing now would put the crop back on screen under
      // a selection drawn for the whole page.
      expect(cubit.state.renderPath, afterRevert);
      expect(cubit.state.page.hasGeometry, isFalse);
    });

    test('nor over a crop applied while it was running', () async {
      final held = Completer<void>();
      var calls = 0;
      final slowFirst = RenderPage(
        cacheDirectory: cache,
        sizeOf: (path) async => const Result<({int width, int height})>.success(
          (width: 1000, height: 800),
        ),
        render: (plan, {required destinationPath, transform, scope}) async {
          if (++calls == 1) await held.future;
          File(destinationPath).writeAsStringSync('rendered');
          return const Result<void>.success(null);
        },
      );
      final cropped = draft().withCrop(CropOp(quad: box(0.1, 0.1, 0.9, 0.9)));
      final cubit = CropCubit(cropped, slowFirst);
      addTearDown(cubit.close);

      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      expect(await cubit.apply(), isTrue);
      final applied = cubit.state.renderPath;

      held.complete();
      await pumpEventQueue();

      expect(cubit.state.renderPath, applied);
      expect(cubit.state.page.geometry, hasLength(2));
    });
  });

  group('apply failure', () {
    test('says it did not apply', () async {
      final cubit = build();
      addTearDown(cubit.close);
      renderFailure = const Failure.unexpected();
      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));

      // What the screen reads before deciding whether to move on.
      expect(await cubit.apply(), isFalse);

      renderFailure = null;
      expect(await cubit.apply(), isTrue);
    });

    blocTest<CropCubit, CropState>(
      'reports the failure and keeps the page unchanged',
      build: build,
      act: (cubit) async {
        renderFailure = const Failure.unexpected();
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
      },
      verify: (cubit) {
        expect(cubit.state.failure, isNotNull);
        // The crop was never appended, so the user can adjust and try again.
        expect(cubit.state.page.hasGeometry, isFalse);
        expect(cubit.state.status, CropStatus.adjusting);
      },
    );

    blocTest<CropCubit, CropState>(
      'a later success clears the error',
      build: build,
      act: (cubit) async {
        renderFailure = const Failure.unexpected();
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();

        renderFailure = null;
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
      },
      verify: (cubit) => expect(cubit.state.failure, isNull),
    );

    test('keeps the first render of the page, still on its way when the crop '
        'failed', () async {
      final held = Completer<void>();
      var calls = 0;
      final slowFirst = RenderPage(
        cacheDirectory: cache,
        sizeOf: (path) async => const Result<({int width, int height})>.success(
          (width: 1000, height: 800),
        ),
        render: (plan, {required destinationPath, transform, scope}) async {
          if (++calls > 1) {
            return const Result<void>.failure(Failure.unexpected());
          }
          await held.future;
          File(destinationPath).writeAsStringSync('rendered');
          return const Result<void>.success(null);
        },
      );
      final enhanced = draft(withEnhancement: enhancement);
      final cubit = CropCubit(enhanced, slowFirst);
      addTearDown(cubit.close);

      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      expect(await cubit.apply(), isFalse);
      held.complete();
      await pumpEventQueue();

      // The page is unchanged, so its render is still the right picture.
      // Dropped, the canvas fell back to the original: the page without its
      // enhancement, under a selection drawn for the page with it.
      expect(
        cubit.state.renderPath,
        contains(PageRenderPlan.of(enhanced).cacheKey),
      );
    });

    test('renders the page again when the failed crop cancelled its first '
        'render', () async {
      late Completer<Result<void>> first;
      var calls = 0;
      // As the native writer does: a request cancels the one before it in the
      // same scope, so the crop's render ends the page's own first render.
      final scoped = RenderPage(
        cacheDirectory: cache,
        sizeOf: (path) async => const Result<({int width, int height})>.success(
          (width: 1000, height: 800),
        ),
        render: (plan, {required destinationPath, transform, scope}) {
          calls++;
          if (calls == 1) return (first = Completer<Result<void>>()).future;
          if (calls == 2) {
            first.complete(const Result<void>.failure(Failure.cancelled()));
            return Future.value(
              const Result<void>.failure(Failure.unexpected()),
            );
          }
          File(destinationPath).writeAsStringSync('rendered');
          return Future.value(const Result<void>.success(null));
        },
      );
      final enhanced = draft(withEnhancement: enhancement);
      final cubit = CropCubit(enhanced, scoped);
      addTearDown(cubit.close);

      cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
      expect(await cubit.apply(), isFalse);
      await pumpEventQueue();

      expect(calls, 3);
      expect(
        cubit.state.renderPath,
        contains(PageRenderPlan.of(enhanced).cacheKey),
      );
      expect(cubit.state.page.hasGeometry, isFalse);
    });
  });

  group('revert', () {
    blocTest<CropCubit, CropState>(
      'discards every crop applied',
      build: build,
      act: (cubit) async {
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
        await cubit.revertToOriginal();
      },
      verify: (cubit) {
        expect(cubit.state.page.geometry, isEmpty);
        expect(cubit.state.canRevert, isFalse);
      },
    );

    blocTest<CropCubit, CropState>(
      'keeps the enhancement',
      build: () => build(page: draft(withEnhancement: enhancement)),
      act: (cubit) async {
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
        await cubit.revertToOriginal();
      },
      verify: (cubit) {
        // The user gets the full original frame back, still enhanced — that is
        // the whole point of holding the two layers apart.
        expect(cubit.state.page.enhancement, enhancement);
        expect(cubit.state.page.geometry, isEmpty);
      },
    );

    blocTest<CropCubit, CropState>(
      'resets the pending selection and rotation',
      build: build,
      act: (cubit) async {
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
        cubit.rotate(20);
        await cubit.revertToOriginal();
      },
      verify: (cubit) {
        expect(cubit.state.quad, PageQuad.full);
        expect(cubit.state.rotationDegrees, 0);
      },
    );

    blocTest<CropCubit, CropState>(
      'does nothing when no crop has been applied',
      build: build,
      act: (cubit) => cubit.revertToOriginal(),
      verify: (cubit) => expect(cubit.state.page.hasGeometry, isFalse),
    );
  });

  group('the page it hands back', () {
    blocTest<CropCubit, CropState>(
      'carries whatever geometry was applied',
      build: build,
      act: (cubit) async {
        cubit.adjust(box(0.2, 0.2, 0.8, 0.8));
        await cubit.apply();
      },
      verify: (cubit) => expect(cubit.page.geometry, hasLength(1)),
    );

    blocTest<CropCubit, CropState>(
      'carries no geometry when the user only looked',
      build: build,
      act: (cubit) async {},
      verify: (cubit) => expect(cubit.page.hasGeometry, isFalse),
    );
  });
}
