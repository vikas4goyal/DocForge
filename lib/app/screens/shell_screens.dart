/// Builds Home: the tab shell, the dashboard inside it, and the import paths
/// that start from there.
library;

import 'dart:async';

import 'package:doc_scanly/app/creation_module.dart';
import 'package:doc_scanly/app/import_module.dart';
import 'package:doc_scanly/app/library_module.dart';
import 'package:doc_scanly/app/router/app_router.dart';
import 'package:doc_scanly/app/router/app_routes.dart';
import 'package:doc_scanly/app/screens/home_refresh.dart';
import 'package:doc_scanly/app/screens/screen_support.dart';
import 'package:doc_scanly/core/contracts/models/page_draft.dart';
import 'package:doc_scanly/core/contracts/models/scanned_page_bundle.dart';
import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/permissions/permission_service.dart';
import 'package:doc_scanly/features/app_shell/presentation/screens/app_tab_scaffold.dart';
import 'package:doc_scanly/features/document_import/domain/repositories/import_repository.dart';
import 'package:doc_scanly/features/document_import/presentation/cubit/import_cubit.dart';
import 'package:doc_scanly/features/document_import/presentation/cubit/import_state.dart';
import 'package:doc_scanly/features/document_import/presentation/import_keys.dart';
import 'package:doc_scanly/features/document_import/presentation/screens/import_options_sheet.dart';
import 'package:doc_scanly/features/document_import/presentation/widgets/shared_content_watcher.dart';
import 'package:doc_scanly/features/document_library/application/usecases/bulk_document_lifecycle.dart';
import 'package:doc_scanly/features/document_library/application/usecases/library_folder_usecases.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/screens/dashboard_screen.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Builds Home — the tab shell holding the dashboard and settings.
///
/// [library] backs the dashboard's contents and its folder creation.
/// [importing] supplies both import paths: the sheet the user opens deliberately
/// and the content another application shares into DocScanly. [creationFlow] is
/// where imported images land, so cropping and enhancement are available to them
/// — which the gallery scenario requires explicitly. [permissions] backs the
/// sheet's "open settings" escape hatch when access was refused.
///
/// [settings] is the already-built settings screen rather than another copy of
/// it, so the tab and the `/settings` route are the same screen.
///
/// [routeObserver] is how the dashboard learns that a route pushed over it has
/// popped. Without it, a document saved from the creation flow is written to
/// disk and never appears, because Home is built once and nothing rebuilds it.
ScreenBuilder buildHomeScreen({
  required LibraryModule library,
  required ImportModule importing,
  required CreationModule creationFlow,
  required PermissionService permissions,
  required ScreenBuilder settings,
  required HomeRefreshObserver routeObserver,
  Future<void> Function()? onLibraryRefresh,
  Key? libraryRefreshKey,
}) {
  // The provider is outermost so the Create button can read the open folder, and
  // so both import paths — the sheet the user opens and the content another
  // application shares in — can reload the dashboard when they finish. The
  // watcher still wraps the dashboard rather than a route that comes and goes,
  // so a share arriving while the user is deep in another flow is not dropped.
  return (context) => BlocProvider(
    create: (_) => DashboardCubit(
      store: library.publicStore,
      index: library.documents,
      inspectTrashCandidate: library.inspectTrashCandidate,
      moveFolderTreeToTrash: library.moveFolderTreeToTrash,
      restoreTrashEntry: library.restoreTrashEntry,
      renameLibraryFolder: library.renameLibraryFolder,
      loadTrash: library.loadTrash,
      bulkArchiveDocuments: BulkArchiveDocuments(library.archiveDocument.call),
      bulkTrashDocuments: BulkTrashDocuments(library.moveDocumentToTrash.call),
      loadDisplayDensity: library.loadDisplayDensity,
      saveDisplayDensity: library.saveDisplayDensity,
      bulkMoveDocuments: library.bulkMoveDocuments,
      moveLibraryFolder: library.moveLibraryFolder,
      loadMoveDestinations: library.loadMoveDestinations,
    )..load(),
    child: Builder(
      builder: (dashboardContext) => _TabShell(
        onCreate: () {
          // Read on tap, not on build: the open folder changes underneath.
          final route = CreateDocumentRoute(
            folders: dashboardContext.read<DashboardCubit>().state.path,
          );
          unawaited(context.push(route.location, extra: route));
        },
        onDashboardReselected: () {
          final cubit = dashboardContext.read<DashboardCubit>();
          if (cubit.state.isAtRoot && !cubit.state.isSearching) return;
          unawaited(cubit.openPath(const []));
        },
        dashboard: HomeRefreshListener(
          observer: routeObserver,
          // Saving a scan and reviewing imported pages both leave a route above
          // Home and both can change what the library holds. Home is built once
          // and kept alive, so without this the document is written and never
          // appears.
          onRefresh: () => unawaited(reloadDashboard(dashboardContext)),
          child: SharedContentWatcher(
            key: ImportKeys.sharedContentWatcher,
            takePending: importing.takePending,
            watchShared: importing.watchShared,
            onContent: (files) =>
                importShared(dashboardContext, files, importing, creationFlow),
            child: DashboardScreen(
              thumbnails: library.thumbnailSource,
              onLibraryRefresh: onLibraryRefresh,
              libraryRefreshKey: libraryRefreshKey,
              actions: DashboardActions(
                onOpenDocument: (document) =>
                    context.push(AppRoutes.documentView(document.id)),
                onCreateFolder: (name) => createFolder(
                  dashboardContext,
                  library.createLibraryFolder,
                  name,
                ),
                // Opened from the dashboard's own context rather than the
                // route's, because a completed import has to reload the
                // dashboard and only a descendant of its provider can reach it.
                onImportPdf: () => openImportSheet(
                  dashboardContext,
                  importing,
                  creationFlow,
                  permissions,
                ),
                onOpenFavourites: () => context.push(AppRoutes.favourites),
                onOpenArchive: () => context.push(AppRoutes.archive),
                onOpenTrash: () => context.push(AppRoutes.trash),
              ),
            ),
          ),
        ),
        settings: settings(context),
      ),
    ),
  );
}

