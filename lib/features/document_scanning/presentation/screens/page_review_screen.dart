/// The captured-page review screen.
library;

import 'dart:io';

import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/app_state_views.dart';
import 'package:doc_scanly/core/widgets/paper_sheet.dart';
import 'package:doc_scanly/features/document_scanning/domain/scan_session.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_cubits.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_states.dart';
import 'package:doc_scanly/features/document_scanning/presentation/scan_keys.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// Lets the user rotate, reorder, crop and delete pages before saving.
class PageReviewScreen extends StatelessWidget {
  /// Creates the review screen.
  const PageReviewScreen({
    required this.onSave,
    required this.onAddPages,
    required this.onExit,
    required this.onCropPage,
    required this.onEnhancePage,
    super.key,
  });

  /// Called when the user saves the session as a document.
  final VoidCallback onSave;

  /// Called when the user returns to the camera for more pages.
  final VoidCallback onAddPages;

  /// Called when the user leaves the flow with nothing.
  final VoidCallback onExit;

  /// Called to open the crop screen for the page at an index.
  final void Function(int index, CapturedPage page) onCropPage;

  /// Called to open the enhancement screen for the page at an index.
  final void Function(int index, CapturedPage page) onEnhancePage;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<PageReviewCubit, PageReviewState>(
      builder: (context, state) => Scaffold(
        key: ScanKeys.reviewScreen,
        appBar: AppBar(
          title: Text(
            state.pages.length == 1 ? '1 page' : '${state.pages.length} pages',
          ),
          actions: [
            if (state.canSave)
              TextButton(
                key: ScanKeys.saveButton,
                onPressed: onSave,
                child: const Text('Save'),
              ),
          ],
        ),
        floatingActionButton: state.isEmpty
            ? null
            : FloatingActionButton.extended(
                key: ScanKeys.addPagesButton,
                onPressed: onAddPages,
                icon: const Icon(Icons.add_a_photo_outlined),
                label: const Text('Add pages'),
              ),
        body: state.isEmpty
            ? _EmptyState(onAddPages: onAddPages, onExit: onExit)
            : _PageList(
                state: state,
                onCropPage: onCropPage,
                onEnhancePage: onEnhancePage,
              ),
      ),
    );
  }
}

/// Shown when every page has been deleted.
///
/// Offers both ways forward the spec names — capture again, or leave — plus the
/// undo, which is what makes an accidental deletion of the last page
/// recoverable rather than a dead end.
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAddPages, required this.onExit});

  final VoidCallback onAddPages;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final spacing = tokens.spacing;

    return BlocBuilder<PageReviewCubit, PageReviewState>(
      builder: (context, state) => Center(
        key: ScanKeys.reviewEmptyState,
        child: SingleChildScrollView(
          padding: EdgeInsets.all(spacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.photo_library_outlined,
                  size: 48,
                  color: tokens.slate,
                ),
              ),
              SizedBox(height: spacing.l),
              Text(
                'No pages left',
                style: AppTypography.sectionTitle(context),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: spacing.s),
              Text(
                'Capture a new page, or leave without saving.',
                style: AppTypography.body(
                  context,
                )?.copyWith(color: tokens.slate),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: spacing.xl),
              if (state.canUndo) ...[
                FilledButton.tonal(
                  key: ScanKeys.reviewUndoButton,
                  onPressed: context.read<PageReviewCubit>().undoDelete,
                  child: const Text('Undo delete'),
                ),
                SizedBox(height: spacing.s),
              ],
              FilledButton(
                key: ScanKeys.addPagesButton,
                onPressed: onAddPages,
                child: const Text('Capture a page'),
              ),
              SizedBox(height: spacing.s),
              TextButton(
                key: ScanKeys.reviewExitButton,
                onPressed: onExit,
                child: const Text('Leave without saving'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The reorderable list of captured pages.
class _PageList extends StatelessWidget {
  const _PageList({
    required this.state,
    required this.onCropPage,
    required this.onEnhancePage,
  });

  final PageReviewState state;
  final void Function(int index, CapturedPage page) onCropPage;
  final void Function(int index, CapturedPage page) onEnhancePage;

  @override
  Widget build(BuildContext context) {
    return ReorderableListView.builder(
      key: ScanKeys.pageList,
      // Clear of the extended Add pages button, so the last row's actions
      // are never under it.
      padding: EdgeInsets.only(
        top: context.tokens.spacing.s,
        bottom: context.tokens.spacing.xxl * 3,
      ),
      itemCount: state.pages.length,
      // onReorderItem rather than the deprecated onReorder: the older callback
      // reports the destination as an insertion point in the *pre-removal*
      // list, so every downward drag lands one place short unless the caller
      // adjusts for it. This one has already adjusted.
      onReorderItem: (from, to) =>
          context.read<PageReviewCubit>().reorder(from, to),
      itemBuilder: (context, index) => _PageRow(
        // Keyed by page identity, not by position: a ReorderableListView keyed
        // by index cannot animate a move, because every row's key changes.
        key: ValueKey(state.pages[index].id.value),
        page: state.pages[index],
        index: index,
        onCrop: () => onCropPage(index, state.pages[index]),
        onEnhance: () => onEnhancePage(index, state.pages[index]),
      ),
    );
  }
}

/// One captured page, with its rotate, crop and delete controls.
class _PageRow extends StatelessWidget {
  const _PageRow({
    required this.page,
    required this.index,
    required this.onCrop,
    required this.onEnhance,
    super.key,
  });

  final CapturedPage page;
  final int index;
  final VoidCallback onCrop;
  final VoidCallback onEnhance;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<PageReviewCubit>();

    return ListTile(
      key: ScanKeys.pageItem(page.id.value),
      leading: _Thumbnail(page: page),
      title: Text('Page ${index + 1}'),
      subtitle: page.rotation.degrees == 0
          ? null
          : Text('Rotated ${page.rotation.degrees}°'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RowAction(
            actionKey: ScanKeys.pageCropButton,
            icon: Icons.crop_rotate,
            // Rotation lives in the crop editor now, where it turns the
            // selection rather than the pixels — so one control covers
            // straightening and framing, which are the same decision.
            label: ScanSemantics.cropPage(index + 1),
            onPressed: onCrop,
          ),
          _RowAction(
            actionKey: ScanKeys.pageEnhanceButton,
            icon: Icons.auto_fix_high_outlined,
            label: ScanSemantics.enhancePage(index + 1),
            onPressed: onEnhance,
          ),
          _RowAction(
            actionKey: ScanKeys.pageDeleteButton,
            icon: Icons.delete_outline,
            label: ScanSemantics.deletePage(index + 1),
            onPressed: () => _deleteWithUndo(context, cubit, index),
          ),
        ],
      ),
    );
  }

  /// Deletes the page and offers an undo alongside the confirmation.
  ///
  /// The spec requires the deletion to be undoable from the confirmation
  /// affordance, so the snackbar is the affordance rather than a separate
  /// dialog the user has to dismiss before continuing.
  void _deleteWithUndo(BuildContext context, PageReviewCubit cubit, int index) {
    cubit.delete(index);

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Page ${index + 1} deleted'),
          // Leaves by itself, except for a screen-reader user, who needs longer
          // than its few seconds to reach Undo.
          persist: MediaQuery.accessibleNavigationOf(context),
          action: SnackBarAction(
            label: ScanSemantics.undoDelete,
            onPressed: cubit.undoDelete,
          ),
        ),
      );
  }
}

