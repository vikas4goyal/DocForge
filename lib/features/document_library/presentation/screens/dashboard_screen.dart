/// The dashboard: the library folder, as the user's own folder.
library;

import 'dart:math' as math;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/core/formatting/display_formatting.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/app_section_header.dart';
import 'package:doc_scanly/core/widgets/app_state_views.dart';
import 'package:doc_scanly/features/document_library/domain/library_display_density.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_cubit.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_state.dart';
import 'package:doc_scanly/features/document_library/presentation/library_dashboard_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/library_grid_layout.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/dashboard_grid_tile.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/document_thumbnail.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/library_move_destination_sheet.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// What the dashboard can start.
@immutable
class DashboardActions {
  /// Creates the action set.
  const DashboardActions({
    required this.onOpenDocument,
    required this.onCreateFolder,
    required this.onImportPdf,
    this.onOpenFavourites,
    this.onOpenArchive,
    this.onOpenTrash,
  });

  /// Opens a document.
  final void Function(Document document) onOpenDocument;

  /// Creates a folder in the open folder.
  final void Function(String name) onCreateFolder;

  /// Brings an external PDF into the open folder.
  final VoidCallback onImportPdf;

  /// Opens favourites.
  final VoidCallback? onOpenFavourites;

  /// Opens Archive.
  final VoidCallback? onOpenArchive;

  /// Opens recoverable Trash.
  final VoidCallback? onOpenTrash;
}

/// Browses the library folder.
///
/// Only this folder and its descendants are reachable. That is the line between
/// a document application and a file manager, and it is drawn here as well as
/// in the path type: nothing on this screen can address anything outside it.
class DashboardScreen extends StatelessWidget {
  /// Creates the dashboard.
  const DashboardScreen({
    required this.actions,
    super.key,
    this.thumbnails,
    this.onLibraryRefresh,
    this.libraryRefreshKey,
  });

  /// What each control does.
  final DashboardActions actions;

  /// Lazily resolves bounded first-page previews for visible documents.
  final DocumentThumbnailSource? thumbnails;

  /// Reconciles externally changed storage before the Cubit reloads its index.
  final Future<void> Function()? onLibraryRefresh;

