import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/core/contracts/geometry/page_geometry.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/contracts/models/page_draft.dart';
import 'package:doc_scanly/core/contracts/models/page_render_plan.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/document_creation/application/usecases/render_page.dart';
import 'package:flutter_test/flutter_test.dart';

PageQuad box(double left, double top, double right, double bottom) => PageQuad(
  topLeft: NormalisedPoint(x: left, y: top),
  topRight: NormalisedPoint(x: right, y: top),
  bottomRight: NormalisedPoint(x: right, y: bottom),
  bottomLeft: NormalisedPoint(x: left, y: bottom),
);

CropOp crop([double inset = 0.1]) =>
    CropOp(quad: box(inset, inset, 1 - inset, 1 - inset));

void main() {
  late Directory cache;
  late List<PageRenderPlan> rendered;
  late List<ComposedGeometry?> transforms;
  late Failure? renderFailure;
  late Completer<void>? gate;
  late RenderPage renderPage;
  late List<String> cancellations;

  PageDraft draft() => const PageDraft(
    id: PageId('page-1'),
    originalImagePath: '/staging/page-1.jpg',
  );

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('docscanly_render_');
    rendered = [];
    transforms = [];
    renderFailure = null;
    gate = null;
    cancellations = [];

    renderPage = RenderPage(
      cacheDirectory: cache,
      sizeOf: (path) async => const Result<({int width, int height})>.success((
        width: 1000,
        height: 800,
      )),
      render: (plan, {required destinationPath, transform, scope}) async {
        rendered.add(plan);
        transforms.add(transform);
        if (gate != null) await gate!.future;

        final configured = renderFailure;
        if (configured != null) return Result<void>.failure(configured);

        File(destinationPath).writeAsStringSync('rendered');
        return const Result<void>.success(null);
      },
      cancelRender: (scope) async => cancellations.add(scope),
    );
  });

  tearDown(() async {
    if (cache.existsSync()) await cache.delete(recursive: true);
  });

  group('pass-through', () {
    test('an unedited page renders as its own original', () async {
      final result = await renderPage(PageRenderPlan.of(draft()));

      // Nothing has been applied, so copying the file would produce a
      // byte-for-byte duplicate of one that already exists.
      expect(result.valueOrNull, '/staging/page-1.jpg');
      expect(rendered, isEmpty);
    });
  });

  group('rendering', () {
    test(
      'forwards editor scopes and cancellation to the pixel writer',
      () async {
        final plan = PageRenderPlan.of(draft().withCrop(crop()));

        await renderPage(plan, scope: 'editor:page-1');
        await renderPage.cancel('editor:page-1');

        expect(cancellations, ['editor:page-1']);
      },
    );

    test('renders a page that has a crop', () async {
      final result = await renderPage(
        PageRenderPlan.of(draft().withCrop(crop())),
      );

      expect(rendered, hasLength(1));
      expect(File(result.valueOrNull!).readAsStringSync(), 'rendered');
    });

    test('composes the whole chain into one transform', () async {
      await renderPage(
        PageRenderPlan.of(draft().withCrop(crop()).withCrop(crop(0.2))),
      );

      // One render, one transform: the original is resampled once however many
      // times the user cropped.
      expect(rendered, hasLength(1));
      expect(transforms.single, isNotNull);
      expect(transforms.single!.transform.isValid, isTrue);
    });

    test('an enhancement-only page needs no transform', () async {
      await renderPage(
        PageRenderPlan.of(
          draft().withEnhancement(
            const EnhancementSettings(filter: EnhancementFilter.blackAndWhite),
          ),
        ),
      );

      // No geometry, so nothing to resample — running an identity transform
      // over the image would cost a pass for no change.
      expect(transforms.single, isNull);
    });
  });

  group('caching', () {
    test('an unchanged plan reuses its render', () async {
      final plan = PageRenderPlan.of(draft().withCrop(crop()));
      await renderPage(plan);

      await renderPage(plan);

      expect(rendered, hasLength(1));
    });

    test('a changed crop renders again', () async {
      await renderPage(PageRenderPlan.of(draft().withCrop(crop())));

      await renderPage(PageRenderPlan.of(draft().withCrop(crop(0.2))));

      expect(rendered, hasLength(2));
    });

    test('a changed enhancement renders again', () async {
      final cropped = draft().withCrop(crop());
      await renderPage(PageRenderPlan.of(cropped));

      await renderPage(
        PageRenderPlan.of(
          cropped.withEnhancement(
            const EnhancementSettings(filter: EnhancementFilter.grayscale),
          ),
        ),
      );

      expect(rendered, hasLength(2));
    });

    test('a preview and a full render do not share a file', () async {
      final edited = draft().withCrop(crop());
      final preview = await renderPage(PageRenderPlan.of(edited));

      final full = await renderPage(
        PageRenderPlan.of(edited, scale: RenderScale.full),
      );

      expect(full.valueOrNull, isNot(preview.valueOrNull));
      expect(rendered, hasLength(2));
    });

    test('two callers wanting the same render share one', () async {
      gate = Completer<void>();
      final plan = PageRenderPlan.of(draft().withCrop(crop()));

      final first = renderPage(plan);
      final second = renderPage(plan);
      gate!.complete();
      await Future.wait([first, second]);

      // A row scrolling into view and the crop screen opening want the same
      // picture; producing it twice is pure waste.
      expect(rendered, hasLength(1));
    });
  });

  group('failure', () {
    test('a failed render is reported', () async {
      renderFailure = const Failure.unexpected();

      final result = await renderPage(
        PageRenderPlan.of(draft().withCrop(crop())),
      );

      expect(result.isFailure, isTrue);
    });

    test('a failed render leaves no partial file to be served', () async {
      renderFailure = const Failure.unexpected();
      final plan = PageRenderPlan.of(draft().withCrop(crop()));
      await renderPage(plan);

      renderFailure = null;
      await renderPage(plan);

      // Had the partial survived, the existence check would have served it as
      // a finished render.
      expect(rendered, hasLength(2));
    });

    test('a failure reading the original size is reported', () async {
      final failing = RenderPage(
        cacheDirectory: cache,
        sizeOf: (path) async => const Result<({int width, int height})>.failure(
          Failure.corruptFile(),
        ),
        render: (plan, {required destinationPath, transform, scope}) async =>
            const Result<void>.success(null),
      );

      final result = await failing(PageRenderPlan.of(draft().withCrop(crop())));

      expect(result.failureOrNull, isA<CorruptFileFailure>());
    });
  });

  group('reading the original size', () {
    late int sizeReads;
    late RenderPage counting;
    late File original;

    PageDraft staged() =>
        PageDraft(id: const PageId('page-1'), originalImagePath: original.path);

    setUp(() {
      sizeReads = 0;
      original = File('${cache.path}/original.jpg')..writeAsStringSync('photo');
      counting = RenderPage(
        cacheDirectory: cache,
        sizeOf: (path) async {
          sizeReads++;
          return const Result<({int width, int height})>.success((
            width: 1000,
            height: 800,
          ));
        },
        render: (plan, {required destinationPath, transform, scope}) async {
          File(destinationPath).writeAsStringSync('rendered');
          return const Result<void>.success(null);
        },
      );
    });

    test('an original is measured once, however many plans use it', () async {
      // Every enhancement setting over a cropped page is a new plan. Measuring
      // the photograph for each one made every preview pay for a full decode.
      final cropped = staged().withCrop(crop());
      await counting(PageRenderPlan.of(cropped));
      await counting(PageRenderPlan.of(cropped.withCrop(crop(0.2))));
      await counting(
        PageRenderPlan.of(
          cropped.withEnhancement(
            const EnhancementSettings(filter: EnhancementFilter.grayscale),
          ),
        ),
      );

      expect(sizeReads, 1);
    });

    test('two renders starting together share one measurement', () async {
      final cropped = staged().withCrop(crop());
      await Future.wait([
        counting(PageRenderPlan.of(cropped)),
        counting(PageRenderPlan.of(cropped.withCrop(crop(0.2)))),
      ]);

      expect(sizeReads, 1);
    });

    test('a replaced original is measured again', () async {
      await counting(PageRenderPlan.of(staged().withCrop(crop())));
      original.writeAsStringSync('a different, longer photograph');

      await counting(PageRenderPlan.of(staged().withCrop(crop(0.2))));

      expect(sizeReads, 2);
    });

    test('a failed measurement is not remembered', () async {
      var fail = true;
      final flaky = RenderPage(
        cacheDirectory: cache,
        sizeOf: (path) async {
          sizeReads++;
          return fail
              ? const Result<({int width, int height})>.failure(
                  Failure.storage(),
                )
              : const Result<({int width, int height})>.success((
                  width: 1000,
                  height: 800,
                ));
        },
        render: (plan, {required destinationPath, transform, scope}) async {
          File(destinationPath).writeAsStringSync('rendered');
          return const Result<void>.success(null);
        },
      );
      final plan = PageRenderPlan.of(staged().withCrop(crop()));

      expect((await flaky(plan)).isFailure, isTrue);
      fail = false;

      expect((await flaky(plan)).isSuccess, isTrue);
      expect(sizeReads, 2);
    });
  });

  group('discardAll', () {
    test('removes every cached render', () async {
      final result = await renderPage(
        PageRenderPlan.of(draft().withCrop(crop())),
      );

      await renderPage.discardAll();

      expect(File(result.valueOrNull!).existsSync(), isFalse);
    });

    test('succeeds when nothing was ever rendered', () async {
      expect((await renderPage.discardAll()).isSuccess, isTrue);
    });

    test('the cache can be cleared without holding the renderer', () async {
      final result = await renderPage(
        PageRenderPlan.of(draft().withCrop(crop())),
      );

      // What the session's discard does: it knows the cache directory, not the
      // renderer.
      final cleared = await RenderPage.discardCache(cache);

      expect(cleared.isSuccess, isTrue);
      expect(File(result.valueOrNull!).existsSync(), isFalse);
      expect(
        Directory(
          '${cache.path}/${RenderPage.defaultDirectoryName}',
        ).existsSync(),
        isFalse,
      );
    });
  });
}
