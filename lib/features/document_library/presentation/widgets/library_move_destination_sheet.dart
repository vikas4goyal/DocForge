/// The destination picker shared by bulk Move and folder Move.
///
/// Lists the library root and every visible folder, disables the destinations
/// the move would refuse and says why, and returns the chosen destination only
/// once the user confirms it. The sheet decides nothing itself: eligibility
/// comes from `LoadMoveDestinations`, which applies `FolderMoveRules`.
library;

import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/features/document_library/domain/folder_move_rules.dart';
import 'package:doc_scanly/features/document_library/domain/move_destination.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:material_ui/material_ui.dart';

/// Lists the destinations the sheet offers.
typedef MoveDestinationLoader =
    Future<Result<List<MoveDestination>>> Function();

/// Opens the destination picker and returns the chosen folder segments.
///
/// Returns null when the user dismisses the sheet; an empty list is the
/// library root. [title] names what is moving, for example `Move 3 documents`.
Future<List<String>?> showMoveDestinationSheet(
  BuildContext context, {
  required String title,
  required MoveDestinationLoader load,
}) => showModalBottomSheet<List<String>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => LibraryMoveDestinationSheet(title: title, load: load),
);

/// The picker's content: a title, the destination list and a confirm button.
class LibraryMoveDestinationSheet extends StatefulWidget {
  /// Creates the picker over [load].
  const LibraryMoveDestinationSheet({
    required this.title,
    required this.load,
    super.key,
  });

  /// Names what is moving.
  final String title;

  /// Lists the destinations; called again by Retry.
  final MoveDestinationLoader load;

  @override
  State<LibraryMoveDestinationSheet> createState() =>
      _LibraryMoveDestinationSheetState();
}

class _LibraryMoveDestinationSheetState
    extends State<LibraryMoveDestinationSheet> {
  late Future<Result<List<MoveDestination>>> _destinations = widget.load();
  MoveDestination? _chosen;

  void _retry() => setState(() {
    _chosen = null;
    _destinations = widget.load();
  });

  @override
  Widget build(BuildContext context) {
    final spacing = context.tokens.spacing;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;
    return ConstrainedBox(
      key: LibraryKeys.moveDestinationSheet,
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(spacing.xl, 0, spacing.xl, spacing.s),
            child: Semantics(
              header: true,
              child: Text(
                widget.title,
                style: AppTypography.sectionTitle(context),
              ),
            ),
          ),
          Flexible(
            child: FutureBuilder<Result<List<MoveDestination>>>(
              future: _destinations,
              builder: (context, snapshot) {
                final result = snapshot.data;
                if (result == null) {
                  return Padding(
                    padding: EdgeInsets.all(spacing.xxl),
                    child: const Center(
                      child: CircularProgressIndicator(
                        key: LibraryKeys.moveDestinationLoading,
                      ),
                    ),
                  );
                }
                return switch (result) {
                  Failed(:final failure) => _Failure(
                    message: failure.presentation.message,
                    onRetry: _retry,
                  ),
                  Success(:final value) => _List(
                    destinations: value,
                    chosen: _chosen,
                    onChoose: (destination) =>
                        setState(() => _chosen = destination),
                  ),
                };
              },
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              spacing.xl,
              spacing.s,
              spacing.xl,
              spacing.l,
            ),
            // The sheet's one accent: confirming the chosen destination.
            child: FilledButton(
              key: LibraryKeys.moveDestinationConfirm,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: _chosen == null
                  ? null
                  : () => Navigator.of(context).pop(_chosen!.folders),
              child: Text(
                _chosen == null
                    ? 'Choose a folder'
                    : _chosen!.isRoot
                    ? 'Move to Root'
                    : 'Move to ${_chosen!.folders.last}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _List extends StatelessWidget {
  const _List({
    required this.destinations,
    required this.chosen,
    required this.onChoose,
  });

  final List<MoveDestination> destinations;
  final MoveDestination? chosen;
  final ValueChanged<MoveDestination> onChoose;

  @override
  Widget build(BuildContext context) {
    // Root is always listed, so "empty" means no folder exists yet.
    final hasFolders = destinations.any((destination) => !destination.isRoot);
    return ListView(
      shrinkWrap: true,
      children: [
        for (final destination in destinations)
          _Row(
            destination: destination,
            selected: chosen == destination,
            onChoose: onChoose,
          ),
        if (!hasFolders)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.tokens.spacing.xl,
              vertical: context.tokens.spacing.s,
            ),
            child: Text(
              'No folders yet. Create one from the library to file '
              'documents in it.',
              style: AppTypography.body(
                context,
              )?.copyWith(color: context.tokens.slate),
            ),
          ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.destination,
    required this.selected,
    required this.onChoose,
  });

  final MoveDestination destination;
  final bool selected;
  final ValueChanged<MoveDestination> onChoose;

  static String? _reason(FolderMoveRefusal? refusal) => switch (refusal) {
    null => null,
    FolderMoveRefusal.alreadyThere => 'Already here',
    FolderMoveRefusal.intoItself => 'Cannot move a folder into itself',
    FolderMoveRefusal.nameTaken => 'Already has a folder with this name',
    FolderMoveRefusal.root => 'Not available',
  };

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final reason = _reason(destination.refusal);
    final depth = destination.isRoot ? 0 : destination.folders.length - 1;
    final label = destination.isRoot
        ? LibrarySemantics.moveToRoot
        : LibrarySemantics.moveTo(destination.displayPath);
    return Semantics(
      label: reason == null ? label : '$label, $reason',
      selected: selected,
      enabled: destination.isEligible,
      button: true,
      // Excluding the tile's own semantics drops its tap action too, so the
      // row re-exposes it here; a refused row stays without one.
      onTap: destination.isEligible ? () => onChoose(destination) : null,
      excludeSemantics: true,
      child: ListTile(
        key: destination.isRoot
            ? LibraryKeys.moveDestinationRoot
            : LibraryKeys.moveDestination(destination.pathToken),
        enabled: destination.isEligible,
        selected: selected,
        minTileHeight: 56,
        // Indentation shows nesting without repeating the parent's name on
        // every row; the full path is still announced.
        contentPadding: EdgeInsetsDirectional.only(
          start: tokens.spacing.xl + tokens.spacing.l * depth.clamp(0, 6),
          end: tokens.spacing.xl,
        ),
        leading: Icon(
          destination.isRoot ? Icons.home_outlined : Icons.folder_outlined,
        ),
        title: Text(
          destination.isRoot ? 'Root' : destination.folders.last,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: reason == null
            ? null
            : Text(reason, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: selected
            ? Icon(Icons.check_rounded, color: tokens.accent)
            : null,
        onTap: () => onChoose(destination),
      ),
    );
  }
}

class _Failure extends StatelessWidget {
  const _Failure({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(context.tokens.spacing.xl),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message,
          textAlign: TextAlign.center,
          style: AppTypography.body(context),
        ),
        SizedBox(height: context.tokens.spacing.m),
        OutlinedButton(
          key: LibraryKeys.moveDestinationRetry,
          style: OutlinedButton.styleFrom(minimumSize: const Size(88, 48)),
          onPressed: onRetry,
          child: const Text('Try again'),
        ),
      ],
    ),
  );
}
