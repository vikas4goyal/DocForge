/// The Cubit driving the dashboard.
///
/// Reads the library folder through the store and the index through the
/// repository, and holds neither: path arithmetic lives in [LibraryPath] and
/// the folder rules in the use cases.
library;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/contracts/models/trash.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:doc_scanly/features/document_library/application/usecases/bulk_document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_queries.dart';
import 'package:doc_scanly/features/document_library/application/usecases/library_display_density_usecases.dart';
import 'package:doc_scanly/features/document_library/application/usecases/library_folder_usecases.dart';
import 'package:doc_scanly/features/document_library/application/usecases/trash_usecases.dart';
import 'package:doc_scanly/features/document_library/domain/bulk_document_action.dart';
import 'package:doc_scanly/features/document_library/domain/library_display_density.dart';
import 'package:doc_scanly/features/document_library/domain/move_destination.dart';
import 'package:doc_scanly/features/document_library/domain/repositories/library_repositories.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_state.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Drives the dashboard.
class DashboardCubit extends Cubit<DashboardState> {
  /// Creates the Cubit over the library folder and its index.
  DashboardCubit({
    required this.store,
    required this.index,
    this.inspectTrashCandidate,
    this.moveFolderTreeToTrash,
    this.restoreTrashEntry,
    this.renameLibraryFolder,
    this.loadTrash,
    this.bulkArchiveDocuments,
    this.bulkTrashDocuments,
    this.loadDisplayDensity,
    this.saveDisplayDensity,
    this.bulkMoveDocuments,
    this.moveLibraryFolder,
    this.loadMoveDestinations,
  }) : super(const DashboardState.initial());

  /// The library folder being browsed.
  final PublicFileStore store;

  /// The index supplying each file's metadata.
  ///
  /// Named for what it is rather than for what it holds: the folder is the
  /// source of truth, and this describes what is in it.
  final DocumentRepository index;

  /// Measures a candidate, when recoverable deletion is enabled.
  final InspectTrashCandidate? inspectTrashCandidate;

  /// Moves a folder tree, when recoverable deletion is enabled.
  final MoveFolderTreeToTrash? moveFolderTreeToTrash;

  /// Restores a just-moved entry for Undo.
  final RestoreTrashEntry? restoreTrashEntry;

  /// Renames a real child folder.
  final RenameLibraryFolder? renameLibraryFolder;

  /// Loads the root Collections count.
  final LoadTrash? loadTrash;

  /// Archives selected documents with per-item outcomes.
  final BulkArchiveDocuments? bulkArchiveDocuments;

  /// Moves selected documents to recoverable Trash with per-item outcomes.
  final BulkTrashDocuments? bulkTrashDocuments;

  /// Moves selected documents to one reviewed destination.
  final BulkMoveDocuments? bulkMoveDocuments;

  /// Moves a folder subtree beneath another folder.
  final MoveLibraryFolder? moveLibraryFolder;

  /// Lists move destinations with their eligibility.
  final LoadMoveDestinations? loadMoveDestinations;

  /// Loads the persisted Large/Small grid preference.
  final LoadLibraryDisplayDensity? loadDisplayDensity;

  /// Persists a changed Large/Small grid preference.
  final SaveLibraryDisplayDensity? saveDisplayDensity;

  bool _didLoadDisplayDensity = false;

  /// Changes grid density without disturbing selection, search, or ordering.
  Future<void> setDisplayDensity(LibraryDisplayDensity density) async {
    if (state.displayDensity == density) return;
    final previous = state.displayDensity;
    emit(state.copyWith(displayDensity: density));
    final save = saveDisplayDensity;
    if (save == null) return;
    final result = await save(density);
    if (isClosed || result.isSuccess) return;
    emit(state.copyWith(displayDensity: previous));
  }

  /// Enters selection mode, optionally selecting [documentId].
  void enterSelection([DocumentId? documentId]) {
    if (state.isBulkWorking) return;
    emit(
      state.copyWith(
        selectionMode: true,
        selectedDocumentIds: documentId == null ? const [] : [documentId],
        bulkStatus: DashboardBulkStatus.idle,
      ),
    );
  }

  /// Toggles [documentId] while retaining current visible-list order.
  void toggleSelection(DocumentId documentId) {
    if (state.isBulkWorking) return;
    final selected = state.selectedDocumentIds.contains(documentId);
    final ids = selected
        ? [
            for (final id in state.selectedDocumentIds)
              if (id != documentId) id,
          ]
        : [
            for (final document in state.documents)
              if (state.selectedDocumentIds.contains(document.id) ||
                  document.id == documentId)
                document.id,
          ];
    emit(state.copyWith(selectionMode: true, selectedDocumentIds: ids));
  }

