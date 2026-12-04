/// The shared loading, empty, error and progress views.
///
/// Every capability's spec requires the same four states with the same
/// affordances — a retry on every error, a call to action on every empty state,
/// a semantics label on every control. Building them once here means a feature
/// cannot accidentally ship an error view with no way forward, and it gives the
/// widget tests a single place to verify the contract.
///
/// Each widget takes its key from the caller so the feature-specific keys the
/// specs mandate (`home_error_view`, `search_empty_state`, …) are preserved.
library;

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/core_keys.dart';
import 'package:material_ui/material_ui.dart';

/// A centred loading indicator.
///
/// Announces itself to screen readers so a blind user is told the screen is
/// working rather than being met with silence.
class AppLoadingIndicator extends StatelessWidget {
  /// Creates a loading indicator.
  const AppLoadingIndicator({super.key, this.semanticsLabel = 'Loading'});

  /// Text announced by a screen reader while this indicator is shown.
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        label: semanticsLabel,
        liveRegion: true,
        child: const CircularProgressIndicator.adaptive(),
      ),
    );
  }
}

/// A determinate progress indicator for a long-running operation.
///
/// Shows completed-out-of-total rather than only a bar, because that is what
/// the enhancement, PDF and import specs require the user to see, and it
/// is what a screen reader can announce meaningfully.
class AppProgressIndicator extends StatelessWidget {
  /// Creates a progress indicator for [completed] of [total] units.
  const AppProgressIndicator({
    required this.completed,
    required this.total,
    super.key,
    this.label,
    this.onCancel,
    this.cancelKey,
  });

  /// Units finished so far.
  final int completed;

  /// Total units of work.
  final int total;

  /// Optional description of what is in progress.
  final String? label;

  /// Called when the user cancels. When null, no cancel control is shown.
  final VoidCallback? onCancel;

  /// Key for the cancel control.
  ///
  /// Supplied by the feature rather than fixed here, because five features can
  /// each be cancelled through this one widget: a single shared key would give
  /// a flow one finder matching five different controls, and the wrong one
  /// would be tapped depending only on what happened to be on screen.
  final Key? cancelKey;

  /// Completion as a fraction, or null when the total is unknown.
  double? get _fraction => total <= 0 ? null : completed / total;

