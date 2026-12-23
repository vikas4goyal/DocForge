/// Builds the viewer and the screens it opens over itself: the PDF editor and
/// the share sheet.
///
/// They are built together because every one of them is reached from the
/// viewer's app bar and returns to it, so they share the same document reader,
/// renderer and file resolver.
library;

import 'dart:async';

import 'package:doc_scanly/app/library_module.dart';
import 'package:doc_scanly/app/pdf_editing_module.dart';
import 'package:doc_scanly/app/router/app_router.dart';
import 'package:doc_scanly/app/router/app_routes.dart';
import 'package:doc_scanly/app/screens/screen_support.dart';
import 'package:doc_scanly/app/sharing_module.dart';
import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/public_storage/document_file_resolver.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/document_detail_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/document_detail_screen.dart';
import 'package:doc_scanly/features/document_sharing/presentation/cubit/share_cubit.dart';
import 'package:doc_scanly/features/document_sharing/presentation/cubit/share_state.dart';
import 'package:doc_scanly/features/document_sharing/presentation/screens/share_options_sheet.dart';
import 'package:doc_scanly/features/document_viewer/application/usecases/viewer_usecases.dart';
import 'package:doc_scanly/features/document_viewer/domain/repositories/pdf_renderer.dart';
import 'package:doc_scanly/features/document_viewer/presentation/cubit/viewer_cubit.dart';
import 'package:doc_scanly/features/document_viewer/presentation/screens/viewer_screen.dart';
import 'package:doc_scanly/features/document_viewer/presentation/viewer_keys.dart';
import 'package:doc_scanly/features/document_viewer/presentation/widgets/viewer_page_sync.dart';
import 'package:doc_scanly/features/pdf_editing/domain/pdf_edit_rules.dart';
import 'package:doc_scanly/features/pdf_editing/presentation/cubit/pdf_edit_cubit.dart';
import 'package:doc_scanly/features/pdf_editing/presentation/screens/pdf_edit_screen.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

/// The viewer and the route that stands in for a document's editing tools.
class ViewerScreens {
  /// Creates the group.
  const ViewerScreens({required this.viewer, required this.documentEdit});

  /// Reads one document.
  final DocumentScreenBuilder viewer;

  /// A document's editing tools, as a route.
  ///
  /// A placeholder: the editor is pushed imperatively from the viewer, because
  /// it carries selection state the router has no place holding.
  final DocumentScreenBuilder documentEdit;
}

/// Builds the viewer over the modules that supply what it shows and what it can
/// do with it.
///
/// [library] supplies the document reader and [documentFiles] the path a document's bytes
/// live at, and [secureStorage] the remembered password for a protected file —
/// secure storage rather than preferences, because an unprotected file can be
/// edited on a rooted device.
///
/// [sharing] and [editing] back the app-bar actions.
///
/// [renderer] is a parameter because opening a PDF is a platform edge: pdfrx
/// binds a native library that exists on Android and iOS but not in the host
/// test VM, so tests substitute `FakePdfRenderer`. The composition root
/// defaults it to the real renderer.
ViewerScreens buildViewerScreens({
  required LibraryModule library,
  required SharingModule sharing,
  required PdfEditingModule editing,
  required DocumentFileResolver documentFiles,
  required SecureStore secureStorage,
  required PdfRenderer renderer,
  bool useDedicatedCompressRoute = false,
}) {
  return ViewerScreens(
    // The cubits are created by the providers and read back below them, never
    // built here in the route builder. The router calls this builder again
    // whenever a route is pushed on top or popped, and cubits built here would
    // be new ones each time: the providers keep the first pair, while the
    // screen's callbacks would be handed a fresh pair that never loaded, so
    // every menu action after a visit to Details would quietly do nothing.
    viewer: (_, id) {
      ViewerCubit createViewerCubit() => ViewerCubit(
        id,
        OpenDocumentForViewing(
          library.documentReader,
          renderer,
          secureStorage,
          documentFiles,
        ),
        RememberDocumentPassword(secureStorage),
        ForgetDocumentPassword(secureStorage),
        (documentId) async {
          final found = await library.documentReader.findById(documentId);
          // Trash keeps the record for recovery, but it is no longer available
          // to the reading stack. Report that as not-found so returning from
          // Details closes this one Viewer route without disturbing its origin.
          return found.flatMap(
            (document) => document.trashId == null
                ? Result<Document>.success(document)
                : const Result<Document>.failure(Failure.notFound()),
          );
        },
        library.toggleFavourite.call,
      );
      DocumentDetailCubit createLifecycleCubit() => DocumentDetailCubit(
        id,
        library.loadDocumentDetail,
        library.renameDocument,
        library.moveDocument,
        library.toggleFavourite,
        library.archiveDocument,
        library.restoreDocument,
        library.duplicateDocument,
        library.purgeDocument,
        moveToTrash: library.moveDocumentToTrash,
        loadFolderOptions: library.loadFolderOptions,
      );

      return MultiBlocProvider(
        providers: [
          BlocProvider(create: (_) => createViewerCubit()..load()),
          BlocProvider(create: (_) => createLifecycleCubit()..load()),
        ],
        child: Builder(
          builder: (context) => _viewerScreen(
            context,
            id,
            library: library,
            sharing: sharing,
            editing: editing,
            documentFiles: documentFiles,
            useDedicatedCompressRoute: useDedicatedCompressRoute,
          ),
        ),
      );
    },
    documentEdit: (_, id) => PlaceholderScreen('Edit ${id.value}'),
  );
}