  /// Selects every currently visible eligible document.
  void selectAll() {
    if (state.isBulkWorking) return;
    emit(
      state.copyWith(
        selectionMode: true,
        selectedDocumentIds: [
          for (final document in state.documents) document.id,
        ],
      ),
    );
  }

  /// Leaves selection mode without mutating a document.
  void cancelSelection() {
    if (state.isBulkWorking) return;
    _selectionResets++;
    emit(
      state.copyWith(
        selectionMode: false,
        selectedDocumentIds: const [],
        bulkStatus: DashboardBulkStatus.idle,
      ),
    );
  }

  /// Archives selected documents once.
  Future<void> archiveSelected() async {
    final useCase = bulkArchiveDocuments;
    if (useCase == null || state.isBulkWorking || state.selectedCount == 0) {
      return;
    }
    await _runBulk(
      DashboardBulkAction.archive,
      () =>
          useCase(BulkDocumentRequest(documentIds: state.selectedDocumentIds)),
    );
  }

  /// Retries only the documents retained after a partial failure.
  Future<void> retrySelected() async {
    switch (state.bulkAction) {
      case DashboardBulkAction.archive:
        await archiveSelected();
      case DashboardBulkAction.trash:
        await trashSelected(confirmed: true);
      case DashboardBulkAction.move:
        final destination = state.bulkMoveDestination;
        if (destination != null) await moveSelected(destination);
      case null:
        return;
    }
  }

  /// Loads destinations for moving the current selection.
  ///
  /// A destination holding every selected document is reported ineligible.
  /// Fails with `Failure.unexpected` when moving is not wired.
  Future<Result<List<MoveDestination>>> loadSelectionMoveDestinations() {
    final useCase = loadMoveDestinations;
    if (useCase == null) {
      return Future.value(
        const Result<List<MoveDestination>>.failure(Failure.unexpected()),
      );
    }
    final selected = state.selectedDocumentIds.toSet();
    return useCase.forDocuments([
      for (final document in state.documents)
        if (selected.contains(document.id)) document.libraryPath.folders,
    ]);
  }

  /// Loads destinations for moving the folder at [path].
  ///
  /// Fails with `Failure.unexpected` when moving is not wired.
  Future<Result<List<MoveDestination>>> loadFolderMoveDestinations(
    List<String> path,
  ) {
    final useCase = loadMoveDestinations;
    if (useCase == null) {
      return Future.value(
        const Result<List<MoveDestination>>.failure(Failure.unexpected()),
      );
    }
    return useCase.forFolder(path);
  }

  /// Moves the selected documents into [destination] once.
  ///
  /// [destination] is folder segments from the library root; empty is Root.
  /// Documents that fail stay selected with a retryable summary, exactly as
  /// for Archive and Trash. The open folder and counts are then refreshed.
  Future<void> moveSelected(List<String> destination) async {
    final useCase = bulkMoveDocuments;
    if (useCase == null || state.isBulkWorking || state.selectedCount == 0) {
      return;
    }
    emit(state.copyWith(bulkMoveDestination: destination));
    await _runBulk(
      DashboardBulkAction.move,
      () => useCase(
        BulkDocumentRequest(
          documentIds: state.selectedDocumentIds,
          destinationFolders: destination,
        ),
      ),
    );
    if (isClosed) return;
    await _refreshKeepingOutcome();
  }

  /// Moves the folder at [path] beneath [destinationParent] and reloads.
  ///
  /// Returns the use case's result so the screen can report a refusal or a
  /// failure; `Failure.unexpected` when moving is not wired.
  ///
  /// Reloads after a success and after any failure other than a refusal: a
  /// move that failed part-way has had its index repaired, and the view must
  /// show that repaired state rather than the pre-move one. A refusal touched
  /// nothing, so there is nothing to re-read.
  Future<Result<List<String>>> moveFolderPath(
    List<String> path,
    List<String> destinationParent,
  ) async {
    final useCase = moveLibraryFolder;
    if (useCase == null) {
      return const Result<List<String>>.failure(Failure.unexpected());
    }
    final result = await useCase(path, destinationParent);
    final refused = result.failureOrNull is ValidationFailure;
    if (!refused && !isClosed) await load();
    return result;
  }