  @override
  Widget build(BuildContext context) {
    final progressText = total > 0 ? '$completed of $total' : 'Working';
    final description = label == null ? progressText : '$label — $progressText';

    final tokens = context.tokens;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(tokens.spacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label: description,
              liveRegion: true,
              child: ClipRRect(
                borderRadius: tokens.radii.pillRadius,
                child: LinearProgressIndicator(value: _fraction, minHeight: 6),
              ),
            ),
            SizedBox(height: tokens.spacing.m),
            Text(
              description,
              textAlign: TextAlign.center,
              style: AppTypography.body(context),
            ),
            if (onCancel != null) ...[
              SizedBox(height: tokens.spacing.l),
              TextButton(
                key: cancelKey ?? CoreKeys.progressCancelButton,
                onPressed: onCancel,
                child: const Text('Cancel'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// An empty state with a message and an optional call to action.
class AppEmptyState extends StatelessWidget {
  /// Creates an empty state.
  const AppEmptyState({
    required this.title,
    super.key,
    this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.actionKey,
  }) : assert(
         (actionLabel == null) == (onAction == null),
         'an action needs both a label and a callback',
       );

  /// Short heading describing what is missing.
  final String title;

  /// Optional longer explanation or guidance.
  final String? message;

  /// Optional illustrative icon. Excluded from semantics as decoration.
  final IconData? icon;

  /// Label for the call to action.
  final String? actionLabel;

  /// Called when the call to action is activated.
  final VoidCallback? onAction;

  /// Key applied to the call to action, so feature tests can target it.
  ///
  /// Mirrors [AppErrorView.retryKey]: an empty state's action is named by the
  /// feature's spec, and a shared default key would make every feature's test
  /// match every other feature's button.
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Center(
      child: SingleChildScrollView(
        // Scrollable so the content stays reachable at the maximum system text
        // scale instead of overflowing.
        padding: EdgeInsets.all(tokens.spacing.xl),
        child: ConstrainedBox(
          // Keeps the message a readable measure on a tablet.
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                // Decorative: excluded from the semantics tree so a screen
                // reader does not announce a meaningless icon name.
                ExcludeSemantics(
                  child: _StateBadge(icon: icon!, color: tokens.slate),
                ),
                SizedBox(height: tokens.spacing.l),
              ],
              Text(
                title,
                style: AppTypography.sectionTitle(context),
                textAlign: TextAlign.center,
              ),
              if (message != null) ...[
                SizedBox(height: tokens.spacing.s),
                Text(
                  message!,
                  style: AppTypography.body(
                    context,
                  )?.copyWith(color: tokens.slate),
                  textAlign: TextAlign.center,
                ),
              ],
              if (onAction != null) ...[
                SizedBox(height: tokens.spacing.xl),
                FilledButton(
                  key: actionKey ?? CoreKeys.emptyStateActionButton,
                  onPressed: onAction,
                  child: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// An error view showing a human-readable message and a recovery action.
///
/// Built from a [Failure] rather than a raw string so the message and the
/// offered recovery always match the failure that occurred — the mapping lives
/// in one tested place instead of being re-decided per screen.
class AppErrorView extends StatelessWidget {
  /// Creates an error view for [failure].
  const AppErrorView({
    required this.failure,
    super.key,
    this.onRetry,
    this.onOpenSettings,
    this.onGoBack,
    this.retryKey,
  });

  /// The failure to explain.
  final Failure failure;

  /// Called when the user retries.
  final VoidCallback? onRetry;

  /// Called when the user opens the system settings.
  final VoidCallback? onOpenSettings;

  /// Called when the user returns to the previous screen.
  final VoidCallback? onGoBack;

  /// Key applied to the recovery control, so feature tests can target it.
  final Key? retryKey;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final presentation = failure.presentation;

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(tokens.spacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: _StateBadge(
                  icon: Icons.error_outline,
                  color: tokens.danger,
                ),
              ),
              SizedBox(height: tokens.spacing.l),
              // The message names what failed and what to do about it; the
              // button below is that fix.
              Text(
                presentation.message,
                style: AppTypography.body(context),
                textAlign: TextAlign.center,
              ),
              ...?_recoveryAction(context, presentation.action),
            ],
          ),
        ),
      ),
    );
  }

  /// Builds the control matching [action], or nothing when none applies.
  ///
  /// Returning null rather than an empty widget keeps a bare message on screen
  /// when the caller has supplied no handler, instead of an inert button that
  /// does nothing when tapped.
  List<Widget>? _recoveryAction(BuildContext context, RecoveryAction action) {
    final (callback, label) = switch (action) {
      RecoveryAction.retry => (onRetry, 'Try again'),
      RecoveryAction.openSettings => (onOpenSettings, 'Open settings'),
      RecoveryAction.freeStorage => (onGoBack, 'Manage storage'),
      RecoveryAction.exportInstead => (onRetry, 'Save to device'),
      RecoveryAction.goBack => (onGoBack, 'Go back'),
      RecoveryAction.none => (null, ''),
    };

    if (callback == null) return null;

    return [
      SizedBox(height: context.tokens.spacing.xl),
      FilledButton(
        key: retryKey ?? CoreKeys.errorViewActionButton,
        onPressed: callback,
        child: Text(label),
      ),
    ];
  }
}

/// A state view's icon on a mist disc, so the empty and error states share
/// one quiet shape rather than a bare icon floating on the page.
class _StateBadge extends StatelessWidget {
  const _StateBadge({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return DecoratedBox(
      decoration: BoxDecoration(color: tokens.mist, shape: BoxShape.circle),
      child: Padding(
        padding: EdgeInsets.all(tokens.spacing.l),
        child: Icon(icon, size: 40, color: color),
      ),
    );
  }
}

/// Chooses a layout based on the available width.
///
/// Every screen has to adapt across phone and tablet; routing that decision
/// through one widget keeps the breakpoints consistent and makes the tablet
/// variant straightforward to preview and golden-test.
class ResponsiveLayout extends StatelessWidget {
  /// Creates a responsive layout.
  const ResponsiveLayout({
    required this.compact,
    super.key,
    this.medium,
    this.expanded,
  });

  /// Layout used on phone-width viewports.
  final WidgetBuilder compact;

  /// Layout used on medium viewports. Falls back to [compact].
  final WidgetBuilder? medium;

  /// Layout used on tablet-width viewports. Falls back to [medium].
  final WidgetBuilder? expanded;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (Breakpoints.isExpanded(width)) {
          return (expanded ?? medium ?? compact)(context);
        }
        if (!Breakpoints.isCompact(width)) {
          return (medium ?? compact)(context);
        }
        return compact(context);
      },
    );
  }
}
