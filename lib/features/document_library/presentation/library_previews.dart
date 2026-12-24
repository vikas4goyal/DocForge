/// Widget previews for the document library.
///
/// Every reusable widget previews default, loading, empty, error and long
/// content; every screen adds phone, tablet, light and dark. Each preview is
/// fed by fixtures through a seeded Cubit, so nothing here reaches Isar, the
/// filesystem or a clock and a preview renders identically every time
/// (`design.md` §15).
library;

import 'dart:async';
import 'dart:io';

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/contracts/models/trash.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/previews/fakes/fake_cubit.dart';
import 'package:doc_scanly/core/previews/fixtures/fixtures.dart';
import 'package:doc_scanly/core/previews/preview_scaffold.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_queries.dart';
import 'package:doc_scanly/features/document_library/application/usecases/folder_usecases.dart';
import 'package:doc_scanly/features/document_library/application/usecases/trash_usecases.dart';
import 'package:doc_scanly/features/document_library/domain/bulk_document_action.dart';
import 'package:doc_scanly/features/document_library/domain/folder_move_rules.dart';
import 'package:doc_scanly/features/document_library/domain/move_destination.dart';
import 'package:doc_scanly/features/document_library/domain/repositories/document_file_store.dart';
import 'package:doc_scanly/features/document_library/domain/repositories/library_repositories.dart';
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
import 'package:doc_scanly/features/document_library/presentation/widgets/document_card.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/document_thumbnail.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/folder_tile.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/library_move_destination_sheet.dart';
import 'package:flutter/widget_previews.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

// ---------------------------------------------------------------------------
// Inert collaborators
// ---------------------------------------------------------------------------

/// A repository that answers instantly and stores nothing.
///
/// Present only to satisfy the use-case constructors the real Cubits require.
/// The preview Cubits below never invoke a use case, so none of these methods
/// is ever reached — they exist so a preview cannot accidentally touch Isar.
class _InertDocuments implements DocumentRepository {
  const _InertDocuments();

  @override
  Future<Result<Document>> findById(DocumentId id) async =>
      const Result<Document>.failure(Failure.notFound());

  @override
  Future<Result<List<Document>>> query({
    DocumentFilter filter = DocumentFilter.all,
    DocumentSort sort = DocumentSort.modifiedDescending,
    FolderId? folderId,
    int? limit,
    int offset = 0,
  }) async => const Result<List<Document>>.success([]);

  @override
  Future<Result<Document>> save(Document document) async =>
      Result<Document>.success(document);

  @override
  Future<Result<void>> delete(DocumentId id) async =>
      const Result<void>.success(null);

  @override
  Future<Result<int>> count({
    DocumentFilter filter = DocumentFilter.all,
    FolderId? folderId,
  }) async => const Result<int>.success(0);

  @override
  Future<Result<int>> totalSizeInBytes() async => const Result<int>.success(0);
}

/// A folder repository that answers instantly and stores nothing.
class _InertFolders implements FolderRepository {
  const _InertFolders();

  @override
  Future<Result<List<Folder>>> all() async =>
      const Result<List<Folder>>.success([]);

  @override
  Future<Result<Folder>> findById(FolderId id) async =>
      const Result<Folder>.failure(Failure.notFound());

  @override
  Future<Result<Folder?>> findByName(String name) async =>
      const Result<Folder?>.success(null);

  @override
  Future<Result<Folder?>> findByRelativePath(String relativePath) async =>
      const Result<Folder?>.success(null);

  @override
  Future<Result<Folder>> save(Folder folder) async =>
      Result<Folder>.success(folder);

  @override
  Future<Result<void>> delete(FolderId id) async =>
      const Result<void>.success(null);
}

/// A page repository that answers instantly and stores nothing.
class _InertPages implements PageRepository {
  const _InertPages();

  @override
  Future<Result<List<DocumentPage>>> forDocument(DocumentId documentId) async =>
      const Result<List<DocumentPage>>.success([]);

  @override
  Future<Result<void>> replaceAll(
    DocumentId documentId,
    List<DocumentPage> pages,
  ) async => const Result<void>.success(null);

  @override
  Future<Result<void>> deleteForDocument(DocumentId documentId) async =>
      const Result<void>.success(null);
}

/// A Trash repository that answers instantly and stores nothing.
class _InertTrash implements TrashRepository {
  const _InertTrash();

  @override
  Future<Result<List<TrashEntry>>> all() async =>
      const Result<List<TrashEntry>>.success([]);

  @override
  Future<Result<int>> count() async => const Result<int>.success(0);

  @override
  Future<Result<void>> delete(TrashId id) async =>
      const Result<void>.success(null);

  @override
  Future<Result<List<TrashEntry>>> expiredAt(DateTime now) async =>
      const Result<List<TrashEntry>>.success([]);