/// The tab shell, holding whichever destination is selected.
///
/// Selection lives here rather than in the router because Create is an action
/// rather than a place: it pushes the page table above the shell, and the
/// destination the user was on stays selected underneath (`design.md` D10).
class _TabShell extends StatefulWidget {
  const _TabShell({
    required this.dashboard,
    required this.settings,
    required this.onCreate,
    required this.onDashboardReselected,
  });

  final Widget dashboard;
  final Widget settings;
  final VoidCallback onCreate;

  /// Called when Dashboard is tapped while it is already on screen.
  final VoidCallback onDashboardReselected;

  @override
  State<_TabShell> createState() => _TabShellState();
}

class _TabShellState extends State<_TabShell> {
  AppTab _tab = AppTab.dashboard;

  @override
  Widget build(BuildContext context) {
    return AppTabScaffold(
      tab: _tab,
      onTabSelected: (tab) {
        // Already there, so the tap means "take me to the top": the library
        // root. Coming back from Settings instead keeps the open folder.
        if (tab == AppTab.dashboard && _tab == tab) {
          widget.onDashboardReselected();
          return;
        }
        setState(() => _tab = tab);
      },
      onCreate: widget.onCreate,
      // Both destinations stay built, so switching away and back returns the
      // user to the folder they were in rather than to the library root.
      child: IndexedStack(
        index: _tab.index,
        children: [widget.dashboard, widget.settings],
      ),
    );
  }
}

