/// Tier 2 — the compact dashboard over its real Cubit and storage boundaries.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/document_file_resolver.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_library/application/usecases/bulk_document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_queries.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_thumbnails.dart';
import 'package:doc_scanly/features/document_library/application/usecases/library_folder_usecases.dart';
import 'package:doc_scanly/features/document_library/infrastructure/datasource/derived_thumbnail_cache.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/library_dashboard_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/dashboard_screen.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/document_thumbnail.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/component_harness.dart';
import '../fakes.dart';

void main() {
  late InMemoryPublicFileStore store;
  late FakeDocumentRepository documents;
  late DashboardCubit cubit;
  late List<String> thumbnailRequests;

  Document seed(String relative, int day) {
    final path = LibraryPath.parse(relative);
    final document = Document(
      id: DocumentId(relative),
      title: path.baseName,
      createdAt: DateTime.utc(2026, 8, day),
      updatedAt: DateTime.utc(2026, 8, day),
      pageCount: 2,
      sizeInBytes: 2048,
      libraryPath: path,
    );
    store.files[relative] = 'pdf';
    for (var depth = 1; depth <= path.folders.length; depth++) {
      store.folderPaths.add(path.folders.sublist(0, depth).join('/'));
    }
    documents.documents[document.id] = document;
    return document;
  }

  Future<void> pumpDashboard(
    WidgetTester tester, {
    DocumentThumbnailSource? thumbnails,
  }) async {
    final folders = FakeFolderRepository();
    final move = MoveDocument(
      documents,
      FixedClock(DateTime.utc(2026, 9)),
      store,
      folders,
    );
    cubit = DashboardCubit(
      store: store,
      index: documents,
      bulkMoveDocuments: BulkMoveDocuments(move.toFolder),
      moveLibraryFolder: MoveLibraryFolder(store, folders, documents),
      loadMoveDestinations: LoadMoveDestinations(store),
    );
    addTearDown(cubit.close);

    await pumpComponent(
      tester,
      DashboardScreen(
        thumbnails:
            thumbnails ??
            DocumentThumbnailSource(
              load: (document, pageNumber) async {
                thumbnailRequests.add('${document.id.value}:$pageNumber');
                return const Result<String>.failure(Failure.pdf());
              },
            ),
        actions: DashboardActions(
          onOpenDocument: (_) {},
          onCreateFolder: (_) {},
          onImportPdf: () {},
        ),
      ),
      providers: [BlocProvider<DashboardCubit>.value(value: cubit)],
    );
    await cubit.load();
    await settleComponent(tester);
  }

  setUp(() {
    store = InMemoryPublicFileStore();
    documents = FakeDocumentRepository();
    thumbnailRequests = [];
  });

  testWidgets('root sections share one scroll and Recent stays one lane', (
    tester,
  ) async {
    for (var index = 1; index <= 7; index++) {
      seed('Document $index.pdf', index);
    }

    await pumpDashboard(tester);

    expectVisible(DashboardKeys.scrollView);
    expectNotVisible(DashboardKeys.breadcrumb);
    final recents = tester.widget<ListView>(find.byKey(DashboardKeys.recents));
    expect(recents.scrollDirection, Axis.horizontal);
    // The horizontal builder creates only the tiles near the viewport; the
    // real Cubit is the authority that proves the lane itself is capped at 5.
    expect(cubit.state.recents, hasLength(DashboardCubit.maxRecents));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'dashboard_recent_',
            ),
      ),
      findsAtLeastNWidgets(1),
    );
    expect(thumbnailRequests, isNotEmpty);
    expect(
      thumbnailRequests.every((request) => request.endsWith(':1')),
      isTrue,
    );
    expectVisible(LibraryKeys.documentThumbnail('Document 7.pdf'));
  });

  testWidgets('opening a nested folder adds the navigable breadcrumb', (
    tester,
  ) async {
    seed('Invoices/Receipt.pdf', 1);
    await pumpDashboard(tester);

    await cubit.openFolder('Invoices');
    await settleComponent(tester);

    expectVisible(DashboardKeys.breadcrumb);
    expectVisible(DashboardKeys.breadcrumbRoot);
    expect(find.text('Invoices'), findsOneWidget);
  });

  group('moving', () {
    Future<void> tapKey(WidgetTester tester, Key key) async {
      await tester.ensureVisible(find.byKey(key));
      await tester.tap(find.byKey(key));
      await settleComponent(tester);
    }

    Future<void> selectAll(WidgetTester tester) async {
      await tapKey(tester, DashboardKeys.selectButton);
      await tapKey(tester, DashboardKeys.selectAll);
    }

    Future<void> openFolderMenu(WidgetTester tester, String name) async {
      await tapKey(tester, DashboardKeys.folderMenu(name));
      await tester.tap(find.byKey(DashboardKeys.folderMove));
      await settleComponent(tester);
    }

    testWidgets('bulk Move files every selected document in one action', (
      tester,
    ) async {
      seed('One.pdf', 1);
      seed('Two.pdf', 2);
      store.folderPaths.add('Tax');
      await pumpDashboard(tester);

      await selectAll(tester);
      await tapKey(tester, DashboardKeys.bulkMove);
      expectVisible(LibraryKeys.moveDestinationSheet);
      await tapKey(tester, LibraryKeys.moveDestination('Tax'));
      await tapKey(tester, LibraryKeys.moveDestinationConfirm);

      expect(store.files.keys, containsAll(['Tax/One.pdf', 'Tax/Two.pdf']));
      expectNotVisible(DashboardKeys.selectionToolbar);
      expect(find.byKey(DashboardKeys.documentTile('One.pdf')), findsNothing);
    });

    testWidgets('a collision stays selected, names Move, and retries', (
      tester,
    ) async {
      seed('One.pdf', 1);
      seed('Two.pdf', 2);
      store
        ..folderPaths.add('Tax')
        ..files['Tax/Two.pdf'] = 'other';
      await pumpDashboard(tester);

      await selectAll(tester);
      await tapKey(tester, DashboardKeys.bulkMove);
      await tapKey(tester, LibraryKeys.moveDestination('Tax'));
      await tapKey(tester, LibraryKeys.moveDestinationConfirm);

      expectVisible(DashboardKeys.bulkPartialFailure);
      expect(find.textContaining('could not be moved'), findsOneWidget);
      expect(find.textContaining('already in this folder'), findsOneWidget);
      expect(cubit.state.selectedDocumentIds, [const DocumentId('Two.pdf')]);

      store.files.remove('Tax/Two.pdf');
      await tester.tap(find.text('Try again'));
      await settleComponent(tester);

      expect(store.files['Tax/Two.pdf'], 'pdf');
      expectNotVisible(DashboardKeys.selectionToolbar);
    });

    testWidgets('inside a folder, selected documents move to Root', (
      tester,
    ) async {
      seed('Tax/Receipt.pdf', 1);
      await pumpDashboard(tester);
      await cubit.openFolder('Tax');
      await settleComponent(tester);

      await selectAll(tester);
      await tapKey(tester, DashboardKeys.bulkMove);
      await tapKey(tester, LibraryKeys.moveDestinationRoot);
      await tapKey(tester, LibraryKeys.moveDestinationConfirm);

      expect(store.files.keys, contains('Receipt.pdf'));
      expect(
        documents.documents[const DocumentId('Tax/Receipt.pdf')]!.relativePath,
        'Receipt.pdf',
      );
    });

    testWidgets('a folder moves into a sibling from its menu', (tester) async {
      seed('Tax/Receipt.pdf', 1);
      store.folderPaths.add('Archive');
      await pumpDashboard(tester);

      await openFolderMenu(tester, 'Tax');
      // The folder itself is never a destination.
      final self = tester.widget<ListTile>(
        find.byKey(LibraryKeys.moveDestination('Tax')),
      );
      expect(self.enabled, isFalse);
      await tapKey(tester, LibraryKeys.moveDestination('Archive'));
      await tapKey(tester, LibraryKeys.moveDestinationConfirm);

      expect(store.files.keys, contains('Archive/Tax/Receipt.pdf'));
      expect(find.text('Moved Tax to Archive'), findsOneWidget);
      expect(find.byKey(DashboardKeys.folderTile('Tax')), findsNothing);
    });

    testWidgets('a nested folder moves to Root', (tester) async {
      seed('Archive/Tax/Receipt.pdf', 1);
      await pumpDashboard(tester);
      await cubit.openFolder('Archive');
      await settleComponent(tester);

      await openFolderMenu(tester, 'Tax');
      await tapKey(tester, LibraryKeys.moveDestinationRoot);
      await tapKey(tester, LibraryKeys.moveDestinationConfirm);

      expect(store.files.keys, contains('Tax/Receipt.pdf'));
      expect(store.folderPaths, isNot(contains('Archive/Tax')));
    });

    testWidgets('a store failure is reported on the folder move key', (
      tester,
    ) async {
      seed('Tax/Receipt.pdf', 1);
      store
        ..folderPaths.add('Archive')
        ..failures['moveFolder'] = const Failure.storage();
      await pumpDashboard(tester);

      await openFolderMenu(tester, 'Tax');
      await tapKey(tester, LibraryKeys.moveDestination('Archive'));
      await tapKey(tester, LibraryKeys.moveDestinationConfirm);

      expectVisible(DashboardKeys.folderMoveFailure);
      expect(store.files.keys, contains('Tax/Receipt.pdf'));
    });
  });

  testWidgets(
    'a thumbnail cached on an earlier launch shows with no loader or PDF read',
    (tester) async {
      final document = seed('Tax/Receipt.pdf', 3);
      seed('Invoice.pdf', 4);
      final directory = Directory.systemTemp.createTempSync('dash_thumbs_');
      addTearDown(() => directory.deleteSync(recursive: true));
      final cache = DerivedThumbnailCache(
        cacheDirectory: directory,
        // A real (1×1) PNG, so the cached file decodes: a fallback-only
        // thumbnail must not be able to pass this test.
        render: (_, {required pageNumber, required width, password}) async =>
            Result<Uint8List>.success(_onePixelPng),
      );
      // The previous launch rendered and cached both previews.
      await tester.runAsync(() async {
        for (final indexed in documents.documents.values) {
          await cache.thumbnailFor(indexed, filePath: '/unused.pdf');
        }
      });
      final resolver = _CountingResolver();
      final load = LoadDocumentPageThumbnail(cache, resolver);

      await pumpDashboard(
        tester,
        thumbnails: DocumentThumbnailSource(load: load.call, peek: load.peek),
      );

      final thumbnail = find.byKey(
        LibraryKeys.documentThumbnail(document.id.value),
      );
      expect(thumbnail, findsWidgets);
      expect(
        find.byKey(LibraryKeys.documentThumbnailLoading(document.id.value)),
        findsNothing,
      );
      expect(resolver.calls, 0);

      // Let the cached file decode; a broken image would switch to the
      // placeholder icon here.
      for (var frame = 0; frame < 10; frame++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(
        find.descendant(of: thumbnail, matching: find.byType(Image)),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: thumbnail,
          matching: find.byIcon(Icons.picture_as_pdf_outlined),
        ),
        findsNothing,
      );
    },
  );
}

class _CountingResolver implements DocumentFileResolver {
  int calls = 0;

  @override
  Future<Result<String>> pathFor(Document document) async {
    calls++;
    return const Result<String>.failure(Failure.notFound());
  }

  @override
  Future<Result<void>> release(Document document) async =>
      const Result<void>.success(null);
}

/// A valid 1×1 transparent PNG.
final _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);