/// The viewer for [id], over the cubits provided above [context].
Widget _viewerScreen(
  BuildContext context,
  DocumentId id, {
  required LibraryModule library,
  required SharingModule sharing,
  required PdfEditingModule editing,
  required DocumentFileResolver documentFiles,
  required bool useDedicatedCompressRoute,
}) {
  final viewerCubit = context.read<ViewerCubit>();
  final lifecycleCubit = context.read<DocumentDetailCubit>();

  Future<void> runLifecycle(DocumentLifecycleAction action) async {
    final document = viewerCubit.state.document;
    if (document == null) return;

    final before = lifecycleCubit.state;
    final result = await runDocumentLifecycleAction(
      context,
      cubit: lifecycleCubit,
      document: document,
      action: action,
    );
    if (!context.mounted) return;

    // The Details screen shows a failed action itself. Here nothing else
    // would: a rename to a name already taken would close its dialog and leave
    // the user with no sign that it was refused.
    final after = lifecycleCubit.state;
    final message = after.message;
    if (!identical(before, after) && !result.changed && message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }

    final opened = result.openedDocument;
    if (opened != null) {
      context.pushReplacement(AppRoutes.documentView(opened.id));
      return;
    }
    if (result.unavailable) {
      context.pop();
      return;
    }
    if (result.changed) await viewerCubit.refreshMetadata();
  }

  return ViewerScreen(
    // The rendering surface comes from here rather than from the screen:
    // it is a plugin-backed widget, and a screen that built its own could
    // be neither previewed nor tested.
    surfaceBuilder:
        (
          context, {
          required filePath,
          required password,
          required page,
          required onPageChanged,
        }) => KeyedSubtree(
          key: ViewerKeys.pageView,
          child: _PdfPageSurface(
            filePath: filePath,
            password: password,
            page: page,
            onPageChanged: onPageChanged,
          ),
        ),
    onBack: () => context.pop(),
    onShare: () => openShareSheet(context, sharing, id),
    onShowDetails: () async {
      final recordUnavailable = await context.push<bool>(
        AppRoutes.documentDetail(id),
      );
      if (!context.mounted) return;

      // Detail owns the mutation and reports an unavailable record
      // explicitly. Close this Viewer from that result instead of also
      // waiting for a metadata emission: combining both signals creates
      // two competing navigation paths on slower devices.
      if (recordUnavailable == true) {
        context.pop();
        return;
      }

      await viewerCubit.refreshMetadata();
    },
    // Printing goes straight to the system dialogue rather than through the
    // sheet: the viewer's print control names the action exactly, and an
    // intermediate sheet asking "print?" would be a step with one option.
    onAction: (action) {
      switch (action) {
        case ViewerDocumentAction.details:
          // Handled by [onShowDetails] so Viewer can refresh afterwards.
          break;
        case ViewerDocumentAction.rename:
          runLifecycle(DocumentLifecycleAction.rename);
        case ViewerDocumentAction.move:
          runLifecycle(DocumentLifecycleAction.move);
        case ViewerDocumentAction.duplicate:
          runLifecycle(DocumentLifecycleAction.duplicate);
        case ViewerDocumentAction.archive:
          runLifecycle(DocumentLifecycleAction.archive);
        case ViewerDocumentAction.restore:
          runLifecycle(DocumentLifecycleAction.restore);
        case ViewerDocumentAction.moveToTrash:
          runLifecycle(DocumentLifecycleAction.moveToTrash);
        case ViewerDocumentAction.print:
          printDocument(context, sharing, id);
        case ViewerDocumentAction.compress:
          if (useDedicatedCompressRoute) {
            unawaited(_openCompressionRoute(context, id, viewerCubit));
          } else {
            unawaited(
              _openEditorAndRefresh(
                context,
                editing,
                documentFiles,
                id,
                viewerCubit,
                documentReader: library.documentReader,
                initialOperation: PdfEditOperation.compress,
              ),
            );
          }
        case ViewerDocumentAction.split:
          unawaited(
            _openEditorAndRefresh(
              context,
              editing,
              documentFiles,
              id,
              viewerCubit,
              documentReader: library.documentReader,
              initialOperation: PdfEditOperation.split,
            ),
          );
        case ViewerDocumentAction.watermark:
          unawaited(
            _openEditorAndRefresh(
              context,
              editing,
              documentFiles,
              id,
              viewerCubit,
              documentReader: library.documentReader,
              initialOperation: PdfEditOperation.watermark,
            ),
          );
        case ViewerDocumentAction.protection:
          unawaited(
            _openEditorAndRefresh(
              context,
              editing,
              documentFiles,
              id,
              viewerCubit,
              documentReader: library.documentReader,
              initialOperation: PdfEditOperation.protect,
            ),
          );
        case ViewerDocumentAction.forgetPassword:
          viewerCubit.forgetPassword();
        case ViewerDocumentAction.pageManagement:
          unawaited(
            _openEditorAndRefresh(
              context,
              editing,
              documentFiles,
              id,
              viewerCubit,
              documentReader: library.documentReader,
            ),
          );
      }
    },
  );
}

