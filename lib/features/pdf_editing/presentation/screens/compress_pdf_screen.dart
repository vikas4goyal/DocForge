/// Adaptive dedicated Compress PDF configuration and commit surface.
library;

import 'dart:async';

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/core/jobs/pdf_jobs.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/app_section_header.dart';
import 'package:doc_scanly/features/pdf_editing/domain/compression_candidate.dart';
import 'package:doc_scanly/features/pdf_editing/presentation/cubit/compress_pdf_cubit.dart';
import 'package:doc_scanly/features/pdf_editing/presentation/cubit/compress_pdf_state.dart';
import 'package:doc_scanly/features/pdf_editing/presentation/pdf_edit_keys.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// Receives a verified private candidate handle for preview navigation.
typedef OpenCompressionPreview = void Function(String candidateHandle);

/// Receives the one committed compression result for typed navigation.
typedef CompleteCompression = void Function(CompressionCommitResult result);

/// Full-page adaptive compression workflow.
class CompressPdfScreen extends StatelessWidget {
  /// Creates the screen over route-scoped [cubit].
  const CompressPdfScreen({
    required this.cubit,
    required this.onOpenPreview,
    required this.onCompleted,
    super.key,
  });

  /// Route-scoped orchestration.
  final CompressPdfCubit cubit;

  /// Opens read-only temporary preview.
  final OpenCompressionPreview onOpenPreview;

  /// Completes copy or overwrite navigation exactly once.
  final CompleteCompression onCompleted;

  @override
  Widget build(BuildContext context) => BlocProvider<CompressPdfCubit>.value(
    value: cubit,
    child: Scaffold(
      key: PdfEditKeys.compressScreen,
      appBar: AppBar(title: const Text('Compress PDF')),
      body: BlocBuilder<CompressPdfCubit, CompressPdfState>(
        builder: (context, state) => LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: EdgeInsets.all(
              context.tokens.spacing.gutterFor(constraints.maxWidth),
            ),
            child: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: constraints.maxWidth >= 840 ? 760 : double.infinity,
                child: _CompressionConfiguration(
                  state: state,
                  onOpenPreview: onOpenPreview,
                  onCompleted: onCompleted,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _CompressionConfiguration extends StatelessWidget {
  const _CompressionConfiguration({
    required this.state,
    required this.onOpenPreview,
    required this.onCompleted,
  });

  final CompressPdfState state;
  final OpenCompressionPreview onOpenPreview;
  final CompleteCompression onCompleted;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<CompressPdfCubit>();
    final tokens = context.tokens;
    final spacing = tokens.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(state.title, style: AppTypography.screenTitle(context)),
        SizedBox(height: spacing.xs),
        Text(
          '${state.pageCount} ${state.pageCount == 1 ? 'page' : 'pages'}',
          style: AppTypography.supporting(context),
        ),
        SizedBox(height: spacing.xl),
        // Document quality and its size outcome sit together in one mist
        // container: the slider is the cause, the size line the effect.
        Card(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              spacing.l,
              spacing.l,
              spacing.l,
              spacing.s,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Semantics(
                  label: PdfEditSemantics.compressQuality(
                    state.qualityPlan.documentQuality.value,
                  ),
                  slider: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Document quality · ${state.qualityPlan.documentQuality.value}%',
                        style: AppTypography.sectionTitle(context),
                      ),
                      Slider(
                        key: PdfEditKeys.compressQualitySlider,
                        min: 30,
                        max: 100,
                        divisions: 70,
                        value: state.qualityPlan.documentQuality.value
                            .toDouble(),
                        label: '${state.qualityPlan.documentQuality.value}%',
                        onChanged: (value) =>
                            cubit.documentQualityChanged(value.round()),
                      ),
                    ],
                  ),
                ),
                _CompressionSizeStatus(state: state),
              ],
            ),
          ),
        ),
        SizedBox(height: spacing.s),
        AppSectionHeader(
          title: 'Page quality',
          padding: EdgeInsets.fromLTRB(0, spacing.l, 0, spacing.s),
          action: state.hasPageOverrides
              ? TextButton(
                  key: PdfEditKeys.compressResetAll,
                  onPressed: cubit.resetPageQualities,
                  child: const Text('Reset all'),
                )
              : null,
        ),
        if (state.pageCount > 0)
          Card(
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              itemCount: state.pageCount,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                thickness: 1,
                color: tokens.hairline,
                indent: spacing.l,
                endIndent: spacing.l,
              ),
              itemBuilder: (context, index) {
                final overridden = state.qualityPlan.pageOverrides.containsKey(
                  '$index',
                );
                final quality = state.qualityPlan.effectiveFor('$index').value;
                return Semantics(
                  label: PdfEditSemantics.compressPage(
                    index + 1,
                    quality,
                    overridden: overridden,
                  ),
                  button: true,
                  child: ListTile(
                    key: PdfEditKeys.compressPageQuality(index),
                    title: Text('Page ${index + 1}'),
                    subtitle: Text(
                      overridden
                          ? '$quality% · Custom quality'
                          : '$quality% · Uses document quality',
                    ),
                    trailing: Icon(
                      Icons.tune,
                      color: overridden ? tokens.accent : null,
                    ),
                    onTap: () => _showPageQualityDialog(
                      context,
                      cubit,
                      pageIndex: index,
                      initial: quality,
                      documentQuality: state.qualityPlan.documentQuality.value,
                      overridden: overridden,
                    ),
                  ),
                );
              },
            ),
          ),
        SizedBox(height: spacing.xl),
        // Directly above the buttons it concerns. Without it a failed Save or
        // Preview closed its progress dialog and showed nothing at all.
        if (state.commit case AsyncJobFailed(:final failure))
          _CompressionFailureNotice(
            title: 'The compressed PDF could not be saved',
            failure: failure,
            onRetry: () => _retrySave(context, cubit, onCompleted),
          )
        else if (state.preview case AsyncJobFailed(:final failure))
          _CompressionFailureNotice(
            title: 'The preview could not be prepared',
            failure: failure,
            onRetry: () => _runPreview(context, cubit, onOpenPreview),
          ),
        Wrap(
          spacing: spacing.m,
          runSpacing: spacing.m,
          alignment: WrapAlignment.end,
          children: <Widget>[
            OutlinedButton.icon(
              key: PdfEditKeys.compressPreview,
              onPressed: state.pageCount == 0
                  ? null
                  : () => _runPreview(context, cubit, onOpenPreview),
              icon: const Icon(Icons.preview_outlined),
              label: const Text('Preview'),
            ),
            FilledButton.icon(
              key: PdfEditKeys.compressSave,
              onPressed: state.canSave
                  ? () => _beginSave(context, cubit, onCompleted)
                  : null,
              icon: const Icon(Icons.compress),
              label: const Text('Save'),
            ),
          ],
        ),
      ],
    );
  }
}

