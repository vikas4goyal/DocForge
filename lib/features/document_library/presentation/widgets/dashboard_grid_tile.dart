/// Files-inspired document and folder cards used by the library grid.
library;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/formatting/display_formatting.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/features/document_library/presentation/cubit/dashboard_state.dart';
import 'package:doc_scanly/features/document_library/presentation/library_dashboard_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/document_card.dart';
import 'package:doc_scanly/features/document_library/presentation/widgets/document_thumbnail.dart';
import 'package:material_ui/material_ui.dart';

/// Presents one document with a prominent preview and quiet metadata.
class DashboardDocumentGridTile extends StatelessWidget {
  /// Creates a document card with stable selected and unselected geometry.
  const DashboardDocumentGridTile({
    required this.document,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    super.key,
    this.thumbnails,
  });

  /// Document represented by the card.
  final Document document;

  /// Whether selection mode currently includes [document].
  final bool selected;

  /// Opens or toggles the document according to the surrounding mode.
  final VoidCallback onTap;

  /// Enters selection mode with this document selected.
  final VoidCallback onLongPress;

  /// Lazily resolves the bounded first-page preview.
  final DocumentThumbnailSource? thumbnails;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final semantics =
        '${DisplayFormatting.documentSemanticsLabel(document)}, '
        '${DisplayFormatting.fileSize(document.sizeInBytes)}, '
        '${selected ? 'selected' : 'not selected'}';

    return Semantics(
      button: true,
      selected: selected,
      label: semantics,
      child: ExcludeSemantics(
        // Paper until selected; selection is one of the accent's few jobs,
        // so a selected card takes the mist fill and the accent edge.
        child: Material(
          color: selected ? tokens.mist : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: tokens.radii.containerRadius,
            side: BorderSide(
              color: selected ? tokens.accent : Colors.transparent,
              width: selected ? 2 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: DashboardKeys.documentTile(document.id.value),
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: EdgeInsets.all(tokens.spacing.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        LayoutBuilder(
                          builder: (context, constraints) => DocumentThumbnail(
                            document: document,
                            thumbnails: thumbnails,
                            width: constraints.maxWidth,
                            height: constraints.maxHeight,
                          ),
                        ),
                        if (document.contentAvailability !=
                            DocumentContentAvailability.local)
                          Positioned(
                            right: tokens.spacing.xs,
                            bottom: tokens.spacing.xs,
                            // Over the preview so tile geometry is unchanged,
                            // and ignoring pointers so its tooltip cannot take
                            // the long press that starts selection.
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: tokens.mist,
                                  shape: BoxShape.circle,
                                ),
                                child: Padding(
                                  padding: EdgeInsets.all(tokens.spacing.xs),
                                  child: DocumentCloudStatusIcon(
                                    document: document,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  SizedBox(height: tokens.spacing.s),
                  Text(
                    document.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _title(context),
                  ),
                  SizedBox(height: tokens.spacing.xs),
                  Text(
                    DisplayFormatting.date(document.updatedAt),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _metadata(context),
                  ),
                  Text(
                    DisplayFormatting.fileSize(document.sizeInBytes),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _metadata(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Presents one folder in the same geometry as a document card.
class DashboardFolderGridTile extends StatelessWidget {
  /// Creates a folder card.
  const DashboardFolderGridTile({
    required this.folder,
    required this.onTap,
    required this.onRename,
    required this.onTrash,
    this.onMove,
    super.key,
  });

  /// Folder represented by the card.
  final DashboardFolder folder;

  /// Opens the folder.
  final VoidCallback onTap;

  /// Opens its rename flow.
  final VoidCallback onRename;

  /// Opens its reviewed Trash flow.
  final VoidCallback onTrash;

  /// Opens the destination picker to move it into another folder.
  ///
  /// Null hides the Move action, for hosts that cannot move folders.
  final VoidCallback? onMove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final modified = folder.modifiedAt == null
        ? 'Modified date unavailable'
        : DisplayFormatting.date(folder.modifiedAt!);
    return Semantics(
      button: true,
      label:
          '${folder.name}, $modified, '
          '${DisplayFormatting.documentCount(folder.documentCount)}',
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          borderRadius: tokens.radii.containerRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: DashboardKeys.folderTile(folder.name),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.all(tokens.spacing.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // A folder is a container, not a page: mist at r16,
                        // tonal rather than outlined.
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: tokens.mist,
                            borderRadius: tokens.radii.containerRadius,
                          ),
                          child: Icon(
                            Icons.folder_rounded,
                            size: 72,
                            color: tokens.slate,
                          ),
                        ),
                        Align(
                          alignment: Alignment.topRight,
                          child: PopupMenuButton<_FolderGridAction>(
                            key: DashboardKeys.folderMenu(folder.name),
                            tooltip: 'Actions for ${folder.name}',
                            onSelected: (action) => switch (action) {
                              _FolderGridAction.rename => onRename(),
                              _FolderGridAction.move => onMove?.call(),
                              _FolderGridAction.trash => onTrash(),
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                key: DashboardKeys.folderRename,
                                value: _FolderGridAction.rename,
                                child: Text('Rename'),
                              ),
                              if (onMove != null)
                                PopupMenuItem(
                                  key: DashboardKeys.folderMove,
                                  value: _FolderGridAction.move,
                                  child: Semantics(
                                    label: LibrarySemantics.moveFolder(
                                      folder.name,
                                    ),
                                    excludeSemantics: true,
                                    child: const Text('Move'),
                                  ),
                                ),
                              const PopupMenuItem(
                                key: DashboardKeys.folderTrash,
                                value: _FolderGridAction.trash,
                                child: Text('Move to Trash'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: tokens.spacing.s),
                  Text(
                    folder.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _title(context),
                  ),
                  SizedBox(height: tokens.spacing.xs),
                  Text(
                    modified,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _metadata(context),
                  ),
                  Text(
                    DisplayFormatting.documentCount(folder.documentCount),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _metadata(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Line heights are tightened so two title lines and two metadata lines still
// fit the grid's fixed card extent at large text scales.
TextStyle? _title(BuildContext context) =>
    AppTypography.itemTitle(context)?.copyWith(height: 1.15);

TextStyle? _metadata(BuildContext context) =>
    AppTypography.supporting(context)?.copyWith(height: 1.15);

enum _FolderGridAction { rename, move, trash }