/// Refreshes viewer metadata after an editor route that may mutate the source.
Future<void> _openEditorAndRefresh(
  BuildContext context,
  PdfEditingModule editing,
  DocumentFileResolver documentFiles,
  DocumentId id,
  ViewerCubit viewerCubit, {
  required DocumentReader documentReader,
  PdfEditOperation? initialOperation,
}) async {
  await openEditor(
    context,
    editing,
    documentFiles,
    id,
    documentReader: documentReader,
    initialOperation: initialOperation,
  );
  if (!context.mounted) return;
  await viewerCubit.refreshMetadata();
}

/// Opens the dedicated compression route and applies its typed completion.
Future<void> _openCompressionRoute(
  BuildContext context,
  DocumentId sourceId,
  ViewerCubit viewerCubit,
) async {
  final route = CompressPdfRoute(documentId: sourceId);
  final completion = await context.push<CompressPdfCompletion>(route.location);
  if (!context.mounted || completion == null) return;

  switch (completion.kind) {
    case CompressPdfCompletionKind.openCopy:
      await context.push<void>(AppRoutes.documentView(completion.documentId));
      break;
    case CompressPdfCompletionKind.refreshOriginal:
      await viewerCubit.refreshMetadata();
      break;
  }
}

/// Opens the PDF editor for [id].
///
/// A nested navigator route, like the imported-page review: the editor carries
/// selection state the router has no place holding, and it returns to the
/// viewer the user opened it from.
Future<void> openEditor(
  BuildContext context,
  PdfEditingModule editing,
  DocumentFileResolver documentFiles,
  DocumentId id, {
  required DocumentReader documentReader,
  PdfEditOperation? initialOperation,
}) async {
  final available = await documentReader.query();
  if (!context.mounted) return;
  final mergeCandidates = [
    for (final document in available.valueOrNull ?? const <Document>[])
      if (document.id != id && !document.isArchived) document,
  ];

  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (routeContext) => BlocProvider(
        create: (_) =>
            PdfEditCubit(id, editing.useCases, documentFiles)..load(),
        child: Builder(
          builder: (screenContext) {
            final path = screenContext.watch<PdfEditCubit>().state.filePath;

            return PdfEditScreen(
              initialOperation: initialOperation,
              mergeCandidates: mergeCandidates,
              // The real thumbnail is a rendered PDF page. Supplied here rather
              // than by the screen, because rendering is plugin-backed and a
              // screen that built its own could be neither previewed nor tested.
              // Until the page renders, the placeholder is the mist underlay
              // a blank paper sheet uses; the page itself renders unchanged.
              thumbnailBuilder: (context, index) => path == null
                  ? ColoredBox(color: context.tokens.mist)
                  : PdfDocumentViewBuilder.file(
                      path,
                      builder: (context, document) => document == null
                          ? ColoredBox(color: context.tokens.mist)
                          : PdfPageView(
                              document: document,
                              pageNumber: index + 1,
                            ),
                    ),
              onClose: () => Navigator.of(routeContext).pop(),
              onDone: () {
                Navigator.of(routeContext).pop();
                context.go(AppRoutes.home);
              },
              onDerived: (document) {
                Navigator.of(routeContext).pop();
                context.pushReplacement(AppRoutes.documentView(document.id));
              },
            );
          },
        ),
      ),
    ),
  );
}

