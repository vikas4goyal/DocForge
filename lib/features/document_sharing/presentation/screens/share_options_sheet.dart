/// The sheet offering every way a document can leave the application.
library;

import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/app_state_views.dart';
import 'package:doc_scanly/features/document_sharing/domain/share_content.dart';
import 'package:doc_scanly/features/document_sharing/presentation/cubit/share_cubit.dart';
import 'package:doc_scanly/features/document_sharing/presentation/cubit/share_state.dart';
import 'package:doc_scanly/features/document_sharing/presentation/share_keys.dart';
import 'package:doc_scanly/features/document_sharing/presentation/widgets/share_widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// The share options for one document.
///
/// Designed to be shown as a modal bottom sheet, but built as an ordinary
/// widget so previews, goldens and widget tests can render it directly rather
/// than having to drive a sheet open first.
///
/// Keys: [ShareKeys.sheet] on the root, and one key per option. The keys are
/// normative and come from `specs/document-sharing/spec.md`.
class ShareOptionsSheet extends StatelessWidget {
  /// Creates the sheet.
  const ShareOptionsSheet({super.key, this.onDone});

  /// Invoked once content has been handed over or an export has been written.
  ///
  /// The sheet does not dismiss itself: whether it closes is a decision for
  /// whoever opened it, and a sheet that closed itself would be untestable
  /// without a navigator.
  final ValueChanged<ShareState>? onDone;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ShareCubit, ShareState>(
      listenWhen: (previous, current) =>
          previous.status != current.status &&
          current.status == ShareStatus.done,
      listener: (context, state) => onDone?.call(state),
      builder: (context, state) => SafeArea(
        key: ShareKeys.sheet,
        child: switch (state.status) {
          ShareStatus.preparing => _Preparing(state: state),
          ShareStatus.exporting => _Preparing(state: state),
          ShareStatus.failure => _Failure(state: state),
          _ => _Options(state: state),
        },
      ),
    );
  }
}

/// The list of options.
class _Options extends StatelessWidget {
  const _Options({required this.state});

  final ShareState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ShareCubit>();
    final spacing = context.tokens.spacing;
    final gutter = spacing.gutterFor(MediaQuery.sizeOf(context).width);

    String label(ShareAction action, ShareFormat format) =>
        ShareRules.optionSemanticsLabel(
          action,
          format,
          title: state.title,
          pageCount: state.pageCount,
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.exportConfirmation case final confirmation?)
          Semantics(
            liveRegion: true,
            child: Padding(
              key: ShareKeys.exportDone,
              padding: EdgeInsets.fromLTRB(gutter, spacing.m, gutter, 0),
              child: _Notice(
                icon: Icons.check_circle_outline,
                text: confirmation,
              ),
            ),
          ),
        if (state.status == ShareStatus.cancelled)
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, spacing.m, gutter, 0),
            child: const _Notice(
              icon: Icons.info_outline,
              text: 'Export cancelled. No file was written.',
            ),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, spacing.l, gutter, spacing.s),
          child: Text(
            state.title.isEmpty ? 'Share' : state.title,
            style: AppTypography.sectionTitle(context),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ShareOptionTile(
          key: ShareKeys.pdfButton,
          label: 'Share PDF',
          icon: Icons.picture_as_pdf_outlined,
          semanticsLabel: label(ShareAction.share, ShareFormat.pdf),
          onTap: cubit.sharePdf,
        ),
        ShareOptionTile(
          key: ShareKeys.imagesButton,
          label: 'Share pages as images',
          icon: Icons.image_outlined,
          semanticsLabel: label(ShareAction.share, ShareFormat.images),
          onTap: cubit.shareImages,
        ),
        Divider(height: spacing.l, indent: gutter, endIndent: gutter),
        ShareOptionTile(
          key: ShareKeys.printButton,
          label: 'Print',
          icon: Icons.print_outlined,
          semanticsLabel: label(ShareAction.print, ShareFormat.pdf),
          onTap: cubit.printDocument,
        ),
        ShareOptionTile(
          key: ShareKeys.exportButton,
          label: 'Export to device storage',
          icon: Icons.save_alt_outlined,
          semanticsLabel: label(ShareAction.export, ShareFormat.pdf),
          onTap: cubit.export,
        ),
        SizedBox(height: spacing.s),
      ],
    );
  }
}

/// A one-line status above the options, on a mist container.
class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.mist,
        borderRadius: tokens.radii.containerRadius,
      ),
      child: Padding(
        padding: EdgeInsets.all(tokens.spacing.m),
        child: Row(
          children: [
            ExcludeSemantics(child: Icon(icon, color: tokens.slate)),
            SizedBox(width: tokens.spacing.m),
            Expanded(child: Text(text, style: AppTypography.body(context))),
          ],
        ),
      ),
    );
  }
}

/// The progress view shown while content is prepared.
class _Preparing extends StatelessWidget {
  const _Preparing({required this.state});

  final ShareState state;

  @override
  Widget build(BuildContext context) {
    final progress = state.progress;

    return Padding(
      key: ShareKeys.progressIndicator,
      padding: EdgeInsets.symmetric(vertical: context.tokens.spacing.s),
      child: AppProgressIndicator(
        completed: progress?.completed ?? 0,
        total: progress?.total ?? 0,
        label: state.progressLabel,
        // Only a page render can be cancelled; handing a single file to the
        // share sheet is over before a cancel control could be pressed.
        cancelKey: ShareKeys.cancelButton,
        onCancel: state.format == ShareFormat.images
            ? context.read<ShareCubit>().cancel
            : null,
      ),
    );
  }
}

/// The error view shown when an operation could not be completed.
class _Failure extends StatelessWidget {
  const _Failure({required this.state});

  final ShareState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ShareCubit>();

    return Padding(
      key: ShareKeys.errorView,
      padding: EdgeInsets.symmetric(vertical: context.tokens.spacing.s),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppErrorView(
            failure: state.failure!,
            // Every recovery from here returns to the options, whichever one
            // the failure calls for. Supplying only `onRetry` would leave a
            // full device — whose recovery is "manage storage" — with a message
            // and no way forward, which is the situation the spec's "clear
            // message and a working recovery action" exists to prevent.
            onRetry: cubit.dismissError,
            onGoBack: cubit.dismissError,
            onOpenSettings: cubit.dismissError,
            retryKey: ShareKeys.errorRetryButton,
          ),
          // Offered only for "nothing can receive this", which is the one
          // failure the spec answers with a different action rather than a
          // retry.
          if (state.canOfferExportInstead)
            TextButton(
              key: ShareKeys.errorExportButton,
              onPressed: cubit.export,
              child: const Text('Export to device storage instead'),
            ),
        ],
      ),
    );
  }
}