  /// Reloads the visible content without dropping a partial-failure summary.
  ///
  /// A move changes folder counts and, when searching, document paths, so the
  /// view is re-read — but the reload's ordinary reset of the bulk outcome
  /// would hide which documents failed and why.
  ///
  /// The failed documents are re-selected from the outcome itself rather than
  /// from what the reload kept: a reload whose index read failed shows no
  /// documents and so keeps no selection, and Try again would then have
  /// nothing to retry.
  ///
  /// Nothing is restored when the user left the folder, searched or cancelled
  /// the selection while the reload ran: those documents may not even be visible
  /// any more, and a later bulk action must never act on hidden documents.
  Future<void> _refreshKeepingOutcome() async {
    final outcome = state.bulkOutcome;
    final status = state.bulkStatus;
    final path = state.path;
    final query = state.query;
    final resets = _selectionResets;
    await load();
    if (isClosed || outcome == null) return;
    if (resets != _selectionResets ||
        query != state.query ||
        !_samePath(path, state.path)) {
      return;
    }
    final failedIds = [for (final item in outcome.failed) item.documentId];
    emit(
      state.copyWith(
        bulkOutcome: outcome,
        bulkStatus: status,
        selectionMode: failedIds.isNotEmpty,
        selectedDocumentIds: failedIds,
      ),
    );
  }

  /// How many times the user cleared the selection or left the folder; lets
  /// a running reload tell whether its selection is still the user's.
  int _selectionResets = 0;

