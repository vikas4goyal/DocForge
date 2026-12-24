import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_library/application/usecases/bulk_document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_queries.dart';
import 'package:doc_scanly/features/document_library/application/usecases/library_folder_usecases.dart';
import 'package:doc_scanly/features/document_library/domain/folder_move_rules.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  late InMemoryPublicFileStore store;
  late FakeDocumentRepository documents;
  late FakeFolderRepository folders;
  late Document first;
  late Document second;

  setUp(() {
    store = InMemoryPublicFileStore()..folderPaths.addAll(['Tax', 'Archive']);
    documents = FakeDocumentRepository();
    folders = FakeFolderRepository();
    first = _document('first', 'First.pdf');
    second = _document('second', 'Second.pdf');
    for (final document in [first, second]) {
      store.files[document.relativePath] = 'pdf';
      documents.documents[document.id] = document;
    }
  });

  DashboardCubit build({BulkMoveDocuments? bulkMove}) {
    final move = MoveDocument(
      documents,
      FixedClock(DateTime.utc(2026, 5)),
      store,
      folders,
    );
    return DashboardCubit(
      store: store,
      index: documents,
      bulkMoveDocuments: bulkMove ?? BulkMoveDocuments(move.toFolder),
      moveLibraryFolder: MoveLibraryFolder(store, folders, documents),
      renameLibraryFolder: RenameLibraryFolder(store, folders, documents),
      loadMoveDestinations: LoadMoveDestinations(store),
    );
  }

  blocTest<DashboardCubit, DashboardState>(
    'bulk move files every selected document and leaves selection',
    build: build,
    act: (cubit) async {
      await cubit.load();
      cubit.enterSelection();
      cubit.selectAll();
      await cubit.moveSelected(const ['Tax']);
    },
    verify: (cubit) {
      expect(cubit.state.documents, isEmpty);
      expect(cubit.state.selectionMode, isFalse);
      expect(cubit.state.bulkStatus, DashboardBulkStatus.idle);
      expect(
        cubit.state.folders.singleWhere((f) => f.name == 'Tax').documentCount,
        2,
      );
      expect(
        store.files.keys,
        containsAll(['Tax/First.pdf', 'Tax/Second.pdf']),
      );
    },
  );

  blocTest<DashboardCubit, DashboardState>(
    'a collision keeps that document selected and retry reuses the folder',
    build: build,
    setUp: () => store.files['Tax/Second.pdf'] = 'other',
    act: (cubit) async {
      await cubit.load();
      cubit.enterSelection();
      cubit.selectAll();
      await cubit.moveSelected(const ['Tax']);

      expect(cubit.state.bulkStatus, DashboardBulkStatus.partialFailure);
      expect(cubit.state.bulkAction, DashboardBulkAction.move);
      expect(cubit.state.selectedDocumentIds, [second.id]);
      expect(
        (cubit.state.bulkOutcome!.failed.single.failure as ValidationFailure)
            .issue,
        ValidationIssue.duplicateDocumentName,
      );
      expect(store.files['Tax/Second.pdf'], 'other');

      store.files.remove('Tax/Second.pdf');
      await cubit.retrySelected();
    },
    verify: (cubit) {
      expect(cubit.state.bulkStatus, DashboardBulkStatus.idle);
      expect(cubit.state.selectionMode, isFalse);
      expect(store.files['Tax/Second.pdf'], 'pdf');
    },
  );

  test(
    'a failed index read after a partial move keeps Try again usable',
    () async {
      store.files['Tax/Second.pdf'] = 'other';
      final move = MoveDocument(
        documents,
        FixedClock(DateTime.utc(2026, 5)),
        store,
        folders,
      );
      final cubit = build(
        bulkMove: BulkMoveDocuments((id, destination) async {
          final moved = await move.toFolder(id, destination);
          // The refresh that follows the bulk move cannot read the index.
          if (id == second.id) documents.failure = const Failure.storage();
          return moved;
        }),
      );
      await cubit.load();
      cubit
        ..enterSelection()
        ..selectAll();

      await cubit.moveSelected(const ['Tax']);

      expect(cubit.state.bulkStatus, DashboardBulkStatus.partialFailure);
      expect(cubit.state.selectionMode, isTrue);
      expect(cubit.state.selectedDocumentIds, [second.id]);

      documents.failure = null;
      store.files.remove('Tax/Second.pdf');
      await cubit.retrySelected();

      expect(cubit.state.bulkStatus, DashboardBulkStatus.idle);
      expect(store.files['Tax/Second.pdf'], 'pdf');
      await cubit.close();
    },
  );

  test('a selection cancelled during the refresh is not restored', () async {
    store.files['Tax/Second.pdf'] = 'other';
    late DashboardCubit cubit;
    final move = MoveDocument(
      documents,
      FixedClock(DateTime.utc(2026, 5)),
      store,
      folders,
    );
    cubit = build(
      bulkMove: BulkMoveDocuments((id, destination) async {
        final moved = await move.toFolder(id, destination);
        if (id == second.id) {
          // Cancel lands while the refresh is reading the index.
          documents.gate = Completer<void>();
          unawaited(
            Future<void>.delayed(Duration.zero, () {
              cubit.cancelSelection();
              documents.gate!.complete();
            }),
          );
        }
        return moved;
      }),
    );
    await cubit.load();
    cubit
      ..enterSelection()
      ..selectAll();

    await cubit.moveSelected(const ['Tax']);

    expect(cubit.state.selectionMode, isFalse);
    expect(cubit.state.selectedDocumentIds, isEmpty);
    await cubit.close();
  });

  test(
    'a document hidden by a search during the refresh is not reselected',
    () async {
      store.files['Tax/Second.pdf'] = 'other';
      late DashboardCubit cubit;
      final move = MoveDocument(
        documents,
        FixedClock(DateTime.utc(2026, 5)),
        store,
        folders,
      );
      cubit = build(
        bulkMove: BulkMoveDocuments((id, destination) async {
          final moved = await move.toFolder(id, destination);
          if (id == second.id) {
            // A search that hides it finishes while the refresh is still
            // reading the index.
            final refresh = documents.gate = Completer<void>();
            unawaited(
              Future<void>.delayed(Duration.zero, () async {
                documents.gate = null;
                await cubit.search('First');
                refresh.complete();
              }),
            );
          }
          return moved;
        }),
      );
      await cubit.load();
      cubit
        ..enterSelection()
        ..selectAll();

      await cubit.moveSelected(const ['Tax']);

      await pumpEventQueue();

      expect(
        cubit.state.documents.map((d) => d.id),
        isNot(contains(second.id)),
      );
      expect(cubit.state.selectedDocumentIds, isNot(contains(second.id)));
      await cubit.close();
    },
  );

  test('a repeated move submit is ignored while one is working', () async {
    final gate = Completer<Result<Document>>();
    var calls = 0;
    final cubit = build(
      bulkMove: BulkMoveDocuments((id, folders) {
        calls++;
        return gate.future;
      }),
    );
    await cubit.load();
    cubit.enterSelection(first.id);

    final pending = cubit.moveSelected(const ['Tax']);
    await cubit.moveSelected(const ['Archive']);
    expect(cubit.state.isBulkWorking, isTrue);
    gate.complete(Result<Document>.success(first));
    await pending;

    expect(calls, 1);
    await cubit.close();
  });

  test(
    'selection destinations disable only the shared current folder',
    () async {
      final cubit = build();
      await cubit.load();
      cubit.selectAll();

      final destinations =
          (await cubit.loadSelectionMoveDestinations()).valueOrNull!;

      expect(destinations.first.refusal, FolderMoveRefusal.alreadyThere);
      expect(destinations.skip(1).every((d) => d.isEligible), isTrue);
      await cubit.close();
    },
  );

  group('folder move', () {
    test('moves the folder, reloads, and re-paths its documents', () async {
      final filed = _document('filed', 'Tax/Receipt.pdf');
      store.files[filed.relativePath] = 'pdf';
      documents.documents[filed.id] = filed;
      final cubit = build();
      await cubit.load();

      final result = await cubit.moveFolderPath(
        const ['Tax'],
        const ['Archive'],
      );

      expect(result.valueOrNull, ['Archive', 'Tax']);
      expect(cubit.state.folders.map((f) => f.name), ['Archive']);
      expect(
        documents.documents[filed.id]!.relativePath,
        'Archive/Tax/Receipt.pdf',
      );
      await cubit.close();
    });

    test(
      'a failed move reloads so the view shows the repaired index',
      () async {
        final cubit = build();
        await cubit.load();
        // Something outside the dashboard changed the tree meanwhile; only a
        // reload would show it.
        store.folderPaths.add('Inbox');
        store.failures['moveFolder'] = const Failure.storage();

        final result = await cubit.moveFolderPath(
          const ['Tax'],
          const ['Archive'],
        );

        expect(result.failureOrNull, isA<StorageFailure>());
        expect(cubit.state.folders.map((f) => f.name), contains('Inbox'));
        await cubit.close();
      },
    );

    test(
      'a failed rename reloads so the view shows the repaired index',
      () async {
        final cubit = build();
        await cubit.load();
        store.folderPaths.add('Inbox');
        store.failures['renameFolder'] = const Failure.storage();

        final result = await cubit.renameFolderPath(const ['Tax'], 'Taxes');

        expect(result.failureOrNull, isA<StorageFailure>());
        expect(cubit.state.folders.map((f) => f.name), contains('Inbox'));
        await cubit.close();
      },
    );

    test('renaming an ancestor of the open folder from search keeps that '
        'folder open', () async {
      store.folderPaths.add('Tax/2026');
      final cubit = build();
      await cubit.openPath(const ['Tax', '2026']);
      await cubit.search('tax');

      final result = await cubit.renameFolderPath(const ['Tax'], ' Records ');

      expect(result.isSuccess, isTrue);
      expect(cubit.state.path, ['Records', '2026']);
      // The search stays on screen, now without the old name in it.
      expect(cubit.state.query, 'tax');
      expect(cubit.state.folders, isEmpty);

      await cubit.clearSearch();

      expect(cubit.state.status, DashboardStatus.ready);
      expect(cubit.state.path, ['Records', '2026']);
      await cubit.close();
    });

    test('renaming the open folder itself from search follows it', () async {
      final cubit = build();
      await cubit.openPath(const ['Tax']);
      await cubit.search('tax');

      await cubit.renameFolderPath(const ['Tax'], 'Records');
      await cubit.clearSearch();

      expect(cubit.state.status, DashboardStatus.ready);
      expect(cubit.state.path, ['Records']);
      await cubit.close();
    });

    test('renaming a folder from search leaves an open folder that only '
        'shares its name alone', () async {
      store.folderPaths.add('Archive/Tax');
      final cubit = build();
      await cubit.openPath(const ['Archive', 'Tax']);
      await cubit.search('tax');

      await cubit.renameFolderPath(const ['Tax'], 'Records');

      expect(cubit.state.path, ['Archive', 'Tax']);
      await cubit.close();
    });

    test('renaming a folder from search leaves an open sibling whose name '
        'starts the same way alone', () async {
      store.folderPaths.add('Tax return');
      final cubit = build();
      await cubit.openPath(const ['Tax return']);
      await cubit.search('tax');

      await cubit.renameFolderPath(const ['Tax'], 'Records');

      expect(cubit.state.path, ['Tax return']);
      await cubit.close();
    });

    test('a refused rename from search leaves the open folder as it '
        'was', () async {
      store.folderPaths.add('Tax/2026');
      final cubit = build();
      await cubit.openPath(const ['Tax', '2026']);
      await cubit.search('tax');

      final result = await cubit.renameFolderPath(const ['Tax'], '  ');

      expect(result.failureOrNull, isA<ValidationFailure>());
      expect(cubit.state.path, ['Tax', '2026']);
      await cubit.close();
    });

    test('a cycle is refused and disabled in the picker', () async {
      store.folderPaths.add('Tax/2026');
      final cubit = build();
      await cubit.load();

      final destinations = (await cubit.loadFolderMoveDestinations(const [
        'Tax',
      ])).valueOrNull!;
      final refused = await cubit.moveFolderPath(
        const ['Tax'],
        const ['Tax', '2026'],
      );

      expect(
        destinations.singleWhere((d) => d.displayPath == 'Tax/2026').refusal,
        FolderMoveRefusal.intoItself,
      );
      expect(
        (refused.failureOrNull! as ValidationFailure).issue,
        ValidationIssue.folderMoveIntoItself,
      );
      expect(store.folderPaths, contains('Tax/2026'));
      await cubit.close();
    });

    test('without the use case wired, reports unexpected', () async {
      final cubit = DashboardCubit(store: store, index: documents);

      expect(
        (await cubit.moveFolderPath(const ['Tax'], const [])).failureOrNull,
        isA<UnexpectedFailure>(),
      );
      expect(
        (await cubit.loadFolderMoveDestinations(const ['Tax'])).failureOrNull,
        isA<UnexpectedFailure>(),
      );
      await cubit.close();
    });
  });
}

Document _document(String id, String relativePath) => Document(
  id: DocumentId(id),
  title: LibraryPath.parse(relativePath).baseName,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  pageCount: 1,
  sizeInBytes: 1024,
  libraryPath: LibraryPath.parse(relativePath),
);
