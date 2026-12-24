/// The 60-30-10 rule on every major library screen: outside selection mode a
/// screen shows at most one filled control in the accent colour.
///
/// Counts `FilledButton`s and `FloatingActionButton`s whose background, as it
/// actually resolves for the button's current state, is the theme's accent.
/// Resolution goes widget style, then component theme, then the button's own
/// defaults, so a `FilledButton.tonal` or a restyled button is judged by what
/// it paints rather than by its type.
library;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/contracts/models/trash.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_queries.dart';
import 'package:doc_scanly/features/document_library/application/usecases/folder_usecases.dart';
import 'package:doc_scanly/features/document_library/application/usecases/trash_usecases.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_state.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/document_detail_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/document_detail_state.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/document_list_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/document_list_state.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/folder_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/folder_state.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/trash_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/trash_state.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/dashboard_screen.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/document_detail_screen.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/document_list_screen.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/folder_detail_screen.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/folder_list_screen.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/trash_screen.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Document _document(int index) => Document(
  id: DocumentId('accent-$index'),
  title: 'Invoice $index',
  createdAt: DateTime.utc(2026, 3, 14),
  updatedAt: DateTime.utc(2026, 3, 14),
  pageCount: 2,
  sizeInBytes: 184_320,
  libraryPath: LibraryPath.parse('$index.pdf'),
);

Folder _folder(int index) => Folder(
  id: FolderId('f$index'),
  name: 'Receipts $index',
  createdAt: DateTime.utc(2026),
  documentCount: index,
);

final _documents = FakeDocumentRepository();
final _folders = FakeFolderRepository();
final _pages = FakePageRepository();
final _clock = FixedClock(DateTime.utc(2026, 3, 14));

PurgeDocument _purge() => PurgeDocument(
  _documents,
  _pages,
  InMemoryPublicFileStore(),
  FakeDocumentFileStore(),
  InMemorySecureStore(),
);

/// How many accent-filled buttons and FABs are on screen.
int _accentFilledControls(WidgetTester tester, Color accent) {
  var count = 0;
  for (final element
      in find
          .byWidgetPredicate(
            (widget) =>
                widget is FilledButton || widget is FloatingActionButton,
          )
          .evaluate()) {
    final widget = element.widget;
    final theme = Theme.of(element);
    Color? background;
    if (widget is FilledButton) {
      final states = <WidgetState>{if (!widget.enabled) WidgetState.disabled};
      background =
          widget.style?.backgroundColor?.resolve(states) ??
          theme.filledButtonTheme.style?.backgroundColor?.resolve(states) ??
          widget.defaultStyleOf(element).backgroundColor?.resolve(states);
    } else if (widget is FloatingActionButton) {
      background =
          widget.backgroundColor ??
          theme.floatingActionButtonTheme.backgroundColor ??
          theme.colorScheme.primaryContainer;
    }
    if (background == accent) count++;
  }
  return count;
}