/// One action on a page row.
class _RowAction extends StatelessWidget {
  const _RowAction({
    required this.actionKey,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final Key actionKey;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      // Names the page as well as the action, so a screen-reader user moving
      // through a long list always knows which page they are about to change.
      label: label,
      child: ExcludeSemantics(
        child: IconButton(
          key: actionKey,
          onPressed: onPressed,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(
            minWidth: AppTheme.minimumTouchTarget,
            minHeight: AppTheme.minimumTouchTarget,
          ),
          icon: Icon(icon),
        ),
      ),
    );
  }
}

/// A page's thumbnail, or a placeholder when none can be shown.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.page});

  final CapturedPage page;

  @override
  Widget build(BuildContext context) {
    final path = page.thumbnailPath ?? page.imagePath;

    return PaperSheet(
      width: 48,
      height: 64,
      child: RotatedBox(
        // Rotation is applied at render time rather than by rewriting the file,
        // so the thumbnail updates immediately and four rotations cost nothing.
        quarterTurns: page.rotation.degrees ~/ 90,
        child: Image.file(
          File(path),
          fit: BoxFit.cover,
          // Mist until the first frame lands, so a thumbnail still decoding
          // does not flash as a blank white page.
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
              wasSynchronouslyLoaded || frame != null
              ? child
              : ColoredBox(color: context.tokens.mist),
          // A capture that cannot be decoded still has a row the user can
          // delete; a thrown error here would take the whole screen down.
          errorBuilder: (context, error, stackTrace) =>
              // Mist rather than white, so an undecodable capture does not
              // read as a blank page.
              ColoredBox(color: context.tokens.mist),
        ),
      ),
    );
  }
}

/// Progress shown while a batch of pages is being corrected.
///
/// Exposed so the crop flow and its previews render the same thing.
class ScanCorrectionProgress extends StatelessWidget {
  /// Creates a progress view for [completed] of [total] pages.
  const ScanCorrectionProgress({
    required this.completed,
    required this.total,
    super.key,
    this.onCancel,
  });

  /// Pages finished so far.
  final int completed;

  /// Total pages to correct.
  final int total;

  /// Cancels the run. Finished pages are kept.
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) => AppProgressIndicator(
    completed: completed,
    total: total,
    label: ScanSemantics.straighteningPages,
    onCancel: onCancel,
  );
}