  /// Optional platform-specific key for the pull-to-refresh control.
  final Key? libraryRefreshKey;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<DashboardCubit, DashboardState>(
      builder: (context, state) {
        final cubit = context.read<DashboardCubit>();

        return Scaffold(
          key: DashboardKeys.screen,
          appBar: AppBar(
            title: Text(
              state.selectionMode
                  ? '${state.selectedCount} selected'
                  : 'DocScanly',
            ),
            actions: [
              if (state.selectionMode)
                IconButton(
                  key: DashboardKeys.selectionCancel,
                  tooltip: 'Cancel selection',
                  onPressed: state.isBulkWorking ? null : cubit.cancelSelection,
                  icon: const Icon(Icons.close),
                )
              else ...[
                PopupMenuButton<LibraryDisplayDensity>(
                  key: DashboardKeys.displaySizeMenu,
                  tooltip: 'Thumbnail size',
                  initialValue: state.displayDensity,
                  onSelected: cubit.setDisplayDensity,
                  icon: Icon(
                    state.displayDensity == LibraryDisplayDensity.small
                        ? Icons.grid_view_rounded
                        : Icons.view_module_outlined,
                  ),
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      key: DashboardKeys.displaySizeLarge,
                      value: LibraryDisplayDensity.large,
                      child: Text('Large thumbnails'),
                    ),
                    PopupMenuItem(
                      key: DashboardKeys.displaySizeSmall,
                      value: LibraryDisplayDensity.small,
                      child: Text('Small thumbnails'),
                    ),
                  ],
                ),
                if (state.documents.isNotEmpty)
                  IconButton(
                    key: DashboardKeys.selectButton,
                    tooltip: 'Select documents',
                    onPressed: cubit.enterSelection,
                    icon: const Icon(Icons.checklist_rounded),
                  ),
                IconButton(
                  key: DashboardKeys.createFolderButton,
                  tooltip: 'New folder',
                  onPressed: () => _promptForFolder(context, cubit),
                  icon: const Icon(Icons.create_new_folder_outlined),
                ),
                IconButton(
                  key: DashboardKeys.importPdfButton,
                  tooltip: 'Import PDF',
                  onPressed: actions.onImportPdf,
                  icon: const Icon(Icons.file_open_outlined),
                ),
              ],
            ],
          ),
          body: SafeArea(
            child: RefreshIndicator(
              key: libraryRefreshKey,
              onRefresh: () async {
                await onLibraryRefresh?.call();
                await cubit.load();
              },
              child: CustomScrollView(
                key: DashboardKeys.scrollView,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: _SearchField(state: state, cubit: cubit),
                  ),
                  if (state.selectionMode)
                    // Pinned: selection usually starts on a document further
                    // down, where an unpinned toolbar is out of sight.
                    PinnedHeaderSliver(
                      child: ColoredBox(
                        color: context.tokens.paper,
                        child: _SelectionToolbar(state: state, cubit: cubit),
                      ),
                    ),
                  if (!state.isSearching && !state.isAtRoot)
                    SliverToBoxAdapter(
                      child: _Breadcrumb(state: state, cubit: cubit),
                    ),
                  if (state.isAtRoot && !state.isSearching)
                    SliverToBoxAdapter(
                      child: _Collections(state: state, actions: actions),
                    ),
                  if (state.showsRecents)
                    SliverToBoxAdapter(
                      child: _Recents(
                        state: state,
                        actions: actions,
                        thumbnails: thumbnails,
                      ),
                    ),
                  _Body(state: state, actions: actions, thumbnails: thumbnails),
                  if (!state.isSearching)
                    SliverToBoxAdapter(child: _StorageSummary(state: state)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Asks for a folder name and creates it.
  Future<void> _promptForFolder(
    BuildContext context,
    DashboardCubit cubit,
  ) async {
    var name = '';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: DashboardKeys.createFolderDialog,
        title: const Text('New folder'),
        content: TextField(
          key: DashboardKeys.createFolderField,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: LibrarySemantics.nameField,
          ),
          onChanged: (value) => name = value,
          onSubmitted: (_) => Navigator.of(dialogContext).pop(true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: DashboardKeys.createFolderConfirm,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Create'),
          ),
        ],
      ),
    );

    // Validation is the use case's, not the dialog's: a name the filesystem
    // will refuse has to be refused the same way wherever it is entered.
    if (confirmed ?? false) actions.onCreateFolder(name);
  }
}

class _Collections extends StatelessWidget {
  const _Collections({required this.state, required this.actions});

  final DashboardState state;
  final DashboardActions actions;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tokens.spacing;
    // Grows with the text scale so the chips are never clipped vertically.
    final height = MediaQuery.textScalerOf(context).scale(56);
    return Semantics(
      label: 'Collections',
      child: SizedBox(
        key: DashboardKeys.collections,
        height: height,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: spacing.l - spacing.xs),
          children: [
            _CollectionChip(
              key: DashboardKeys.favouritesCollection,
              icon: Icons.star_outline,
              label: 'Favourites',
              count: state.favouritesCount,
              onTap: actions.onOpenFavourites,
            ),
            _CollectionChip(
              key: DashboardKeys.archiveCollection,
              icon: Icons.archive_outlined,
              label: 'Archive',
              count: state.archiveCount,
              onTap: actions.onOpenArchive,
            ),
            _CollectionChip(
              key: DashboardKeys.trashCollection,
              icon: Icons.delete_outline,
              label: 'Trash',
              count: state.trashCount,
              onTap: actions.onOpenTrash,
            ),
          ],
        ),
      ),
    );
  }
}

class _CollectionChip extends StatelessWidget {
  const _CollectionChip({
    required this.icon,
    required this.label,
    required this.count,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: EdgeInsets.all(tokens.spacing.xs),
      child: ActionChip(
        avatar: Icon(icon, size: 18, color: tokens.slate),
        label: Text('$label ($count)'),
        onPressed: onTap,
      ),
    );
  }
}

/// Searches across the whole library.
class _SearchField extends StatefulWidget {
  const _SearchField({required this.state, required this.cubit});