void main() {
  final theme = AppTheme.light;
  final accent = theme.extension<AppTokens>()!.accent;

  Future<void> pump(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: theme, home: screen));
    await tester.pump();
    await tester.pump();
  }

  void expectAtMostOneAccent(WidgetTester tester) {
    expect(
      _accentFilledControls(tester, accent),
      lessThanOrEqualTo(1),
      reason: 'a screen offers at most one filled accent control',
    );
  }

  group('dashboard', () {
    Widget dashboard(DashboardState state) {
      final cubit = _SeededDashboardCubit(state);
      addTearDown(cubit.close);
      return BlocProvider<DashboardCubit>.value(
        value: cubit,
        child: DashboardScreen(
          actions: DashboardActions(
            onOpenDocument: (_) {},
            onCreateFolder: (_) {},
            onImportPdf: () {},
          ),
        ),
      );
    }

    final ready = const DashboardState.initial().copyWith(
      status: DashboardStatus.ready,
      folders: const [DashboardFolder(name: 'Invoices', documentCount: 2)],
      documents: [_document(1), _document(2)],
      recents: [_document(1)],
    );

    for (final (name, state) in [
      ('ready', ready),
      (
        'empty',
        const DashboardState.initial().copyWith(status: DashboardStatus.ready),
      ),
      (
        'error',
        const DashboardState.initial().copyWith(
          status: DashboardStatus.failure,
          failure: const Failure.storage(),
        ),
      ),
    ]) {
      testWidgets('$name shows at most one accent action', (tester) async {
        await pump(tester, dashboard(state));
        expectAtMostOneAccent(tester);
      });
    }
  });

  group('folder list', () {
    Widget folders(FolderState state) {
      final cubit = _SeededFolderCubit(state);
      addTearDown(cubit.close);
      return BlocProvider<FolderCubit>.value(
        value: cubit,
        child: FolderListScreen(onOpenFolder: (_) {}),
      );
    }

    for (final (name, state) in [
      (
        'ready',
        const FolderState.initial().copyWith(
          status: LoadStatus.ready,
          folders: [_folder(1), _folder(2)],
        ),
      ),
      ('empty', const FolderState.initial().copyWith(status: LoadStatus.empty)),
      (
        'error',
        const FolderState.initial().copyWith(
          status: LoadStatus.failure,
          failure: const Failure.storage(),
        ),
      ),
    ]) {
      testWidgets('$name shows at most one accent action', (tester) async {
        await pump(tester, folders(state));
        expectAtMostOneAccent(tester);
      });
    }

    testWidgets('the empty list keeps exactly one way to create a folder', (
      tester,
    ) async {
      await pump(
        tester,
        folders(const FolderState.initial().copyWith(status: LoadStatus.empty)),
      );
      expect(_accentFilledControls(tester, accent), 1);
    });
  });

  group('document list and folder detail', () {
    Widget list(DocumentListState state, {bool inFolder = false}) {
      final cubit = _SeededListCubit(state);
      addTearDown(cubit.close);
      return BlocProvider<DocumentListCubit>.value(
        value: cubit,
        child: inFolder
            ? FolderDetailScreen(folderName: 'Receipts', onOpenDocument: (_) {})
            : DocumentListScreen(
                title: 'Documents',
                onOpenDocument: (_) {},
                onScan: () {},
              ),
      );
    }

    for (final inFolder in [false, true]) {
      final screen = inFolder ? 'folder detail' : 'document list';
      for (final (name, state) in [
        (
          'ready',
          const DocumentListState.initial().copyWith(
            status: LoadStatus.ready,
            documents: [_document(1), _document(2)],
          ),
        ),
        (
          'empty',
          const DocumentListState.initial().copyWith(status: LoadStatus.empty),
        ),
        (
          'error',
          const DocumentListState.initial().copyWith(
            status: LoadStatus.failure,
            failure: const Failure.storage(),
          ),
        ),
      ]) {
        testWidgets('$screen $name shows at most one accent action', (
          tester,
        ) async {
          await pump(tester, list(state, inFolder: inFolder));
          expectAtMostOneAccent(tester);
        });
      }
    }
  });

  testWidgets('an empty list offers its scan action as the one accent', (
    tester,
  ) async {
    final cubit = _SeededListCubit(
      const DocumentListState.initial().copyWith(status: LoadStatus.empty),
    );
    addTearDown(cubit.close);
    await pump(
      tester,
      BlocProvider<DocumentListCubit>.value(
        value: cubit,
        child: DocumentListScreen(
          title: 'Documents',
          onOpenDocument: (_) {},
          onScan: () {},
        ),
      ),
    );
    // Proves the counter resolves a FilledButton, not only a FAB.
    expect(_accentFilledControls(tester, accent), 1);
  });

  group('document detail', () {
    Widget detail(DocumentDetailState state) {
      final cubit = _SeededDetailCubit(state);
      addTearDown(cubit.close);
      return BlocProvider<DocumentDetailCubit>.value(
        value: cubit,
        child: DocumentDetailScreen(onClose: () {}),
      );
    }

    for (final (name, state) in [
      (
        'ready',
        const DocumentDetailState.initial().copyWith(
          status: LoadStatus.ready,
          document: _document(1),
        ),
      ),
      (
        'error',
        const DocumentDetailState.initial().copyWith(
          status: LoadStatus.failure,
          failure: const Failure.storage(),
        ),
      ),
    ]) {
      testWidgets('$name shows at most one accent action', (tester) async {
        await pump(tester, detail(state));
        expectAtMostOneAccent(tester);
      });
    }
  });

  group('trash', () {
    Widget trash(TrashState state) {
      final cubit = _SeededTrashCubit(state);
      addTearDown(cubit.close);
      return BlocProvider<TrashCubit>.value(
        value: cubit,
        child: const TrashScreen(),
      );
    }

    final deletedAt = DateTime.utc(2026, 8, 3);
    for (final (name, state) in [
      (
        'ready',
        TrashState(
          status: TrashStatus.ready,
          entries: [
            TrashEntry(
              id: const TrashId('trash-document'),
              kind: TrashEntryKind.document,
              displayName: 'Receipt',
              originalRelativePath: 'Receipt.pdf',
              deletedAt: deletedAt,
              expiresAt: TrashEntry.expiryFor(deletedAt),
              inventory: const TrashInventory(
                documentCount: 1,
                sizeInBytes: 1024,
              ),
            ),
          ],
        ),
      ),
      ('empty', const TrashState(status: TrashStatus.ready)),
      (
        'error',
        const TrashState(
          status: TrashStatus.failure,
          failure: Failure.storage(),
        ),
      ),
    ]) {
      testWidgets('$name shows at most one accent action', (tester) async {
        await pump(tester, trash(state));
        expectAtMostOneAccent(tester);
      });
    }
  });
}

