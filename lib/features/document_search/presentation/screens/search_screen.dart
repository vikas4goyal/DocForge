/// The search screen and its result row.
library;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/formatting/display_formatting.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/app_state_views.dart';
import 'package:doc_scanly/features/document_search/domain/search_query.dart';
import 'package:doc_scanly/features/document_search/presentation/bloc/search_bloc.dart';
import 'package:doc_scanly/features/document_search/presentation/search_keys.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// Searches documents by title.
class SearchScreen extends StatefulWidget {
  /// Creates the search screen.
  const SearchScreen({
    required this.onOpenDocument,
    required this.folders,
    super.key,
  });

  /// Called when the user opens a result.
  final void Function(DocumentId id) onOpenDocument;

  /// The folders offered by the folder filter.
  final List<Folder> folders;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SearchBloc, SearchState>(
      builder: (context, state) {
        final bloc = context.read<SearchBloc>();
        final tokens = context.tokens;

        return Scaffold(
          key: SearchKeys.screen,
          appBar: AppBar(
            title: TextField(
              key: SearchKeys.inputField,
              controller: _controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: (term) => bloc.add(SearchTermChanged(term)),
              // The theme's mist input, r16. Focus shows as the caret rather
              // than an accent ring: the field is focused the whole time the
              // screen is open, and a permanent ring would spend the accent.
              decoration: InputDecoration(
                hintText: 'Search documents',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: tokens.spacing.l,
                  vertical: tokens.spacing.m,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: tokens.radii.containerRadius,
                  borderSide: BorderSide.none,
                ),
                prefixIcon: ExcludeSemantics(
                  child: Icon(Icons.search, color: tokens.slate),
                ),
                suffixIcon: state.canClear
                    ? IconButton(
                        key: SearchKeys.clearButton,
                        onPressed: () {
                          _controller.clear();
                          bloc.add(const SearchCleared());
                        },
                        icon: const Icon(
                          Icons.close,
                          semanticLabel: 'Clear search',
                        ),
                        tooltip: 'Clear search',
                      )
                    : null,
              ),
            ),
          ),
          body: SafeArea(
            child: Column(
              children: [
                _Filters(state: state, bloc: bloc, folders: widget.folders),
                const Divider(height: 1),
                Expanded(
                  child: _Results(
                    state: state,
                    bloc: bloc,
                    onOpenDocument: widget.onOpenDocument,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The folder and date filters.
class _Filters extends StatelessWidget {
  const _Filters({
    required this.state,
    required this.bloc,
    required this.folders,
  });

  final SearchState state;
  final SearchBloc bloc;
  final List<Folder> folders;

  @override
  Widget build(BuildContext context) {
    final selectedFolder = state.query.folderId;
    final spacing = context.tokens.spacing;
    final gutter = spacing.gutterFor(MediaQuery.sizeOf(context).width);

    return SizedBox(
      height: 56,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter, vertical: spacing.s),
        children: [
          Semantics(
            button: true,
            selected: selectedFolder != null,
            label: selectedFolder == null
                ? 'Filter by folder'
                : 'Filtered to one folder',
            child: ExcludeSemantics(
              child: PopupMenuButton<FolderId?>(
                key: SearchKeys.filterFolder,
                // Tapping the chip must open the menu, so the chip itself has
                // no handler — the menu button owns the gesture.
                onSelected: (id) => bloc.add(SearchFolderFilterChanged(id)),
                itemBuilder: (context) => [
                  const PopupMenuItem<FolderId?>(child: Text('All folders')),
                  for (final folder in folders)
                    PopupMenuItem<FolderId?>(
                      value: folder.id,
                      child: Text(folder.name),
                    ),
                ],
                child: Chip(
                  avatar: Icon(
                    Icons.folder_outlined,
                    size: 18,
                    color: context.tokens.slate,
                  ),
                  label: Text(
                    selectedFolder == null
                        ? 'Any folder'
                        : folders
                              .firstWhere(
                                (folder) => folder.id == selectedFolder,
                                orElse: () => folders.isEmpty
                                    ? _unknownFolder
                                    : folders.first,
                              )
                              .name,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(width: spacing.s),
          Semantics(
            button: true,
            selected: state.query.modifiedWithin != null,
            label: SearchSemantics.filterByDate,
            child: ExcludeSemantics(
              child: ActionChip(
                key: SearchKeys.filterDate,
                avatar: Icon(
                  Icons.event_outlined,
                  size: 18,
                  color: context.tokens.slate,
                ),
                label: Text(
                  state.query.modifiedWithin == null
                      ? 'Any date'
                      : 'Recent only',
                ),
                onPressed: () => bloc.add(
                  SearchDateFilterChanged(
                    // Toggles rather than opening a picker: the spec asks for a
                    // date filter, and a one-tap "recent" covers the common
                    // case without a modal for something the user is doing
                    // while typing.
                    modified: state.query.modifiedWithin == null
                        ? DateRange(
                            from: DateTime.now().toUtc().subtract(
                              const Duration(days: 30),
                            ),
                          )
                        : const DateRange(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Stands in when a filtered folder is no longer in the list.
  static final _unknownFolder = Folder(
    id: const FolderId('unknown'),
    name: 'Folder',
    createdAt: DateTime.utc(2026),
  );
}

/// Whichever of the screen's result states is current.
class _Results extends StatelessWidget {
  const _Results({
    required this.state,
    required this.bloc,
    required this.onOpenDocument,
  });

  final SearchState state;
  final SearchBloc bloc;
  final void Function(DocumentId id) onOpenDocument;

  @override
  Widget build(BuildContext context) {
    return switch (state.status) {
      SearchStatus.initial => const AppEmptyState(
        key: SearchKeys.initialState,
        title: 'Search your documents',
        message: 'Find a document by its name or by the text on its pages.',
        icon: Icons.search,
      ),
      SearchStatus.searching => const AppLoadingIndicator(
        key: SearchKeys.loadingIndicator,
        semanticsLabel: 'Searching',
      ),
      SearchStatus.empty => const AppEmptyState(
        key: SearchKeys.emptyState,
        title: 'Nothing matched',
        message:
            'Try a shorter term, or remove a filter to search more '
            'widely.',
        icon: Icons.search_off_outlined,
      ),
      SearchStatus.failure when state.failure != null => AppErrorView(
        key: SearchKeys.errorView,
        failure: state.failure!,
        retryKey: SearchKeys.errorRetryButton,
        onRetry: () => bloc.add(SearchTermChanged(state.query.term)),
      ),
      _ => Semantics(
        // Announced on change: a list that silently changes length tells a
        // screen-reader user nothing.
        liveRegion: true,
        label: state.resultCountLabel,
        child: ListView.separated(
          key: SearchKeys.resultsList,
          itemCount: state.results.length,
          separatorBuilder: (context, _) {
            final gutter = context.tokens.spacing.gutterFor(
              MediaQuery.sizeOf(context).width,
            );
            return Divider(height: 1, indent: gutter, endIndent: gutter);
          },
          itemBuilder: (context, index) => SearchResultRow(
            result: state.results[index],
            onTap: () => onOpenDocument(state.results[index].document.id),
          ),
        ),
      ),
    };
  }
}

/// One search result: a document whose title matched.
///
/// Shows the title and the usual document subtitle, keyed
/// `search_result_<documentId>` and announced as the title followed by the
/// subtitle.
class SearchResultRow extends StatelessWidget {
  /// Creates a result row.
  const SearchResultRow({required this.result, super.key, this.onTap});

  /// The result to present.
  final SearchResult result;

  /// Called when the row is activated.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final document = result.document;

    final subtitle = DisplayFormatting.documentSubtitle(document);

    return Semantics(
      button: onTap != null,
      label: [document.title, subtitle].join(', '),
      child: ExcludeSemantics(
        child: ListTile(
          key: SearchKeys.resultRow(document.id.value),
          onTap: onTap,
          contentPadding: EdgeInsets.symmetric(
            horizontal: context.tokens.spacing.gutterFor(
              MediaQuery.sizeOf(context).width,
            ),
          ),
          // Slate from the list tile theme: a result is a row to open, not
          // the screen's action, so it does not carry the accent.
          leading: const Icon(Icons.description_outlined),
          title: Text(
            document.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.supporting(context),
          ),
        ),
      ),
    );
  }
}