  @override
  Future<Result<TrashEntry>> findById(TrashId id) async =>
      const Result<TrashEntry>.failure(Failure.notFound());

  @override
  Future<Result<TrashEntry>> save(TrashEntry entry) async =>
      Result<TrashEntry>.success(entry);
}

/// A file store that touches no filesystem.
class _InertFiles implements DocumentFileStore {
  const _InertFiles();

  @override
  Future<Result<Directory>> initialise() async =>
      Result<Directory>.success(Directory.systemTemp);

  @override
  Future<Result<Directory>> directoryFor(DocumentId id) async =>
      Result<Directory>.success(Directory.systemTemp);

  @override
  Future<Result<String>> pdfPathFor(DocumentId id) async =>
      const Result<String>.success('');

  @override
  Future<Result<String>> pagePathFor(
    DocumentId documentId,
    PageId pageId,
  ) async => const Result<String>.success('');

  @override
  Future<Result<String>> thumbnailPathFor(
    DocumentId documentId,
    PageId pageId,
  ) async => const Result<String>.success('');

  @override
  Future<Result<void>> deleteDocument(DocumentId id) async =>
      const Result<void>.success(null);

  @override
  Future<Result<void>> copyDocument(DocumentId from, DocumentId to) async =>
      const Result<void>.success(null);

  @override
  Future<Result<int>> totalBytes() async => const Result<int>.success(0);
}

final _clock = FixedClock(fixtureNow);
final _ids = SequentialIdGenerator(prefix: 'preview');
const _documents = _InertDocuments();
const _folders = _InertFolders();
const _pages = _InertPages();
const _files = _InertFiles();
const _trash = _InertTrash();
final _store = InMemoryPublicFileStore();
final _secure = InMemorySecureStore();

// ---------------------------------------------------------------------------
// Preview Cubits
// ---------------------------------------------------------------------------