/// Opens the share options for [id] as a modal bottom sheet.
///
/// The document is read first so the sheet can say what it is about to share
/// and disable the text option when there is nothing to share — both of which
/// are decisions the sheet renders rather than makes.
Future<void> openShareSheet(
  BuildContext context,
  SharingModule sharing,
  DocumentId id,
) async {
  final found = await sharing.documentReader.findById(id);
  if (!context.mounted) return;

  final document = found.valueOrNull;
  if (document == null) {
    report(context, 'That document could not be opened.');
    return;
  }

  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => BlocProvider(
      create: (_) => ShareCubit(
        id,
        sharing.sharePdf,
        sharing.shareImages,
        sharing.printDocument,
        sharing.export,
        initial: ShareState.initial(
          title: document.title,
          pageCount: document.pageCount,
        ),
      ),
      child: ShareOptionsSheet(
        // Dismissed once the system has the content: leaving the sheet up
        // behind the share sheet would leave the user looking at options for
        // something they have already sent.
        onDone: (state) {
          Navigator.of(sheetContext).pop();
          final confirmation = state.exportConfirmation;
          if (confirmation != null) report(context, confirmation);
        },
      ),
    ),
  );
}

/// Prints [id], reporting a failure rather than swallowing it.
Future<void> printDocument(
  BuildContext context,
  SharingModule sharing,
  DocumentId id,
) async {
  final result = await sharing.printDocument(id);
  if (!context.mounted) return;

  if (result case Failed(:final failure)) {
    report(context, failure.presentation.message);
  }
}

/// The PDF pages, kept on the page the viewer asks for.
///
/// A widget with state because moving the renderer needs a controller, and a
/// controller has to outlive the rebuilds that every page change causes.
/// Without one the page number typed into "jump to page" changed the
/// indicator and nothing else.
class _PdfPageSurface extends StatefulWidget {
  const _PdfPageSurface({
    required this.filePath,
    required this.password,
    required this.page,
    required this.onPageChanged,
  });

  final String filePath;
  final String? password;
  final int page;
  final ValueChanged<int> onPageChanged;

  @override
  State<_PdfPageSurface> createState() => _PdfPageSurfaceState();
}

class _PdfPageSurfaceState extends State<_PdfPageSurface> {
  final _controller = PdfViewerController();

  /// Whether the renderer has laid its pages out and can be moved.
  bool _laidOut = false;

  /// A jump asked for before the renderer could act on it.
  int? _pendingPage;

  bool get _canMove => _laidOut && _controller.isReady;

  void _jumpTo(int page) {
    if (!_canMove) {
      // Kept for when the pages are laid out, rather than dropped.
      _pendingPage = page;
      return;
    }
    unawaited(_controller.goToPage(pageNumber: page));
  }

  void _onReady(PdfDocument document, PdfViewerController controller) {
    _laidOut = true;

    final pending = _pendingPage;
    _pendingPage = null;
    if (pending != null) unawaited(controller.goToPage(pageNumber: pending));
  }

  @override
  Widget build(BuildContext context) => ViewerPageSync(
    page: widget.page,
    shownPage: () => _canMove ? _controller.pageNumber : null,
    onJump: _jumpTo,
    child: PdfViewer.file(
      widget.filePath,
      controller: _controller,
      passwordProvider: () => widget.password,
      // The renderer paints each page on its own white face; only
      // the canvas and the page edge follow the theme: paper
      // behind, a hairline instead of a blurred drop shadow.
      params: PdfViewerParams(
        backgroundColor: context.tokens.paper,
        pageDropShadow: BoxShadow(
          color: context.tokens.hairline,
          spreadRadius: 1,
        ),
        onViewerReady: _onReady,
        onPageChanged: (page) => widget.onPageChanged(page ?? 1),
      ),
    ),
  );
}