/// Imports [files] handed to DocScanly by another application.
///
/// Goes straight to importing rather than showing the sources: the user already
/// chose what to send and where to send it, and asking them again would be a
/// question with one answer.
///
/// The one question that can still come up is a protected PDF's password,
/// which is asked in a sheet of its own.
Future<void> importShared(
  BuildContext context,
  List<SharedFile> files,
  ImportModule importing,
  CreationModule creationFlow,
) async {
  final cubit = ImportCubit(
    importing.gallery,
    importing.files,
    importing.importFiles,
    // A shared file is a private copy made for this import. Given back when
    // the import has finished with it, or the cache would keep every file
    // ever shared into the app.
    releaseSource: importing.releaseShared.call,
  );

  try {
    await cubit.fromShareSheet(files);
    if (!context.mounted) return;

    await askForSharedPasswords(context, cubit);
    if (!context.mounted) return;

    final state = cubit.state;
    final bundle = state.bundle;

    if (bundle != null) {
      // Review says nothing about the rest of the share, so a PDF that came
      // with the images, or a file that could not be imported, is reported
      // here or not at all.
      if (state.hasOutcomeToReport) report(context, state.outcomeMessage);
      await reviewImportedPages(context, bundle, creationFlow);
    } else if (state.imported.isNotEmpty) {
      report(context, state.outcomeMessage);
      if (state.imported.length == 1) {
        await context.push(AppRoutes.documentView(state.imported.single.id));
        return;
      }
      // Same reason as the import sheet: the dashboard is kept alive by the
      // tab shell and nothing else would rebuild it, so a document shared in
      // from another application would arrive invisibly.
      await reloadDashboard(context);
    } else if (state.message != null) {
      report(context, state.message!);
    }
  } finally {
    await cubit.close();
  }
}

/// Asks for the password of each protected PDF in a share, one at a time.
///
/// Returns once [cubit] has nothing left to ask and nothing still importing.
/// Does nothing when no file asked.
///
/// Public only so it can be tested without the rest of the application: a
/// protected PDF shared in from another application used to end here with no
/// prompt and no message, and nothing but a device showed it.
Future<void> askForSharedPasswords(
  BuildContext context,
  ImportCubit cubit,
) async {
  while (cubit.state.status == ImportStatus.awaitingPassword) {
    if (!context.mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      // Sized to its content and lifted clear of the keyboard, which opens
      // with the sheet because the password field takes focus.
      isScrollControlled: true,
      builder: (sheetContext) {
        final sheet = ModalRoute.of(sheetContext);
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: BlocProvider.value(
            value: cubit,
            child: ImportPasswordSheet(onFinished: () => _closeOwnSheet(sheet)),
          ),
        );
      },
    );

    // Reached with the question still open only when the sheet was swiped
    // away or dismissed by a tap outside it. That is an answer too: no.
    if (cubit.state.status == ImportStatus.awaitingPassword) {
      await cubit.cancelPassword();
    } else if (cubit.state.isImporting) {
      // Dismissed while the rest of the share was still importing. Waited
      // for, so what follows reports the outcome and not a half-way state.
      await cubit.stream.firstWhere(
        (state) => !state.isImporting,
        orElse: () => cubit.state,
      );
    }
  }
}

/// Closes the sheet shown on [sheet], and no other route.
///
/// [sheet] is the route the sheet was built in, read with `ModalRoute.of` from
/// the sheet's own builder.
///
/// An import closes its sheet when it finishes, which can be long after the
/// sheet opened — and a file shared into the app meanwhile opens a password
/// prompt above it. `Navigator.pop` closes whatever is on top, so the finished
/// import closed that prompt instead of its own sheet, and the prompt read
/// being closed as its file being declined.
///
/// Does nothing when the sheet has already gone, so one swiped away while its
/// import ran on does not take the screen underneath with it.
void _closeOwnSheet(Route<Object?>? sheet) {
  final navigator = sheet?.navigator;
  if (sheet == null || navigator == null || !sheet.isActive) return;

  if (sheet.isCurrent) {
    // On top, as it almost always is: the ordinary close, animation and all.
    navigator.pop();
  } else {
    navigator.removeRoute(sheet);
  }
}