  final DashboardState state;
  final DashboardCubit cubit;

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.state.query,
  );

  @override
  void didUpdateWidget(covariant _SearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.state.query) {
      _controller.value = TextEditingValue(
        text: widget.state.query,
        selection: TextSelection.collapsed(offset: widget.state.query.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final gutter = tokens.spacing.gutterFor(MediaQuery.sizeOf(context).width);
    final shape = OutlineInputBorder(
      borderRadius: tokens.radii.containerRadius,
      borderSide: BorderSide.none,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        gutter,
        tokens.spacing.s,
        gutter,
        tokens.spacing.s,
      ),
      child: Semantics(
        textField: true,
        label: 'Search documents and folders',
        child: TextField(
          key: DashboardKeys.searchField,
          controller: _controller,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search documents and folders',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: widget.state.isSearching
                ? IconButton(
                    key: DashboardKeys.searchClear,
                    tooltip: 'Clear search',
                    onPressed: widget.cubit.clearSearch,
                    icon: const Icon(Icons.cancel_rounded),
                  )
                : null,
            // The mist search input (r16); focus takes the accent edge.
            filled: true,
            fillColor: tokens.mist,
            border: shape,
            enabledBorder: shape,
            focusedBorder: shape.copyWith(
              borderSide: BorderSide(color: tokens.accent, width: 2),
            ),
            isDense: true,
          ),
          onChanged: widget.cubit.search,
        ),
      ),
    );
  }
}

class _SelectionToolbar extends StatelessWidget {
  const _SelectionToolbar({required this.state, required this.cubit});

  final DashboardState state;
  final DashboardCubit cubit;

  @override
  Widget build(BuildContext context) {
    final outcome = state.bulkOutcome;
    final failed = outcome?.failed.length ?? 0;
    final verb = switch (state.bulkAction) {
      DashboardBulkAction.move => 'moved',
      DashboardBulkAction.archive => 'archived',
      DashboardBulkAction.trash => 'moved to Trash',
      null => 'updated',
    };
    // A move that fails usually fails for one reason (a name already taken
    // at the destination); saying which is what lets the user fix it.
    final reason = failed == 0
        ? null
        : outcome!.failed.first.failure.presentation.message;
    final tokens = context.tokens;
    final gutter = tokens.spacing.gutterFor(MediaQuery.sizeOf(context).width);
    // A quiet mist band: selection mode may use the accent, but its actions
    // stay text buttons so nothing on the band shouts.
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, tokens.spacing.s),
      child: Material(
        key: DashboardKeys.selectionToolbar,
        color: tokens.mist,
        borderRadius: tokens.radii.containerRadius,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spacing.m,
            vertical: tokens.spacing.xs,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (failed > 0)
                Semantics(
                  liveRegion: true,
                  label:
                      '$failed selected documents could not be $verb. '
                      'Retry available.',
                  child: Padding(
                    padding: EdgeInsets.only(top: tokens.spacing.s),
                    child: Text(
                      key: DashboardKeys.bulkPartialFailure,
                      '$failed could not be $verb and remain selected. $reason',
                      style: AppTypography.supporting(
                        context,
                      )?.copyWith(color: tokens.danger),
                    ),
                  ),
                ),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: tokens.spacing.xs,
                children: [
                  TextButton(
                    key: DashboardKeys.selectAll,
                    onPressed: state.isBulkWorking ? null : cubit.selectAll,
                    child: Semantics(
                      label: 'Select all documents',
                      child: const Text('Select all'),
                    ),
                  ),
                  TextButton.icon(
                    key: DashboardKeys.bulkArchive,
                    onPressed: state.isBulkWorking || state.selectedCount == 0
                        ? null
                        : cubit.archiveSelected,
                    icon: const Icon(Icons.archive_outlined),
                    label: Semantics(
                      label: 'Archive selected documents',
                      child: const Text('Archive'),
                    ),
                  ),
                  TextButton.icon(
                    key: DashboardKeys.bulkMove,
                    onPressed: state.isBulkWorking || state.selectedCount == 0
                        ? null
                        : () => _chooseMoveDestination(context),
                    icon: const Icon(Icons.drive_file_move_outline),
                    label: Semantics(
                      label: LibrarySemantics.moveSelectedDocuments,
                      excludeSemantics: true,
                      child: const Text('Move'),
                    ),
                  ),
                  TextButton.icon(
                    key: DashboardKeys.bulkTrash,
                    onPressed: state.isBulkWorking || state.selectedCount == 0
                        ? null
                        : () => _confirmTrash(context),
                    icon: const Icon(Icons.delete_outline),
                    label: Semantics(
                      label: 'Move selected documents to Trash',
                      child: const Text('Trash'),
                    ),
                  ),
                  if (failed > 0)
                    TextButton(
                      onPressed: state.isBulkWorking
                          ? null
                          : cubit.retrySelected,
                      child: const Text('Try again'),
                    ),
                  if (state.isBulkWorking)
                    Padding(
                      padding: EdgeInsets.only(left: tokens.spacing.s),
                      child: const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _chooseMoveDestination(BuildContext context) async {
    final count = state.selectedCount;
    final destination = await showMoveDestinationSheet(
      context,
      title: count == 1 ? 'Move 1 document' : 'Move $count documents',
      load: cubit.loadSelectionMoveDestinations,
    );
    if (destination != null) await cubit.moveSelected(destination);
  }

  Future<void> _confirmTrash(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Move ${state.selectedCount} to Trash?'),
        content: const Text(
          'These documents will leave active folders and can be restored from Trash.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: DashboardKeys.bulkTrashConfirm,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await cubit.trashSelected(confirmed: true);
  }
}

/// The path from the library root to the open folder.
class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({required this.state, required this.cubit});

  final DashboardState state;
  final DashboardCubit cubit;

  @override
  Widget build(BuildContext context) {
    final crumbs = state.breadcrumb;
    final tokens = context.tokens;
    final gutter = tokens.spacing.gutterFor(MediaQuery.sizeOf(context).width);

    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(48),
      child: ListView.separated(
        key: DashboardKeys.breadcrumb,
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter - tokens.spacing.s),
        itemCount: crumbs.length,
        separatorBuilder: (_, _) =>
            Icon(Icons.chevron_right, size: 16, color: tokens.slate),
        itemBuilder: (context, index) {
          final isLast = index == crumbs.length - 1;

          return Center(
            child: TextButton(
              key: index == 0 ? DashboardKeys.breadcrumbRoot : null,
              // The root crumb is index 0 and names the library itself, so a
              // path of n segments is the crumb list minus that one.
              onPressed: isLast
                  ? null
                  : () => cubit.openPath(state.path.sublist(0, index)),
              child: Text(crumbs[index]),
            ),
          );
        },
      ),
    );
  }
}

/// The most recently modified documents, from anywhere in the library.
class _Recents extends StatelessWidget {
  const _Recents({
    required this.state,
    required this.actions,
    required this.thumbnails,
  });

