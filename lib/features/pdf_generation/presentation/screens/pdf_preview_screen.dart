/// The document preview and save screen.
library;

import 'dart:io';

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/app_state_views.dart';
import 'package:doc_scanly/core/widgets/paper_sheet.dart';
import 'package:doc_scanly/features/pdf_generation/domain/pdf_composition.dart';
import 'package:doc_scanly/features/pdf_generation/presentation/cubit/pdf_generation_cubit.dart';
import 'package:doc_scanly/features/pdf_generation/presentation/cubit/pdf_generation_state.dart';
import 'package:doc_scanly/features/pdf_generation/presentation/pdf_keys.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the finished document and saves it.
///
/// Nothing is written until the user saves, which is what makes navigating back
/// from here leave the session intact and no PDF on disk.
class PdfPreviewScreen extends StatelessWidget {
  /// Creates the preview screen.
  const PdfPreviewScreen({
    required this.onSaved,
    required this.onBack,
    super.key,
  });

  /// Called with the saved document once it exists.
  final void Function(Document document) onSaved;

  /// Called when the user leaves without saving.
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<PdfGenerationCubit, PdfGenerationState>(
      listenWhen: (previous, current) => !previous.isSaved && current.isSaved,
      listener: (context, state) {
        if (state.document case final document?) onSaved(document);
      },
      builder: (context, state) {
        final cubit = context.read<PdfGenerationCubit>();

        return Scaffold(
          key: PdfKeys.previewScreen,
          appBar: AppBar(
            title: const Text('Save document'),
            leading: BackButton(onPressed: onBack),
          ),
          body: SafeArea(
            child: switch (state.status) {
              PdfGenerationStatus.failure when state.failure != null =>
                AppErrorView(
                  key: PdfKeys.errorView,
                  failure: state.failure!,
                  retryKey: PdfKeys.errorRetryButton,
                  onRetry: cubit.retry,
                  onGoBack: onBack,
                ),
              PdfGenerationStatus.generating => _Generating(cubit: cubit),
              _ => _Preview(state: state, cubit: cubit),
            },
          ),
        );
      },
    );
  }
}

/// Progress and cancellation while the PDF is composed.
class _Generating extends StatelessWidget {
  const _Generating({required this.cubit});

  final PdfGenerationCubit cubit;

  @override
  Widget build(BuildContext context) {
    // No page count: composition reports completion, not per-page progress,
    // because the expensive step is inside one call to the PDF library. An
    // indeterminate bar is honest where a fake percentage would not be.
    return AppProgressIndicator(
      key: PdfKeys.generationProgress,
      completed: 0,
      total: 0,
      label: PdfSemantics.creatingDocument,
      onCancel: cubit.cancel,
      cancelKey: PdfKeys.cancelButton,
    );
  }
}

/// The name field, the quality choice and the page list.
class _Preview extends StatelessWidget {
  const _Preview({required this.state, required this.cubit});

  final PdfGenerationState state;
  final PdfGenerationCubit cubit;

  @override
  Widget build(BuildContext context) {
    final spacing = context.tokens.spacing;
    final gutter = spacing.gutterFor(MediaQuery.sizeOf(context).width);

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.all(gutter),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: PdfKeys.documentNameField,
                // The generated name is the field's *initial* value rather than
                // a hint, so a user who saves without typing gets the name they
                // can see rather than one they have to guess.
                initialValue: state.title,
                onChanged: cubit.setTitle,
                textInputAction: TextInputAction.done,
                // The theme's filled mist input (r16), not an outline.
                decoration: const InputDecoration(labelText: 'Document name'),
              ),
              SizedBox(height: spacing.l),
              _QualitySelector(state: state, cubit: cubit),
            ],
          ),
        ),
        Expanded(child: _PageList(pages: state.pages)),
        SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.all(gutter),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: PdfKeys.saveButton,
                onPressed: state.canSave ? cubit.save : null,
                icon: const Icon(Icons.save_outlined),
                label: Text('Save ${state.pageCount}-page document'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The fidelity choice.
class _QualitySelector extends StatelessWidget {
  const _QualitySelector({required this.state, required this.cubit});

  final PdfGenerationState state;
  final PdfGenerationCubit cubit;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: PdfSemantics.documentQuality,
      value: state.quality.label,
      child: SegmentedButton<PdfQuality>(
        key: PdfKeys.qualitySelector,
        segments: [
          for (final quality in PdfQuality.values)
            ButtonSegment(value: quality, label: Text(quality.label)),
        ],
        selected: {state.quality},
        onSelectionChanged: (selected) => cubit.setQuality(selected.first),
      ),
    );
  }
}

/// The pages as they will appear in the PDF.
class _PageList extends StatelessWidget {
  const _PageList({required this.pages});

  final List<PageRef> pages;

  @override
  Widget build(BuildContext context) {
    if (pages.isEmpty) {
      return const AppEmptyState(
        title: 'No pages',
        message: 'A document needs at least one page.',
        icon: Icons.description_outlined,
      );
    }

    final spacing = context.tokens.spacing;

    return GridView.builder(
      key: PdfKeys.pageList,
      padding: EdgeInsets.symmetric(
        horizontal: spacing.gutterFor(MediaQuery.sizeOf(context).width),
      ),
      // Wider viewports get more columns rather than larger thumbnails: on a
      // tablet the point of the extra width is seeing more of the document at
      // once.
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 160,
        childAspectRatio: 0.72,
        crossAxisSpacing: spacing.m,
        mainAxisSpacing: spacing.m,
      ),
      itemCount: pages.length,
      itemBuilder: (context, index) =>
          _PagePreview(page: pages[index], number: index + 1),
    );
  }
}

/// One page thumbnail with its number.
class _PagePreview extends StatelessWidget {
  const _PagePreview({required this.page, required this.number});

  final PageRef page;
  final int number;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Semantics(
      image: true,
      label: PdfSemantics.page(number),
      child: ExcludeSemantics(
        child: Column(
          key: PdfKeys.pageItem(page.id.value),
          children: [
            Expanded(
              // A paper sheet with a white face in every theme: the PDF page
              // is white, and the preview promises what will be composed.
              child: PaperSheet(
                // The full cell width, also while the image is still loading
                // and has no size of its own to offer.
                width: double.infinity,
                child: Transform.rotate(
                  // Shown as it will be composed, so the preview is a promise
                  // rather than an approximation.
                  angle: page.rotation.degrees * 3.1415926535 / 180,
                  child: Image.file(
                    File(page.imagePath),
                    fit: BoxFit.contain,
                    // A page image that cannot be read must not take the
                    // screen down; the page still exists and still composes.
                    // Drawn on mist, so the icon stays visible in dark mode
                    // rather than slate on the white page face.
                    errorBuilder: (context, error, stackTrace) => ColoredBox(
                      color: tokens.mist,
                      child: Center(
                        child: Icon(Icons.image_outlined, color: tokens.slate),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(height: tokens.spacing.xs),
            Text('$number', style: AppTypography.supporting(context)),
          ],
        ),
      ),
    );
  }
}