  static bool _samePath(List<String> a, List<String> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((same) => same);

  /// Moves selected documents to Trash after the UI's reviewed confirmation.
  Future<void> trashSelected({required bool confirmed}) async {
    final useCase = bulkTrashDocuments;
    if (useCase == null || state.isBulkWorking || state.selectedCount == 0) {
      return;
    }
    await _runBulk(
      DashboardBulkAction.trash,
      () => useCase(
        BulkDocumentRequest(
          documentIds: state.selectedDocumentIds,
          destructiveActionConfirmed: confirmed,
        ),
      ),
    );
  }

  Future<void> _runBulk(
    DashboardBulkAction action,
    Future<BulkDocumentOutcome> Function() operation,
  ) async {
    emit(
      state.copyWith(
        bulkStatus: DashboardBulkStatus.working,
        bulkAction: action,
      ),
    );
    final outcome = await operation();
    if (isClosed) return;
    final succeeded = outcome.succeeded.toSet();
    final failedIds = [for (final item in outcome.failed) item.documentId];
    emit(
      state.copyWith(
        documents: [
          for (final document in state.documents)
            if (!succeeded.contains(document.id)) document,
        ],
        recents: [
          for (final document in state.recents)
            if (!succeeded.contains(document.id)) document,
        ],
        selectionMode: failedIds.isNotEmpty,
        selectedDocumentIds: failedIds,
        bulkStatus: failedIds.isEmpty
            ? DashboardBulkStatus.idle
            : DashboardBulkStatus.partialFailure,
        bulkOutcome: failedIds.isEmpty ? null : outcome,
        bulkAction: action,
        archiveCount: action == DashboardBulkAction.archive
            ? state.archiveCount + outcome.succeeded.length
            : state.archiveCount,
        trashCount: action == DashboardBulkAction.trash
            ? state.trashCount + outcome.succeeded.length
            : state.trashCount,
      ),
    );
  }

  /// Measures the named child folder for confirmation.
  Future<Result<TrashInventory>> inspectFolder(String name) =>
      inspectFolderPath([...state.path, name]);

  /// Measures a folder at an explicit library-relative [path].
  Future<Result<TrashInventory>> inspectFolderPath(List<String> path) {
    final useCase = inspectTrashCandidate;
    if (useCase == null) {
      return Future.value(
        const Result<TrashInventory>.failure(Failure.unexpected()),
      );
    }
    return useCase(folder: path);
  }

  /// Moves the named child folder to recoverable Trash and reloads.
  Future<Result<TrashEntry>> trashFolder(String name) =>
      trashFolderPath([...state.path, name]);

  /// Moves the folder at [path] into recoverable Trash and reloads.
  Future<Result<TrashEntry>> trashFolderPath(List<String> path) async {
    final useCase = moveFolderTreeToTrash;
    if (useCase == null) {
      return const Result<TrashEntry>.failure(Failure.unexpected());
    }
    final result = await useCase(path);
    if (result.isSuccess) await load();
    return result;
  }

  /// Undoes a just-completed move to Trash.
  Future<Result<String>> undoTrash(TrashId id) async {
    final useCase = restoreTrashEntry;
    if (useCase == null) {
      return const Result<String>.failure(Failure.unexpected());
    }
    final result = await useCase(id);
    if (result.isSuccess) await load();
    return result;
  }

  /// Renames the named child folder and reloads.
  Future<Result<void>> renameFolder(String name, String newName) =>
      renameFolderPath([...state.path, name], newName);

  /// Renames the folder at [path] and reloads its parent.
  Future<Result<void>> renameFolderPath(
    List<String> path,
    String newName,
  ) async {
    final useCase = renameLibraryFolder;
    if (useCase == null) {
      return const Result<void>.failure(Failure.unexpected());
    }
    final result = await useCase(path, newName);
    // A failure other than a refusal may have renamed the directory before it
    // failed; the use case repaired the index, so show that repaired state.
    final refused = result.failureOrNull is ValidationFailure;
    if (!refused && !isClosed) {
      // A folder renamed from the search results is shown again in those
      // results. Loading its parent instead would swap the list for a folder's
      // contents while the search box still showed the query.
      if (state.query.trim().isNotEmpty) {
        // Search reaches the whole library, so the folder renamed can be the
        // one open behind the results, or one above it. The open path follows
        // the rename, or clearing the search would load a folder that is no
        // longer there.
        if (result.isSuccess) {
          emit(
            state.copyWith(
              path: _pathAfterRename(state.path, path, newName.trim()),
            ),
          );
        }
        await search(state.query);
      } else {
        await _loadFolder(path.sublist(0, path.length - 1));
      }
    }
    return result;
  }

  /// [open] as it reads once the folder at [renamed] is called [newName].
  ///
  /// Compared a whole segment at a time: `Tax return` is not inside `Tax`.
  static List<String> _pathAfterRename(
    List<String> open,
    List<String> renamed,
    String newName,
  ) {
    if (open.length < renamed.length) return open;
    for (var depth = 0; depth < renamed.length; depth++) {
      if (open[depth] != renamed[depth]) return open;
    }
    return [
      ...renamed.sublist(0, renamed.length - 1),
      newName,
      ...open.sublist(renamed.length),
    ];
  }

  /// How many recent documents the strip shows.
  ///
  /// Enough to be useful, few enough that it stays a strip rather than a
  /// second document list above the first.
  static const maxRecents = 5;

  /// Loads the folder currently open.
  Future<void> load() async {
    await _loadDisplayDensityOnce();
    if (state.isSearching) {
      await search(state.query);
    } else {
      await _loadFolder(state.path);
    }
  }

  Future<void> _loadDisplayDensityOnce() async {
    if (_didLoadDisplayDensity) return;
    _didLoadDisplayDensity = true;
    final load = loadDisplayDensity;
    if (load == null) return;
    final result = await load();
    if (isClosed) return;
    if (result case Success(:final value)) {
      emit(state.copyWith(displayDensity: value));
    }
  }

  /// Opens the child folder [name] of the folder currently open.
  Future<void> openFolder(String name) => openPath([...state.path, name]);

  /// Opens the folder at [path], relative to the library root.
  ///
  /// Used by the breadcrumb, which can jump several levels at once.
  Future<void> openPath(List<String> path) async {
    _selectionResets++;
    emit(
      state.copyWith(
        query: '',
        selectionMode: false,
        selectedDocumentIds: const [],
        bulkStatus: DashboardBulkStatus.idle,
      ),
    );
    await _loadFolder(path);
  }

  /// Goes up one level, or does nothing at the root.
  Future<void> goUp() async {
    if (state.isAtRoot) return;
    await openPath(state.path.sublist(0, state.path.length - 1));
  }

  /// Counts reads of the library, so only the latest one is shown.
  ///
  /// Reads overlap — closing a route reloads the open folder just as the user
  /// opens another — and a slower earlier one must not put its folder's
  /// contents under the path that replaced it.
  int _reads = 0;

  bool _isStale(int read) => isClosed || read != _reads;

  /// Records a search query and shows what matches.
  ///
  /// A search spans the whole library rather than the open folder: someone who
  /// remembers a document's name rarely remembers which folder it is in, which
  /// is why they are searching.
  Future<void> search(String query) async {
    final read = ++_reads;
    emit(state.copyWith(query: query));

    if (query.trim().isEmpty) {
      await _loadFolder(state.path);
      return;
    }

    final results = await Future.wait([
      index.query(),
      store.listRecursive(const []),
    ]);
    if (_isStale(read)) return;

    final needle = query.trim().toLowerCase();
    final found = results[0] as Result<List<Document>>;
    final walked = results[1] as Result<List<PublicEntry>>;
    if (found case Failed(:final failure)) {
      emit(state.copyWith(status: DashboardStatus.failure, failure: failure));
      return;
    }
    if (walked case Failed(:final failure)) {
      emit(state.copyWith(status: DashboardStatus.failure, failure: failure));
      return;
    }
    final documents = [
      for (final document in found.valueOrNull ?? const <Document>[])
        if (document.isVisibleInLibrary &&
            document.title.toLowerCase().contains(needle))
          document,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final allDocuments = found.valueOrNull ?? const <Document>[];
    final folders = [
      for (final entry in walked.valueOrNull ?? const <PublicEntry>[])
        if (entry.isFolder && entry.name.toLowerCase().contains(needle))
          DashboardFolder(
            name: entry.name,
            path: entry.folderSegments,
            documentCount: _countIn(entry.folderSegments, allDocuments),
            modifiedAt: entry.modifiedAt,
          ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final visibleIds = documents.map((document) => document.id).toSet();
    final retainedSelection = [
      for (final id in state.selectedDocumentIds)
        if (visibleIds.contains(id)) id,
    ];
    emit(
      state.copyWith(
        status: DashboardStatus.ready,
        folders: folders,
        documents: documents,
        selectedDocumentIds: retainedSelection,
      ),
    );
  }

  /// Clears the search and returns to the open folder.
  Future<void> clearSearch() => search('');

  /// Reads [path]'s contents and shows them.
  Future<void> _loadFolder(List<String> path) async {
    final read = ++_reads;
    emit(state.copyWith(status: DashboardStatus.loading, path: path));

    final listed = await store.list(path);
    if (_isStale(read)) return;

    if (listed case Failed(:final failure)) {
      emit(state.copyWith(status: DashboardStatus.failure, failure: failure));
      return;
    }

    final indexed = await index.query();
    if (_isStale(read)) return;

    final byPath = <String, Document>{
      for (final document in indexed.valueOrNull ?? const <Document>[])
        document.relativePath: document,
    };

    final entries = listed.valueOrNull!;
    final folders = <DashboardFolder>[];
    final documents = <Document>[];

    for (final entry in entries) {
      if (entry.isFolder) {
        folders.add(
          DashboardFolder(
            name: entry.name,
            path: [...path, entry.name],
            documentCount: _countIn([...path, entry.name], byPath.values),
            modifiedAt: entry.modifiedAt,
          ),
        );
        continue;
      }

      // A file the index has not caught up with yet is skipped rather than
      // shown as a row with no metadata: reconciliation will index it, and a
      // half-described document is worse than one that appears a moment later.
      final document =
          byPath[LibraryPath.raw(folders: path, fileName: entry.name).relative];
      if (document != null && document.isVisibleInLibrary) {
        documents.add(document);
      }
    }

    folders.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    documents.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    final bytes = await store.totalBytes();
    if (_isStale(read)) return;

    // Recents span the library rather than the open folder, and only matter at
    // the root: inside a folder the user has already said what they are
    // looking at.
    final recents = path.isEmpty
        ? (byPath.values.where((d) => d.isVisibleInLibrary).toList()
            ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)))
        : const <Document>[];

    final favourites = await index.count(filter: DocumentFilter.favourites);
    final archived = await index.count(filter: DocumentFilter.archived);
    final trashEntries = path.isEmpty ? await loadTrash?.call() : null;
    if (_isStale(read)) return;

    final visibleIds = documents.map((document) => document.id).toSet();
    final retainedSelection = [
      for (final id in state.selectedDocumentIds)
        if (visibleIds.contains(id)) id,
    ];

    emit(
      state.copyWith(
        status: DashboardStatus.ready,
        folders: folders,
        documents: documents,
        selectionMode: state.selectionMode && retainedSelection.isNotEmpty,
        selectedDocumentIds: retainedSelection,
        recents: recents.take(maxRecents).toList(),
        storageBytes: bytes.valueOrNull ?? state.storageBytes,
        favouritesCount: favourites.valueOrNull ?? state.favouritesCount,
        archiveCount: archived.valueOrNull ?? state.archiveCount,
        trashCount: trashEntries?.valueOrNull?.length ?? state.trashCount,
      ),
    );
  }

  /// How many visible documents sit at or below [path].
  ///
  /// Counted recursively, because a folder showing zero while holding a
  /// subfolder full of documents would read as empty.
  static int _countIn(List<String> path, Iterable<Document> documents) {
    final prefix = '${path.join('/')}/';
    return documents
        .where(
          (document) =>
              document.isVisibleInLibrary &&
              document.relativePath.startsWith(prefix),
        )
        .length;
  }
}