  final DashboardState state;
  final DashboardActions actions;
  final DocumentThumbnailSource? thumbnails;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final gutter = tokens.spacing.gutterFor(MediaQuery.sizeOf(context).width);
    final scaler = MediaQuery.textScalerOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSectionHeader(
          title: 'Recent',
          padding: EdgeInsets.fromLTRB(
            gutter,
            tokens.spacing.s,
            gutter,
            tokens.spacing.s,
          ),
        ),
        SizedBox(
          // Two title lines beside the page; grows with the text scale.
          height: tokens.spacing.l + math.max(48, scaler.scale(40)),
          child: Semantics(
            label: 'Recently modified documents',
            child: ListView.separated(
              key: DashboardKeys.recents,
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: gutter),
              itemCount: state.recents.length,
              separatorBuilder: (_, _) => SizedBox(width: tokens.spacing.s),
              itemBuilder: (context, index) {
                final document = state.recents[index];
                return _RecentDocument(
                  document: document,
                  thumbnails: thumbnails,
                  onTap: () => actions.onOpenDocument(document),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _RecentDocument extends StatelessWidget {
  const _RecentDocument({
    required this.document,
    required this.onTap,
    required this.thumbnails,
  });

  final Document document;
  final VoidCallback onTap;
  final DocumentThumbnailSource? thumbnails;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    // A mist container holding the document's first page as a paper sheet.
    return Semantics(
      button: true,
      label: DisplayFormatting.documentSemanticsLabel(document),
      child: ExcludeSemantics(
        child: Material(
          color: tokens.mist,
          borderRadius: tokens.radii.containerRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: DashboardKeys.recentDocument(document.id.value),
            onTap: onTap,
            child: SizedBox(
              width: 168,
              child: Padding(
                padding: EdgeInsets.all(tokens.spacing.s),
                child: Row(
                  children: [
                    DocumentThumbnail(
                      document: document,
                      thumbnails: thumbnails,
                      width: 36,
                      height: 48,
                    ),
                    SizedBox(width: tokens.spacing.s),
                    Expanded(
                      child: Text(
                        document.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.itemTitle(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The folders and documents, or whatever stands in for them.
class _Body extends StatelessWidget {
  const _Body({
    required this.state,
    required this.actions,
    required this.thumbnails,
  });

  final DashboardState state;
  final DashboardActions actions;
  final DocumentThumbnailSource? thumbnails;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DashboardCubit>();

    if (state.status == DashboardStatus.failure) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: AppErrorView(
          key: DashboardKeys.errorView,
          failure: state.failure ?? const Failure.unexpected(),
          retryKey: DashboardKeys.errorRetryButton,
          onRetry: cubit.load,
        ),
      );
    }

    if (state.isLoading) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: AppLoadingIndicator(key: DashboardKeys.loadingIndicator),
      );
    }

    if (state.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: AppEmptyState(
          key: DashboardKeys.emptyState,
          icon: state.isSearching
              ? Icons.search_off
              : Icons.folder_open_outlined,
          title: state.isSearching ? 'No matches' : 'Nothing here yet',
          message: state.isSearching
              ? 'No results for “${state.query.trim()}”. Clear search to show '
                    'all documents and folders.'
              : 'Create a PDF or import one to get started. '
                    'Everything you save lives in a folder you can also open '
                    'from your files app.',
        ),
      );
    }

    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.of(context);
        final textScale = media.textScaler.scale(16) / 16;
        final columns = LibraryGridLayout.columnsFor(
          availableWidth: constraints.crossAxisExtent,
          textScale: textScale,
          density: state.displayDensity,
        );
        return SliverPadding(
          // The cards carry their own inner inset, so the grid's edge sits
          // one step inside the gutter and the pages line up with the search
          // field above them.
          padding: EdgeInsets.symmetric(
            horizontal:
                context.tokens.spacing.gutterFor(constraints.crossAxisExtent) -
                context.tokens.spacing.s,
            vertical: context.tokens.spacing.s,
          ),
          sliver: SliverGrid(
            key: DashboardKeys.contentGrid,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: LibraryGridLayout.spacing,
              mainAxisSpacing: LibraryGridLayout.spacing,
              mainAxisExtent: LibraryGridLayout.tileExtentFor(
                state.displayDensity,
              ),
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              if (index < state.folders.length) {
                final folder = state.folders[index];
                return DashboardFolderGridTile(
                  folder: folder,
                  onTap: () => cubit.openPath(folder.path),
                  onRename: () => _renameFolder(context, cubit, folder.path),
                  onTrash: () =>
                      _moveFolderToTrash(context, cubit, folder.path),
                  onMove: () => _moveFolder(context, cubit, folder.path),
                );
              }

              final document = state.documents[index - state.folders.length];
              final selected = state.isSelected(document.id);
              return DashboardDocumentGridTile(
                document: document,
                selected: selected,
                thumbnails: thumbnails,
                onLongPress: () => cubit.enterSelection(document.id),
                onTap: state.selectionMode
                    ? () => cubit.toggleSelection(document.id)
                    : () => actions.onOpenDocument(document),
              );
            }, childCount: state.folders.length + state.documents.length),
          ),
        );
      },
    );
  }

  Future<void> _renameFolder(
    BuildContext context,
    DashboardCubit cubit,
    List<String> path,
  ) async {
    final name = path.last;
    var newName = name;
    // Captured before the dialog: closing any route reloads Home, which
    // replaces the grid while it loads and unmounts the tile this was opened
    // from. Giving up on an unmounted context here would drop the rename.
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: DashboardKeys.renameFolderDialog,
        title: Text('Rename $name'),
        content: TextFormField(
          key: DashboardKeys.renameFolderField,
          autofocus: true,
          initialValue: name,
          decoration: const InputDecoration(
            labelText: LibrarySemantics.nameField,
          ),
          onChanged: (value) => newName = value,
          onFieldSubmitted: (_) => Navigator.pop(context, true),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: DashboardKeys.renameFolderConfirm,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    if (!(confirmed ?? false)) return;
    final result = await cubit.renameFolderPath(path, newName);
    if (!messenger.mounted || result.isSuccess) return;
    messenger.showSnackBar(
      SnackBar(content: Text(result.failureOrNull!.presentation.message)),
    );
  }

  Future<void> _moveFolder(
    BuildContext context,
    DashboardCubit cubit,
    List<String> path,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final destination = await showMoveDestinationSheet(
      context,
      title: 'Move ${path.last}',
      load: () => cubit.loadFolderMoveDestinations(path),
    );
    if (destination == null) return;
    final moved = await cubit.moveFolderPath(path, destination);
    if (!messenger.mounted) return;
    messenger.showSnackBar(
      moved.isFailure
          ? SnackBar(
              key: DashboardKeys.folderMoveFailure,
              content: Text(moved.failureOrNull!.presentation.message),
            )
          : SnackBar(
              content: Text(
                destination.isEmpty
                    ? 'Moved ${path.last} to Root'
                    : 'Moved ${path.last} to ${destination.last}',
              ),
            ),
    );
  }

  Future<void> _moveFolderToTrash(
    BuildContext context,
    DashboardCubit cubit,
    List<String> path,
  ) async {
    final name = path.last;
    final messenger = ScaffoldMessenger.of(context);
    final inspected = cubit.inspectFolderPath(path);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: DashboardKeys.trashConfirmDialog,
        title: Text('Move $name to Trash?'),
        content: FutureBuilder(
          future: inspected,
          builder: (context, snapshot) {
            final result = snapshot.data;
            if (result == null) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: context.tokens.spacing.m),
                  const Flexible(child: Text('Checking folder contents…')),
                ],
              );
            }
            if (result.isFailure) {
              return Text(result.failureOrNull!.presentation.message);
            }
            final inventory = result.valueOrNull!;
            return Text(
              '${inventory.fileCount} files and '
              '${inventory.folderCount} subfolders will move together. '
              'You can restore them for 30 days; after that they are '
              'permanently deleted.',
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FutureBuilder(
            future: inspected,
            builder: (context, snapshot) {
              final result = snapshot.data;
              if (result == null || result.isFailure) {
                return const FilledButton(
                  onPressed: null,
                  child: Text('Move to Trash'),
                );
              }
              return FilledButton(
                key: DashboardKeys.trashConfirm,
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Move to Trash'),
              );
            },
          ),
        ],
      ),
    );
    if (!(confirmed ?? false)) return;
    final moved = await cubit.trashFolderPath(path);
    if (!messenger.mounted) return;
    if (moved.isFailure) {
      messenger.showSnackBar(
        SnackBar(
          key: DashboardKeys.trashMoveFailure,
          content: Text(moved.failureOrNull!.presentation.message),
        ),
      );
      return;
    }
    final entry = moved.valueOrNull!;
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Moved to Trash'),
        // Leaves by itself, except for a screen-reader user, who needs longer
        // than its few seconds to reach Undo.
        persist: MediaQuery.accessibleNavigationOf(messenger.context),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => cubit.undoTrash(entry.id),
        ),
      ),
    );
  }
}

/// How much space the library occupies.
class _StorageSummary extends StatelessWidget {
  const _StorageSummary({required this.state});

  final DashboardState state;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final gutter = tokens.spacing.gutterFor(MediaQuery.sizeOf(context).width);
    return Semantics(
      label: LibrarySemantics.storageUsage(
        DisplayFormatting.fileSize(state.storageBytes),
      ),
      child: ExcludeSemantics(
        child: Padding(
          key: DashboardKeys.storageSummary,
          padding: EdgeInsets.fromLTRB(
            gutter,
            tokens.spacing.xs,
            gutter,
            tokens.spacing.m,
          ),
          child: Row(
            children: [
              Icon(Icons.sd_storage_outlined, size: 16, color: tokens.slate),
              SizedBox(width: tokens.spacing.s),
              Text(
                DisplayFormatting.fileSize(state.storageBytes),
                style: AppTypography.supporting(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