class _SeededDashboardCubit extends DashboardCubit {
  _SeededDashboardCubit(this._seeded)
    : super(store: InMemoryPublicFileStore(), index: FakeDocumentRepository());

  final DashboardState _seeded;

  @override
  DashboardState get state => _seeded;

  @override
  Future<void> load() async {}
}

class _SeededFolderCubit extends FolderCubit {
  _SeededFolderCubit(this._seeded)
    : super(
        LoadFolders(_folders),
        CreateFolder(_folders, _clock, SequentialIdGenerator()),
        RenameFolder(_folders),
        DeleteFolder(
          _folders,
          _documents,
          MoveDocument(_documents, _clock),
          _purge(),
        ),
      );

  final FolderState _seeded;

  @override
  FolderState get state => _seeded;

  @override
  Future<void> load() async {}
}

class _SeededListCubit extends DocumentListCubit {
  _SeededListCubit(this._seeded)
    : super(
        LoadDocuments(_documents),
        ToggleFavourite(_documents, _clock),
        ArchiveDocument(_documents, _clock),
        RestoreDocument(_documents, _clock),
      );

  final DocumentListState _seeded;

  @override
  DocumentListState get state => _seeded;

  @override
  Future<void> load() async {}

  @override
  Future<void> loadMore() async {}
}

class _SeededDetailCubit extends DocumentDetailCubit {
  _SeededDetailCubit(this._seeded)
    : super(
        const DocumentId('accent-1'),
        LoadDocumentDetail(_documents),
        RenameDocument(_documents, _clock, InMemoryPublicFileStore()),
        MoveDocument(_documents, _clock),
        ToggleFavourite(_documents, _clock),
        ArchiveDocument(_documents, _clock),
        RestoreDocument(_documents, _clock),
        DuplicateDocument(
          _documents,
          _pages,
          InMemoryPublicFileStore(),
          _clock,
          SequentialIdGenerator(),
        ),
        _purge(),
      );

  final DocumentDetailState _seeded;

  @override
  DocumentDetailState get state => _seeded;

  @override
  Future<void> load() async {}
}

class _SeededTrashCubit extends TrashCubit {
  _SeededTrashCubit(this._seeded)
    : super(
        loadTrash: LoadTrash(FakeTrashRepository()),
        restoreTrash: RestoreTrashEntry(
          FakeTrashRepository(),
          FakeDocumentRepository(),
          FakeFolderRepository(),
          InMemoryPublicFileStore(),
        ),
        purgeTrash: PurgeTrashEntry(
          FakeTrashRepository(),
          FakeFolderRepository(),
          InMemoryPublicFileStore(),
          _purge(),
          FakeDocumentRepository(),
        ),
        emptyTrash: EmptyTrash(
          FakeTrashRepository(),
          PurgeTrashEntry(
            FakeTrashRepository(),
            FakeFolderRepository(),
            InMemoryPublicFileStore(),
            _purge(),
            FakeDocumentRepository(),
          ),
        ),
      );

  final TrashState _seeded;

  @override
  TrashState get state => _seeded;

  @override
  Future<void> load() async {}
}