/// A [DocumentListCubit] frozen at a chosen state.
///
/// `load` is overridden to do nothing: the screens load on their first frame,
/// which would otherwise immediately replace the seeded state with an empty one
/// and every preview would look identical.
class _PreviewListCubit extends DocumentListCubit
    with SeededCubit<DocumentListState> {
  _PreviewListCubit(DocumentListState state)
    : super(
        const LoadDocuments(_documents),
        ToggleFavourite(_documents, _clock),
        ArchiveDocument(_documents, _clock),
        RestoreDocument(_documents, _clock),
      ) {
    seed(state);
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> loadMore() async {}
}

/// A [DocumentDetailCubit] frozen at a chosen state.
class _PreviewDetailCubit extends DocumentDetailCubit
    with SeededCubit<DocumentDetailState> {
  _PreviewDetailCubit(DocumentDetailState state)
    : super(
        sampleDocument.id,
        const LoadDocumentDetail(_documents),
        RenameDocument(_documents, _clock, _store),
        MoveDocument(_documents, _clock),
        ToggleFavourite(_documents, _clock),
        ArchiveDocument(_documents, _clock),
        RestoreDocument(_documents, _clock),
        DuplicateDocument(_documents, _pages, _store, _clock, _ids),
        PurgeDocument(_documents, _pages, _store, _files, _secure),
      ) {
    seed(state);
  }

  @override
  Future<void> load() async {}
}

/// A [FolderCubit] frozen at a chosen state.
class _PreviewFolderCubit extends FolderCubit with SeededCubit<FolderState> {
  _PreviewFolderCubit(FolderState state)
    : super(
        const LoadFolders(_folders),
        CreateFolder(_folders, _clock, _ids),
        const RenameFolder(_folders),
        DeleteFolder(
          _folders,
          _documents,
          MoveDocument(_documents, _clock),
          PurgeDocument(_documents, _pages, _store, _files, _secure),
        ),
      ) {
    seed(state);
  }

  @override
  Future<void> load() async {}
}

Widget _list(DocumentListState state, {String title = 'Documents'}) =>
    BlocProvider<DocumentListCubit>(
      create: (_) => _PreviewListCubit(state),
      child: DocumentListScreen(
        title: title,
        onOpenDocument: (_) {},
        onScan: () {},
      ),
    );

Widget _detail(DocumentDetailState state) => BlocProvider<DocumentDetailCubit>(
  create: (_) => _PreviewDetailCubit(state),
  child: DocumentDetailScreen(onClose: () {}),
);

Widget _folderList(FolderState state) => BlocProvider<FolderCubit>(
  create: (_) => _PreviewFolderCubit(state),
  child: FolderListScreen(onOpenFolder: (_) {}),
);

// ---------------------------------------------------------------------------
// Reusable widgets
// ---------------------------------------------------------------------------

/// A document row in its default state.
@Preview(
  name: 'DocumentCard — default',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentCardDefault() => previewSurface(
  DocumentCard(
    document: sampleDocument,
    onTap: () {},
    onToggleFavourite: () {},
  ),
);

/// A document row marked as a favourite.
@Preview(
  name: 'DocumentCard — favourite',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentCardFavourite() => previewSurface(
  DocumentCard(
    document: favouriteDocument,
    onTap: () {},
    onToggleFavourite: () {},
  ),
);

/// A document row whose title exceeds the available width.
@Preview(
  name: 'DocumentCard — long title',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentCardLongTitle() =>
    previewSurface(DocumentCard(document: longTitleDocument, onTap: () {}));

/// A document row at the largest supported text scale.
@Preview(
  name: 'DocumentCard — large text',
  group: 'Library',
  theme: appPreviewTheme,
  textScaleFactor: 2,
)
Widget documentCardLargeText() =>
    previewSurface(DocumentCard(document: sampleDocument, onTap: () {}));

/// A document row in dark mode.
@Preview(
  name: 'DocumentCard — dark',
  group: 'Library',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget documentCardDark() => previewSurface(
  DocumentCard(
    document: sampleDocument,
    onTap: () {},
    onToggleFavourite: () {},
  ),
);

/// A document known only by iCloud metadata.
@Preview(
  name: 'DocumentCard — iCloud remote',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentCardCloudRemote() => previewSurface(
  DocumentCard(
    document: sampleDocument.copyWith(
      cloudResourceIdentifier: 'preview-resource',
      contentAvailability: DocumentContentAvailability.remote,
    ),
    onTap: () {},
  ),
);

/// A document currently downloading from iCloud.
@Preview(
  name: 'DocumentCard — iCloud downloading',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentCardCloudDownloading() => previewSurface(
  DocumentCard(
    document: sampleDocument.copyWith(
      cloudResourceIdentifier: 'preview-resource',
      contentAvailability: DocumentContentAvailability.downloading,
    ),
    onTap: () {},
  ),
);

/// An iCloud-backed document whose bytes are available on this device.
@Preview(
  name: 'DocumentCard — iCloud available',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentCardCloudAvailable() => previewSurface(
  DocumentCard(
    document: sampleDocument.copyWith(
      cloudResourceIdentifier: 'preview-resource',
      contentAvailability: DocumentContentAvailability.available,
    ),
    onTap: () {},
  ),
);

/// A retryable iCloud download failure.
@Preview(
  name: 'DocumentCard — iCloud failed, dark',
  group: 'Library',
  brightness: Brightness.dark,
  theme: appPreviewTheme,
)
Widget documentCardCloudFailed() => previewSurface(
  DocumentCard(
    document: sampleDocument.copyWith(
      cloudResourceIdentifier: 'preview-resource',
      contentAvailability: DocumentContentAvailability.failed,
    ),
    onTap: () {},
  ),
);

/// A document cover while its first page is being derived.
@Preview(
  name: 'DocumentThumbnail — loading',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentThumbnailLoading() => previewSurface(
  DocumentThumbnail(
    document: sampleDocument,
    thumbnails: DocumentThumbnailSource(
      load: (_, _) => Completer<Result<String>>().future,
    ),
  ),
);

/// A document cover whose source PDF could not be rendered.
@Preview(
  name: 'DocumentThumbnail — fallback dark',
  group: 'Library',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget documentThumbnailFallback() => previewSurface(
  DocumentThumbnail(
    document: sampleDocument,
    thumbnails: DocumentThumbnailSource(
      load: (_, _) async => const Result<String>.failure(Failure.pdf()),
    ),
  ),
);

/// A cover whose preview was cached on an earlier launch.
///
/// Peeks a cache hit, so it paints on the first frame without a loader. The
/// fixture path deliberately does not exist — previews touch no files — so the
/// image's own error fallback is what renders; the point is the absent loader.
@Preview(
  name: 'DocumentThumbnail — cached first frame',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentThumbnailCached() => previewSurface(
  DocumentThumbnail(
    document: sampleDocument,
    thumbnails: DocumentThumbnailSource(
      load: (_, _) => Completer<Result<String>>().future,
      peek: (_, _) => '/preview-fixture/thumbnail.jpg',
    ),
  ),
);

/// A cover with no thumbnail source at all: the stable placeholder.
@Preview(
  name: 'DocumentThumbnail — empty',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentThumbnailEmpty() =>
    previewSurface(DocumentThumbnail(document: sampleDocument));

/// A protected document's cover, which never renders page content.
@Preview(
  name: 'DocumentThumbnail — protected',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget documentThumbnailProtected() => previewSurface(
  DocumentThumbnail(
    document: sampleDocument.copyWith(isProtected: true),
    thumbnails: DocumentThumbnailSource(
      load: (_, _) => Completer<Result<String>>().future,
    ),
  ),
);

/// A large cover for a long-titled document, as the dashboard grid uses.
@Preview(
  name: 'DocumentThumbnail — long content dark',
  group: 'Library',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget documentThumbnailLongContent() => previewSurface(
  DocumentThumbnail(
    document: sampleDocument.copyWith(
      title: 'Quarterly reconciliation of supplier invoices and receipts 2026',
    ),
    width: 120,
    height: 160,
    thumbnails: DocumentThumbnailSource(
      load: (_, _) async => const Result<String>.failure(Failure.pdf()),
    ),
  ),
);

/// A folder row with documents in it.
@Preview(name: 'FolderTile — default', group: 'Library', theme: appPreviewTheme)
Widget folderTileDefault() => previewSurface(
  FolderTile(
    folder: sampleFolder.copyWith(documentCount: 12),
    onTap: () {},
    onRename: () {},
    onDelete: () {},
  ),
);

/// An empty folder row.
@Preview(name: 'FolderTile — empty', group: 'Library', theme: appPreviewTheme)
Widget folderTileEmpty() =>
    previewSurface(FolderTile(folder: sampleFolder, onTap: () {}));

/// A folder row in dark mode.
@Preview(
  name: 'FolderTile — dark',
  group: 'Library',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget folderTileDark() => previewSurface(
  FolderTile(folder: sampleFolder.copyWith(documentCount: 3), onTap: () {}),
);

// ---------------------------------------------------------------------------
// Document list screen
// ---------------------------------------------------------------------------

/// A populated document list.
@Preview(
  name: 'DocumentList — ready',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentListReady() => _list(
  DocumentListState(status: LoadStatus.ready, documents: sampleDocuments(8)),
);

/// A document list still loading.
@Preview(
  name: 'DocumentList — loading',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentListLoading() =>
    _list(const DocumentListState(status: LoadStatus.loading));

/// A document list with nothing in it.
@Preview(
  name: 'DocumentList — empty',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentListEmpty() =>
    _list(const DocumentListState(status: LoadStatus.empty));

/// A document list that failed to load.
@Preview(
  name: 'DocumentList — error',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentListError() => _list(
  const DocumentListState(
    status: LoadStatus.failure,
    failure: Failure.storage(),
  ),
);

/// A document list of documents with very long titles.
@Preview(
  name: 'DocumentList — long titles',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentListLongTitles() => _list(
  DocumentListState(
    status: LoadStatus.ready,
    documents: [for (var i = 0; i < 6; i++) longTitleDocument],
  ),
);

/// A populated document list in dark mode.
@Preview(
  name: 'DocumentList — dark',
  group: 'Library screens',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget documentListDark() => _list(
  DocumentListState(status: LoadStatus.ready, documents: sampleDocuments(8)),
);

/// A populated document list on a tablet, where it uses multiple columns.
@Preview(
  name: 'DocumentList — tablet',
  group: 'Library screens',
  theme: appPreviewTheme,
  size: PreviewSize.tablet,
)
Widget documentListTablet() => _list(
  DocumentListState(status: LoadStatus.ready, documents: sampleDocuments(12)),
);

/// A document list at the largest supported text scale.
@Preview(
  name: 'DocumentList — large text',
  group: 'Library screens',
  theme: appPreviewTheme,
  textScaleFactor: 2,
)
Widget documentListLargeText() => _list(
  DocumentListState(status: LoadStatus.ready, documents: sampleDocuments(6)),
);

/// The archive, which offers no scanning call to action.
@Preview(
  name: 'DocumentList — archive',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentListArchive() => BlocProvider<DocumentListCubit>(
  create: (_) => _PreviewListCubit(
    DocumentListState(
      status: LoadStatus.ready,
      filter: DocumentFilter.archived,
      documents: [archivedDocument],
    ),
  ),
  child: DocumentListScreen(title: 'Archive', onOpenDocument: (_) {}),
);

// ---------------------------------------------------------------------------
// Document detail screen
// ---------------------------------------------------------------------------

/// A loaded document with metadata and actions.
@Preview(
  name: 'DocumentDetail — ready',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentDetailReady() => _detail(
  DocumentDetailState(status: LoadStatus.ready, document: sampleDocument),
);

/// A document detail screen still loading.
@Preview(
  name: 'DocumentDetail — loading',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentDetailLoading() =>
    _detail(const DocumentDetailState(status: LoadStatus.loading));

/// A document detail screen whose document could not be read.
@Preview(
  name: 'DocumentDetail — error',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentDetailError() => _detail(
  const DocumentDetailState(
    status: LoadStatus.failure,
    failure: Failure.notFound(),
  ),
);

/// A document with a very long title.
@Preview(
  name: 'DocumentDetail — long title',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentDetailLongTitle() => _detail(
  DocumentDetailState(status: LoadStatus.ready, document: longTitleDocument),
);

/// Protected document metadata without exposing a password or page pixels.
@Preview(
  name: 'DocumentDetail — protected',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentDetailProtected() => _detail(
  DocumentDetailState(status: LoadStatus.ready, document: protectedDocument),
);

/// Metadata for content currently stored in iCloud.
@Preview(
  name: 'DocumentDetail — cloud',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget documentDetailCloud() => _detail(
  DocumentDetailState(
    status: LoadStatus.ready,
    document: sampleDocument.copyWith(
      cloudResourceIdentifier: 'preview-cloud-resource',
      contentAvailability: DocumentContentAvailability.remote,
    ),
  ),
);

/// Metadata and actions at the maximum supported text scale.
@Preview(
  name: 'DocumentDetail — large text',
  group: 'Library screens',
  theme: appPreviewTheme,
  textScaleFactor: 2,
)
Widget documentDetailLargeText() => _detail(
  DocumentDetailState(status: LoadStatus.ready, document: longTitleDocument),
);

/// A loaded document in dark mode.
@Preview(
  name: 'DocumentDetail — dark',
  group: 'Library screens',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget documentDetailDark() => _detail(
  DocumentDetailState(status: LoadStatus.ready, document: sampleDocument),
);

/// A loaded document on a tablet.
@Preview(
  name: 'DocumentDetail — tablet',
  group: 'Library screens',
  theme: appPreviewTheme,
  size: PreviewSize.tablet,
)
Widget documentDetailTablet() => _detail(
  DocumentDetailState(status: LoadStatus.ready, document: sampleDocument),
);

// ---------------------------------------------------------------------------
// Folder list screen
// ---------------------------------------------------------------------------

/// A populated folder list.
@Preview(
  name: 'FolderList — ready',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget folderListReady() => _folderList(
  FolderState(status: LoadStatus.ready, folders: sampleFolders(5)),
);

/// A folder list still loading.
@Preview(
  name: 'FolderList — loading',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget folderListLoading() =>
    _folderList(const FolderState(status: LoadStatus.loading));

/// A folder list with no folders.
@Preview(
  name: 'FolderList — empty',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget folderListEmpty() =>
    _folderList(const FolderState(status: LoadStatus.empty));

/// A folder list that failed to load.
@Preview(
  name: 'FolderList — error',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget folderListError() => _folderList(
  const FolderState(status: LoadStatus.failure, failure: Failure.storage()),
);

/// A populated folder list in dark mode.
@Preview(
  name: 'FolderList — dark',
  group: 'Library screens',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget folderListDark() => _folderList(
  FolderState(status: LoadStatus.ready, folders: sampleFolders(5)),
);

/// A populated folder list on a tablet.
@Preview(
  name: 'FolderList — tablet',
  group: 'Library screens',
  theme: appPreviewTheme,
  size: PreviewSize.tablet,
)
Widget folderListTablet() => _folderList(
  FolderState(status: LoadStatus.ready, folders: sampleFolders(8)),
);

/// A long folder list, scrolled past the first screen.
@Preview(
  name: 'FolderList — long content',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget folderListLongContent() => _folderList(
  FolderState(status: LoadStatus.ready, folders: sampleFolders(24)),
);

/// A folder list at the largest supported text scale.
@Preview(
  name: 'FolderList — large text',
  group: 'Library screens',
  theme: appPreviewTheme,
  textScaleFactor: 2,
)
Widget folderListLargeText() => _folderList(
  FolderState(status: LoadStatus.ready, folders: sampleFolders(5)),
);

// ---------------------------------------------------------------------------
// Folder detail screen
// ---------------------------------------------------------------------------

Widget _folderDetail(DocumentListState state) =>
    BlocProvider<DocumentListCubit>(
      create: (_) => _PreviewListCubit(state),
      child: FolderDetailScreen(folderName: 'Receipts', onOpenDocument: (_) {}),
    );

/// A folder holding a few documents.
@Preview(
  name: 'FolderDetail — ready',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget folderDetailReady() => _folderDetail(
  DocumentListState(
    status: LoadStatus.ready,
    filter: DocumentFilter.folder,
    documents: sampleDocuments(4),
  ),
);

/// A folder still loading its documents.
@Preview(
  name: 'FolderDetail — loading',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget folderDetailLoading() =>
    _folderDetail(const DocumentListState(status: LoadStatus.loading));

/// An empty folder.
@Preview(
  name: 'FolderDetail — empty',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget folderDetailEmpty() =>
    _folderDetail(const DocumentListState(status: LoadStatus.empty));

/// A folder whose documents failed to load.
@Preview(
  name: 'FolderDetail — error',
  group: 'Library screens',
  theme: appPreviewTheme,
)
Widget folderDetailError() => _folderDetail(
  const DocumentListState(
    status: LoadStatus.failure,
    failure: Failure.storage(),
  ),
);

/// A folder of long-titled documents in dark mode.
@Preview(
  name: 'FolderDetail — long content, dark',
  group: 'Library screens',
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget folderDetailLongContentDark() => _folderDetail(
  DocumentListState(
    status: LoadStatus.ready,
    filter: DocumentFilter.folder,
    documents: [for (var i = 0; i < 6; i++) longTitleDocument],
  ),
);

/// A folder on a tablet, where its documents use several columns.
@Preview(
  name: 'FolderDetail — tablet',
  group: 'Library screens',
  theme: appPreviewTheme,
  size: PreviewSize.tablet,
)
Widget folderDetailTablet() => _folderDetail(
  DocumentListState(
    status: LoadStatus.ready,
    filter: DocumentFilter.folder,
    documents: sampleDocuments(9),
  ),
);

// ---------------------------------------------------------------------------
// Dashboard
// ---------------------------------------------------------------------------

/// A dashboard Cubit frozen at a chosen state.
class _SeededDashboardCubit extends DashboardCubit
    with SeededCubit<DashboardState> {
  _SeededDashboardCubit(DashboardState state)
    : super(store: InMemoryPublicFileStore(), index: _documents) {
    seed(state);
  }
}

Widget _dashboard(DashboardState state) => BlocProvider<DashboardCubit>(
  create: (_) => _SeededDashboardCubit(state),
  child: DashboardScreen(
    thumbnails: DocumentThumbnailSource(
      load: (_, _) async => const Result<String>.failure(Failure.pdf()),
    ),
    actions: DashboardActions(
      onOpenDocument: (_) {},
      onCreateFolder: (_) {},
      onImportPdf: () {},
    ),
  ),
);

/// A dashboard holding a few folders and documents.
DashboardState _dashboardState({int documents = 3, int folders = 2}) =>
    const DashboardState.initial().copyWith(
      status: DashboardStatus.ready,
      folders: [
        for (var index = 0; index < folders; index++)
          DashboardFolder(name: 'Folder $index', documentCount: index * 2),
      ],
      documents: sampleDocuments(documents),
      recents: sampleDocuments(documents > 5 ? 5 : documents),
      storageBytes: 4 * 1024 * 1024,
    );

/// The dashboard with folders and documents, which is the ordinary case.
@Preview(name: 'Dashboard — default', group: 'Library', theme: appPreviewTheme)
Widget dashboardDefault() => _dashboard(_dashboardState());

/// While the folder is being read.
@Preview(name: 'Dashboard — loading', group: 'Library', theme: appPreviewTheme)
Widget dashboardLoading() => _dashboard(
  const DashboardState.initial().copyWith(status: DashboardStatus.loading),
);

/// A folder holding nothing.
@Preview(
  name: 'Dashboard — empty folder',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget dashboardEmpty() => _dashboard(
  const DashboardState.initial().copyWith(status: DashboardStatus.ready),
);

/// A folder that could not be read.
@Preview(name: 'Dashboard — error', group: 'Library', theme: appPreviewTheme)
Widget dashboardError() => _dashboard(
  const DashboardState.initial().copyWith(
    status: DashboardStatus.failure,
    failure: const Failure.storage(),
  ),
);

/// A folder deep enough that the breadcrumb has to scroll.
@Preview(
  name: 'Dashboard — long content',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget dashboardLongContent() => _dashboard(
  _dashboardState(
    documents: 30,
    folders: 6,
  ).copyWith(path: const ['Invoices', '2026', 'Quarter 3', 'September']),
);

/// The dashboard on a phone, light.
@Preview(
  name: 'Dashboard — phone, light',
  group: 'Library',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
)
Widget dashboardPhoneLight() => _dashboard(_dashboardState());

/// The dashboard on a phone, dark.
@Preview(
  name: 'Dashboard — phone, dark',
  group: 'Library',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget dashboardPhoneDark() => _dashboard(_dashboardState());

/// The dashboard on a tablet, light.
@Preview(
  name: 'Dashboard — tablet, light',
  group: 'Library',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
)
Widget dashboardTabletLight() => _dashboard(_dashboardState());

/// The dashboard on a tablet, dark.
@Preview(
  name: 'Dashboard — tablet, dark',
  group: 'Library',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget dashboardTabletDark() => _dashboard(_dashboardState());

/// The dashboard at the largest supported text scale, on a phone.
@Preview(
  name: 'Dashboard — large text',
  group: 'Library',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
  textScaleFactor: 2,
)
Widget dashboardLargeText() => _dashboard(_dashboardState());

/// The dashboard in selection mode, where the toolbar offers Move.
DashboardState _selectingState() {
  final state = _dashboardState();
  return state.copyWith(
    selectionMode: true,
    selectedDocumentIds: [
      for (final document in state.documents.take(2)) document.id,
    ],
  );
}

/// Selection mode: Move sits beside Archive and Trash.
@Preview(
  name: 'Dashboard — selecting, phone, light',
  group: 'Library',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
)
Widget dashboardSelectingPhoneLight() => _dashboard(_selectingState());

/// Selection mode on a phone, dark.
@Preview(
  name: 'Dashboard — selecting, phone, dark',
  group: 'Library',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget dashboardSelectingPhoneDark() => _dashboard(_selectingState());

/// Selection mode on a tablet, light.
@Preview(
  name: 'Dashboard — selecting, tablet, light',
  group: 'Library',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
)
Widget dashboardSelectingTabletLight() => _dashboard(_selectingState());

/// Selection mode on a tablet, dark.
@Preview(
  name: 'Dashboard — selecting, tablet, dark',
  group: 'Library',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget dashboardSelectingTabletDark() => _dashboard(_selectingState());

/// A bulk Move where one document collided and stays selected for retry.
@Preview(
  name: 'Dashboard — move partly failed',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget dashboardMovePartialFailure() {
  final state = _selectingState();
  final failed = state.selectedDocumentIds.first;
  return _dashboard(
    state.copyWith(
      selectedDocumentIds: [failed],
      bulkStatus: DashboardBulkStatus.partialFailure,
      bulkAction: DashboardBulkAction.move,
      bulkMoveDestination: const ['Folder 0'],
      bulkOutcome: BulkDocumentOutcome(
        failed: [
          BulkDocumentFailure(
            documentId: failed,
            failure: const Failure.validation(
              issue: ValidationIssue.duplicateDocumentName,
            ),
          ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Move destination sheet
// ---------------------------------------------------------------------------

const _moveDestinations = [
  MoveDestination(folders: []),
  MoveDestination(folders: ['Invoices']),
  MoveDestination(folders: ['Invoices', '2026']),
  MoveDestination(folders: ['Receipts'], refusal: FolderMoveRefusal.nameTaken),
  MoveDestination(folders: ['Tax'], refusal: FolderMoveRefusal.intoItself),
  MoveDestination(
    folders: ['Tax', 'Quarter 3'],
    refusal: FolderMoveRefusal.intoItself,
  ),
  MoveDestination(folders: ['Work']),
];

Widget _moveSheet(MoveDestinationLoader load, {String title = 'Move Tax'}) =>
    Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          elevation: 1,
          child: LibraryMoveDestinationSheet(title: title, load: load),
        ),
      ),
    );

Future<Result<List<MoveDestination>>> _loaded() async =>
    const Result.success(_moveDestinations);

/// The picker for a folder move: itself and its subfolders are disabled.
@Preview(
  name: 'MoveDestinationSheet — default',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget moveDestinationSheetDefault() => _moveSheet(_loaded);

/// While the library tree is being listed.
@Preview(
  name: 'MoveDestinationSheet — loading',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget moveDestinationSheetLoading() =>
    _moveSheet(() => Completer<Result<List<MoveDestination>>>().future);

/// A library with no folders yet: only Root is offered.
@Preview(
  name: 'MoveDestinationSheet — empty',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget moveDestinationSheetEmpty() => _moveSheet(
  () async => const Result.success([MoveDestination(folders: [])]),
  title: 'Move 3 documents',
);

/// The tree could not be read; Try again lists it again.
@Preview(
  name: 'MoveDestinationSheet — error',
  group: 'Library',
  theme: appPreviewTheme,
)
Widget moveDestinationSheetError() =>
    _moveSheet(() async => const Result.failure(Failure.storage()));

/// Deep paths and long names, with large text.
@Preview(
  name: 'MoveDestinationSheet — long content',
  group: 'Library',
  theme: appPreviewTheme,
  textScaleFactor: 2,
)
Widget moveDestinationSheetLongContent() => _moveSheet(
  () async => const Result.success([
    MoveDestination(folders: []),
    MoveDestination(
      folders: [
        'Household paperwork and receipts',
        '2026',
        'Quarter 3',
        'September utilities and insurance renewals',
      ],
    ),
    MoveDestination(
      folders: ['A folder whose name goes on for quite some time'],
      refusal: FolderMoveRefusal.nameTaken,
    ),
  ]),
  title: 'Move a document with a long name into another folder',
);

/// The picker on a phone, dark.
@Preview(
  name: 'MoveDestinationSheet — phone, dark',
  group: 'Library',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget moveDestinationSheetPhoneDark() => _moveSheet(_loaded);

/// The picker on a tablet, light.
@Preview(
  name: 'MoveDestinationSheet — tablet, light',
  group: 'Library',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
)
Widget moveDestinationSheetTabletLight() => _moveSheet(_loaded);

/// The picker on a tablet, dark.
@Preview(
  name: 'MoveDestinationSheet — tablet, dark',
  group: 'Library',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget moveDestinationSheetTabletDark() => _moveSheet(_loaded);

// ---------------------------------------------------------------------------
// Trash
// ---------------------------------------------------------------------------

class _SeededTrashCubit extends TrashCubit with SeededCubit<TrashState> {
  _SeededTrashCubit(TrashState state)
    : super(
        loadTrash: const LoadTrash(_trash),
        restoreTrash: RestoreTrashEntry(_trash, _documents, _folders, _store),
        purgeTrash: PurgeTrashEntry(
          _trash,
          _folders,
          _store,
          PurgeDocument(_documents, _pages, _store, _files, _secure),
          _documents,
        ),
        emptyTrash: EmptyTrash(
          _trash,
          PurgeTrashEntry(
            _trash,
            _folders,
            _store,
            PurgeDocument(_documents, _pages, _store, _files, _secure),
            _documents,
          ),
        ),
      ) {
    seed(state);
  }

  @override
  Future<void> load() async {}
}

final _trashEntry = TrashEntry(
  id: const TrashId('preview-trash'),
  kind: TrashEntryKind.folderTree,
  displayName: 'Invoices and receipts from a very long project name',
  originalRelativePath: 'Work/Invoices',
  deletedAt: fixtureNow,
  expiresAt: TrashEntry.expiryFor(fixtureNow),
  inventory: const TrashInventory(
    documentCount: 12,
    otherFileCount: 2,
    folderCount: 4,
    sizeInBytes: 8 * 1024 * 1024,
  ),
);

Widget _trashScreen(TrashState state) => BlocProvider<TrashCubit>(
  create: (_) => _SeededTrashCubit(state),
  child: const TrashScreen(),
);

/// Trash with a recoverable folder tree.
@Preview(name: 'Trash — ready', group: 'Library', theme: appPreviewTheme)
Widget trashReady() =>
    _trashScreen(TrashState(status: TrashStatus.ready, entries: [_trashEntry]));

/// Trash while loading.
@Preview(name: 'Trash — loading', group: 'Library', theme: appPreviewTheme)
Widget trashLoading() =>
    _trashScreen(const TrashState(status: TrashStatus.loading));

/// Empty Trash.
@Preview(name: 'Trash — empty', group: 'Library', theme: appPreviewTheme)
Widget trashEmpty() =>
    _trashScreen(const TrashState(status: TrashStatus.ready));

/// Trash load failure.
@Preview(name: 'Trash — error', group: 'Library', theme: appPreviewTheme)
Widget trashError() => _trashScreen(
  const TrashState(status: TrashStatus.failure, failure: Failure.storage()),
);

/// Trash on a light phone.
@Preview(
  name: 'Trash — phone, light',
  group: 'Library',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
)
Widget trashPhoneLight() => trashReady();

/// Trash on a dark tablet.
@Preview(
  name: 'Trash — tablet, dark',
  group: 'Library',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget trashTabletDark() => trashReady();

/// Trash on a dark phone.
@Preview(
  name: 'Trash — phone, dark',
  group: 'Library',
  size: PreviewSize.phone,
  theme: appPreviewTheme,
  brightness: Brightness.dark,
)
Widget trashPhoneDark() => trashReady();

/// Trash on a light tablet.
@Preview(
  name: 'Trash — tablet, light',
  group: 'Library',
  size: PreviewSize.tablet,
  theme: appPreviewTheme,
)
Widget trashTabletLight() => trashReady();

/// Trash holding many entries, some with long names.
@Preview(name: 'Trash — long content', group: 'Library', theme: appPreviewTheme)
Widget trashLongContent() => _trashScreen(
  TrashState(
    status: TrashStatus.ready,
    entries: [
      for (var i = 0; i < 12; i++)
        _trashEntry.copyWith(
          id: TrashId('preview-trash-$i'),
          kind: i.isEven ? TrashEntryKind.folderTree : TrashEntryKind.document,
        ),
    ],
  ),
);

/// Trash at the largest supported text scale.
@Preview(
  name: 'Trash — large text',
  group: 'Library',
  theme: appPreviewTheme,
  textScaleFactor: 2,
)
Widget trashLargeText() => trashReady();