/// Opens the import sources as a modal bottom sheet.
///
/// Images that come back are handed to the scanning flow's *review* step rather
/// than saved directly, which is what makes cropping and enhancement available
/// to them — the requirement the gallery scenario states explicitly.
Future<void> openImportSheet(
  BuildContext context,
  ImportModule importing,
  CreationModule creationFlow,
  PermissionService permissions,
) async {
  // The folder the user is looking at is where they expect an import to land.
  final folders = context.read<DashboardCubit>().state.path;

  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      // This sheet too closes itself when its import finishes, by which time a
      // shared file's password prompt may be open above it.
      final sheet = ModalRoute.of(sheetContext);
      return BlocProvider(
        create: (_) => ImportCubit(
          importing.gallery,
          importing.files,
          importing.importFiles,
          folders: folders,
        ),
        child: ImportOptionsSheet(
          onScan: () => _closeOwnSheet(sheet),
          onOpenSettings: permissions.openSettings,
          onReadyForReview: (bundle) {
            _closeOwnSheet(sheet);
            unawaited(
              reviewImportedPages(
                context,
                bundle,
                creationFlow,
                folders: folders,
              ),
            );
          },
          onNotice: (message) => report(context, message),
          onImported: (state) {
            _closeOwnSheet(sheet);
            report(context, state.outcomeMessage);
            if (state.imported.length == 1) {
              unawaited(
                context.push(AppRoutes.documentView(state.imported.single.id)),
              );
              return;
            }
            // The dashboard is built once and kept alive by the tab shell's
            // IndexedStack, so nothing rebuilds it when the sheet closes over
            // it. Without this the user is told "1 document imported" while
            // looking at a library that still appears empty, and it stays
            // that way until the application is relaunched.
            unawaited(reloadDashboard(context));
          },
        ),
      );
    },
  );
}

/// Opens the scanning flow at its review step, over [bundle].
///
/// The document is saved into [folders], relative to the library root. Content
/// shared from another application leaves it at the root.
///
/// A nested navigator route rather than a top-level one: the flow is transient
/// and carries state the router has no place holding, which is the same reason
/// the crop screen is pushed this way.
Future<void> reviewImportedPages(
  BuildContext context,
  ScannedPageBundle bundle,
  CreationModule creationFlow, {
  List<String> folders = const [],
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (routeContext) => CreationFlow(
      module: creationFlow,
      folders: folders,
      // Imported images arrive as pages with neither layer applied: they are
      // already whatever the user chose to photograph or save, and the crop
      // screen is there if they want one.
      initialPages: [
        for (final page in bundle.pages)
          PageDraft(id: page.id, originalImagePath: page.imagePath),
      ],
      onExit: () => Navigator.of(routeContext).pop(),
      onSaved: (document) {
        Navigator.of(routeContext).pop();
        unawaited(context.push(AppRoutes.documentView(document.id)));
      },
    ),
  ),
);

/// Reloads the dashboard so it shows what was just written.
///
/// The dashboard is created once, inside the tab shell's IndexedStack, and both
/// destinations stay built — which is what returns the user to the folder they
/// were in rather than to the library root. The cost of that is that nothing
/// rebuilds it when a sheet closes over it, so anything that adds a document
/// from outside the dashboard has to say so.
///
/// Safe to call from a context that has no [DashboardCubit] above it: an import
/// can also be started from a route where there is no dashboard to reload, and
/// that is not a failure.
Future<void> reloadDashboard(BuildContext context) async {
  final cubit = context.mounted
      ? context.findAncestorWidgetOfExactType<BlocProvider<DashboardCubit>>()
      : null;
  if (cubit == null || !context.mounted) return;

  await context.read<DashboardCubit>().load();
}

/// Creates a folder, reporting a refusal where the user can see it.
///
/// Validation lives in the use case rather than the dialog: a name the
/// filesystem will refuse has to be refused the same way wherever it is
/// entered.
Future<void> createFolder(
  BuildContext context,
  CreateLibraryFolder create,
  String name,
) async {
  final created = await create(
    name,
    parent: context.read<DashboardCubit>().state.path,
  );
  if (!context.mounted) return;

  switch (created) {
    case Success():
      await context.read<DashboardCubit>().load();
    case Failed(:final failure):
      report(context, failure.presentation.message);
  }
}