class _CompressionSizeStatus extends StatelessWidget {
  const _CompressionSizeStatus({required this.state});

  final CompressPdfState state;

  @override
  Widget build(BuildContext context) {
    final calculated = state.calculatedBytes;
    final (icon, title, subtitle, failed) = switch (state.calculation) {
      AsyncJobQueued() => (
        Icons.hourglass_top,
        'Original: ${_formatBytes(state.originalBytes)}',
        'Calculating compressed size…',
        false,
      ),
      AsyncJobRunning(:final progress) => (
        Icons.hourglass_top,
        'Original: ${_formatBytes(state.originalBytes)}',
        'Calculating… ${progress.percent}%',
        false,
      ),
      AsyncJobSucceeded() => (
        Icons.check_circle_outline,
        'Original: ${_formatBytes(state.originalBytes)} · Result: ${_formatBytes(calculated ?? 0)}',
        calculated != null && calculated >= state.originalBytes
            ? 'No size reduction'
            : '${_formatBytes(state.savedBytes ?? 0)} saved',
        false,
      ),
      AsyncJobFailed(:final failure) => (
        Icons.error_outline,
        'Original: ${_formatBytes(state.originalBytes)}',
        failure.presentation.message,
        true,
      ),
      AsyncJobCancelled() || AsyncJobIdle() => (
        Icons.info_outline,
        'Original: ${_formatBytes(state.originalBytes)}',
        'Compressed size will be calculated automatically',
        false,
      ),
    };
    final tokens = context.tokens;
    final spacing = tokens.spacing;
    // A row rather than a ListTile: at large text a tile's leading and
    // trailing slots squeeze the size line into a one-word column, so Retry
    // sits under the message instead.
    return Semantics(
      liveRegion: true,
      child: Padding(
        key: PdfEditKeys.compressSizeStatus,
        padding: EdgeInsets.symmetric(vertical: spacing.s),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(icon, color: failed ? tokens.danger : tokens.slate),
            SizedBox(width: spacing.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: AppTypography.body(context)),
                  SizedBox(height: spacing.xs / 2),
                  Text(
                    subtitle,
                    style: AppTypography.supporting(
                      context,
                    )?.copyWith(color: failed ? tokens.danger : null),
                  ),
                  if (failed)
                    Padding(
                      padding: EdgeInsets.only(top: spacing.xs),
                      child: TextButton(
                        key: PdfEditKeys.compressSizeRetry,
                        onPressed: context.read<CompressPdfCubit>().recalculate,
                        child: const Text('Try again'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Says that the last Save or Preview failed, and offers it again.
class _CompressionFailureNotice extends StatelessWidget {
  const _CompressionFailureNotice({
    required this.title,
    required this.failure,
    required this.onRetry,
  });

  final String title;
  final Failure failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final spacing = tokens.spacing;
    // The same row as the size status, for the same reason: a tile's slots
    // squeeze the message into a one-word column at large text.
    return Semantics(
      liveRegion: true,
      container: true,
      child: Padding(
        key: PdfEditKeys.errorView,
        padding: EdgeInsets.only(bottom: spacing.m),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(Icons.error_outline, color: tokens.danger),
            SizedBox(width: spacing.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: AppTypography.body(context)),
                  SizedBox(height: spacing.xs / 2),
                  Text(
                    failure.presentation.message,
                    style: AppTypography.supporting(
                      context,
                    )?.copyWith(color: tokens.danger),
                  ),
                  Padding(
                    padding: EdgeInsets.only(top: spacing.xs),
                    child: TextButton(
                      key: PdfEditKeys.errorRetryButton,
                      onPressed: onRetry,
                      child: const Text('Try again'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _showPageQualityDialog(
  BuildContext context,
  CompressPdfCubit cubit, {
  required int pageIndex,
  required int initial,
  required int documentQuality,
  required bool overridden,
}) async {
  var selected = initial;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              context.tokens.spacing.xl,
              context.tokens.spacing.xl,
              context.tokens.spacing.xl,
              context.tokens.spacing.l,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'Page ${pageIndex + 1} quality',
                  style: AppTypography.screenTitle(context),
                ),
                SizedBox(height: context.tokens.spacing.s),
                Text(
                  'Lower quality reduces this page’s pixel dimensions and file size. The document default is $documentQuality%.',
                  style: AppTypography.body(context),
                ),
                SizedBox(height: context.tokens.spacing.l),
                Text('$selected%', style: AppTypography.screenTitle(context)),
                Slider(
                  key: PdfEditKeys.compressPageSlider,
                  min: 30,
                  max: 100,
                  divisions: 70,
                  value: selected.toDouble(),
                  label: '$selected%',
                  onChanged: (value) =>
                      setState(() => selected = value.round()),
                ),
                if (overridden) ...<Widget>[
                  SizedBox(height: context.tokens.spacing.xs),
                  OutlinedButton(
                    key: PdfEditKeys.compressUseDocumentQuality,
                    onPressed: () {
                      cubit.useDocumentQuality(pageIndex);
                      Navigator.pop(dialogContext);
                    },
                    child: Text('Use document quality ($documentQuality%)'),
                  ),
                ],
                SizedBox(height: context.tokens.spacing.m),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Cancel'),
                    ),
                    SizedBox(width: context.tokens.spacing.s),
                    FilledButton(
                      onPressed: () {
                        cubit.pageQualityChanged(pageIndex, selected);
                        Navigator.pop(dialogContext);
                      },
                      child: const Text('Apply'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _beginSave(
  BuildContext context,
  CompressPdfCubit cubit,
  CompleteCompression onCompleted,
) async {
  if (!cubit.beginDestinationSelection()) {
    final continueAt100 = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: PdfEditKeys.compressPassThroughDialog,
        title: const Text('Keep full quality?'),
        content: const Text(
          'Every page is at 100%. The PDF may not become smaller.',
        ),
        actions: <Widget>[
          TextButton(
            key: PdfEditKeys.compressAdjustQuality,
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Adjust quality'),
          ),
          FilledButton(
            key: PdfEditKeys.compressContinuePassThrough,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (continueAt100 != true) {
      cubit.dismissReview();
      return;
    }
    cubit.acknowledgeAllPassThrough();
  }
  if (!context.mounted) return;
  final destination = await _chooseDestination(context);
  if (destination == null || !context.mounted) return;
  await _runCommit(context, cubit, destination, onCompleted);
}

Future<CompressionDestination?> _chooseDestination(
  BuildContext context,
) => showDialog<CompressionDestination>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    key: PdfEditKeys.compressDestinationDialog,
    title: const Text('Where should it be saved?'),
    content: const Text(
      'A copy preserves the original. Overwrite safely replaces it after verification.',
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.pop(dialogContext),
        child: const Text('Cancel'),
      ),
      OutlinedButton(
        key: PdfEditKeys.compressDestinationCopy,
        onPressed: () =>
            Navigator.pop(dialogContext, CompressionDestination.copy),
        child: const Text('Save as copy'),
      ),
      FilledButton(
        key: PdfEditKeys.compressDestinationOverwrite,
        onPressed: () =>
            Navigator.pop(dialogContext, CompressionDestination.overwrite),
        child: const Text('Overwrite original'),
      ),
    ],
  ),
);

/// Saves again after a failed Save.
///
/// To the destination already chosen, when it still stands: the user answered
/// that question once. Changing a setting withdraws the choice, and then it
/// is asked again.
Future<void> _retrySave(
  BuildContext context,
  CompressPdfCubit cubit,
  CompleteCompression onCompleted,
) {
  final destination = cubit.state.pendingDestination;
  return destination == null
      ? _beginSave(context, cubit, onCompleted)
      : _runCommit(context, cubit, destination, onCompleted);
}

Future<void> _runPreview(
  BuildContext context,
  CompressPdfCubit cubit,
  OpenCompressionPreview onOpenPreview,
) async {
  final closeProgress = _showProgress(context, cubit, preview: true);
  final String? handle;
  try {
    handle = await cubit.previewPdf();
  } finally {
    closeProgress();
  }
  if (handle != null) onOpenPreview(handle);
}

Future<void> _runCommit(
  BuildContext context,
  CompressPdfCubit cubit,
  CompressionDestination destination,
  CompleteCompression onCompleted, {
  bool allowNoBenefit = false,
}) async {
  final closeProgress = _showProgress(context, cubit, preview: false);
  final CompressionCommitResult? result;
  try {
    result = await cubit.saveTo(destination, allowNoBenefit: allowNoBenefit);
  } finally {
    closeProgress();
  }
  if (result != null) {
    onCompleted(result);
    return;
  }
  if (!context.mounted || !cubit.state.showNoBenefitReview) return;
  final continueSaving = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: PdfEditKeys.compressNoBenefitDialog,
      title: const Text('No size reduction'),
      content: Text(_noBenefitMessage(cubit.state)),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Adjust quality'),
        ),
        FilledButton(
          key: PdfEditKeys.compressContinueNoBenefit,
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Save anyway'),
        ),
      ],
    ),
  );
  if (continueSaving == true && context.mounted) {
    await _runCommit(
      context,
      cubit,
      destination,
      onCompleted,
      allowNoBenefit: true,
    );
  } else {
    cubit.dismissReview();
  }
}

/// What the no-benefit review says about the result.
///
/// The size is the candidate's own. When it is not known the message says
/// only what is certain, rather than quote the original's size as the result.
String _noBenefitMessage(CompressPdfState state) {
  final result = state.calculatedBytes;
  return result == null
      ? 'The result is not smaller than the original. Save it anyway?'
      : 'The result is ${_formatBytes(result)}. Save it anyway?';
}

/// Shows the progress of a preview or a commit until the returned function
/// is called.
///
/// The dialog is its own route and is closed by taking that route away.
/// Popping "whatever is on top" instead closed the wrong thing whenever the
/// dialog was already gone: the Compress screen itself, with the job's result
/// then delivered to a screen that no longer existed.
VoidCallback _showProgress(
  BuildContext context,
  CompressPdfCubit cubit, {
  required bool preview,
}) {
  final cancel = preview ? cubit.cancelPreview : cubit.cancelSave;
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    // The same dimming an ordinary dialog gets, taken from the theme so a
    // themed scrim colour is followed here too.
    barrierColor:
        DialogTheme.of(context).barrierColor ??
        Theme.of(context).colorScheme.scrim.withValues(alpha: 0.54),
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (_) => PopScope(
      // System back must not take the dialog away while the job runs on: the
      // user would be editing settings under a commit they cannot see. Back
      // asks the job to stop instead, exactly as Cancel does, and the dialog
      // closes when the job has.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) cancel();
      },
      child: BlocProvider<CompressPdfCubit>.value(
        value: cubit,
        child: BlocBuilder<CompressPdfCubit, CompressPdfState>(
          builder: (context, state) {
            final job = preview ? state.preview : state.commit;
            final progress = job is AsyncJobRunning ? job.progress.percent : 0;
            return AlertDialog(
              key: PdfEditKeys.compressProgressDialog,
              title: Text(
                preview ? 'Preparing preview' : 'Saving compressed PDF',
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  LinearProgressIndicator(
                    key: PdfEditKeys.compressProgressIndicator,
                    value: progress / 100,
                  ),
                  SizedBox(height: context.tokens.spacing.m),
                  Text('$progress percent'),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  key: PdfEditKeys.compressCancelJob,
                  onPressed: cancel,
                  child: const Text('Cancel'),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
  unawaited(navigator.push(route));

  return () {
    if (!route.isActive) return;
    // Popped when it is on top, so it leaves with its usual fade; removed
    // from underneath otherwise, so nothing above it is disturbed.
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  };
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kib = bytes / 1024;
  if (kib < 1024) return '${kib.toStringAsFixed(kib >= 10 ? 0 : 1)} KB';
  final mib = kib / 1024;
  return '${mib.toStringAsFixed(mib >= 10 ? 0 : 1)} MB';
}

/// Dialog state rendered independently by deterministic previews and goldens.
enum CompressionDialogPreviewKind {
  /// Page-specific quality override.
  pageQuality,

  /// All-pages-100 warning.
  passThrough,

  /// Copy-or-overwrite choice.
  destination,

  /// Exact candidate did not reduce bytes.
  noBenefit,

  /// Cancellable determinate commit progress.
  progress,
}

/// Inert rendering of each compression dialog for visual verification.
///
/// The interactive screen uses the same keys, copy, and controls above. This
/// surface removes navigation callbacks so IDE previews and golden tests can
/// render a dialog without first driving an asynchronous route.
class CompressionDialogPreview extends StatelessWidget {
  /// Creates one deterministic dialog state.
  const CompressionDialogPreview({required this.kind, super.key});

  /// Dialog to render.
  final CompressionDialogPreviewKind kind;

  @override
  Widget build(BuildContext context) => switch (kind) {
    CompressionDialogPreviewKind.pageQuality => AlertDialog(
      title: const Text('Page 2 quality'),
      content: Slider(
        key: PdfEditKeys.compressPageSlider,
        min: 30,
        max: 100,
        divisions: 70,
        value: 50,
        onChanged: (_) {},
      ),
      actions: <Widget>[
        TextButton(
          key: PdfEditKeys.compressUseDocumentQuality,
          onPressed: () {},
          child: const Text('Use document quality'),
        ),
        TextButton(onPressed: () {}, child: const Text('Cancel')),
        FilledButton(onPressed: () {}, child: const Text('Apply')),
      ],
    ),
    CompressionDialogPreviewKind.passThrough => AlertDialog(
      key: PdfEditKeys.compressPassThroughDialog,
      title: const Text('Keep full quality?'),
      content: const Text(
        'Every page is at 100%. The PDF may not become smaller.',
      ),
      actions: <Widget>[
        TextButton(
          key: PdfEditKeys.compressAdjustQuality,
          onPressed: () {},
          child: const Text('Adjust quality'),
        ),
        FilledButton(
          key: PdfEditKeys.compressContinuePassThrough,
          onPressed: () {},
          child: const Text('Continue'),
        ),
      ],
    ),
    CompressionDialogPreviewKind.destination => AlertDialog(
      key: PdfEditKeys.compressDestinationDialog,
      title: const Text('Where should it be saved?'),
      content: const Text(
        'A copy preserves the original. Overwrite safely replaces it after verification.',
      ),
      actions: <Widget>[
        TextButton(onPressed: () {}, child: const Text('Cancel')),
        OutlinedButton(
          key: PdfEditKeys.compressDestinationCopy,
          onPressed: () {},
          child: const Text('Save as copy'),
        ),
        FilledButton(
          key: PdfEditKeys.compressDestinationOverwrite,
          onPressed: () {},
          child: const Text('Overwrite original'),
        ),
      ],
    ),
    CompressionDialogPreviewKind.noBenefit => AlertDialog(
      key: PdfEditKeys.compressNoBenefitDialog,
      title: const Text('No size reduction'),
      content: const Text('The result is 3.1 MB. Save it anyway?'),
      actions: <Widget>[
        TextButton(onPressed: () {}, child: const Text('Adjust quality')),
        FilledButton(
          key: PdfEditKeys.compressContinueNoBenefit,
          onPressed: () {},
          child: const Text('Save anyway'),
        ),
      ],
    ),
    CompressionDialogPreviewKind.progress => AlertDialog(
      key: PdfEditKeys.compressProgressDialog,
      title: const Text('Saving compressed PDF'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const LinearProgressIndicator(
            key: PdfEditKeys.compressProgressIndicator,
            value: 0.62,
          ),
          SizedBox(height: context.tokens.spacing.m),
          const Text('62 percent'),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: PdfEditKeys.compressCancelJob,
          onPressed: () {},
          child: const Text('Cancel'),
        ),
      ],
    ),
  };
}
