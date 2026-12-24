/// The unlock screen.
library;

import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/features/app_security/domain/app_lock.dart';
import 'package:doc_scanly/features/app_security/presentation/cubit/app_lock_cubit.dart';
import 'package:doc_scanly/features/app_security/presentation/security_keys.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// Stands between a launch and the library when the lock is enabled.
///
/// Renders **nothing about any document** — no title, no thumbnail, no count.
/// That is not incidental: this screen is laid over the whole application
/// while the gate reports locked, and it has no access to a document reader to
/// leak from even if it wanted to.
///
/// Keys: [SecurityKeys.unlockScreen] on the root. The keys are normative and
/// come from `specs/app-security/spec.md`.
class UnlockScreen extends StatefulWidget {
  /// Creates the unlock screen.
  const UnlockScreen({
    super.key,
    this.onOpenSettings,
    this.promptOnOpen = true,
  });

  /// Invoked when the user opens the system settings to enrol a credential.
  final VoidCallback? onOpenSettings;

  /// Whether to raise the system prompt as soon as the screen appears.
  ///
  /// True in the application, because making the user tap "Unlock" before the
  /// prompt they expected is a step with one option. False in tests, previews
  /// and goldens, where an automatic prompt would fire on every render.
  final bool promptOnOpen;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen>
    with WidgetsBindingObserver {
  /// Whether this screen has been drawn at least once.
  bool _drawn = false;

  /// Whether the automatic prompt has already been raised for this screen.
  bool _prompted = false;

  @override
  void initState() {
    super.initState();

    if (widget.promptOnOpen) {
      WidgetsBinding.instance.addObserver(this);

      // After the first frame: raising a system dialogue during build leaves
      // the screen behind it unpainted, so a dismissed prompt reveals nothing
      // but a blank rectangle.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _drawn = true;
        _promptOnceInFront();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _promptOnceInFront();
  }

  /// Raises the system prompt, once, as soon as the application is in front.
  ///
  /// This screen is first drawn while the application is still on its way back
  /// from the background, and a prompt asked for then is refused by the system
  /// — the user would return to an error instead of a fingerprint prompt. So
  /// the prompt waits for the application to be fully resumed.
  ///
  /// Once only, because the prompt itself takes the application out of the
  /// foreground and returns it: prompting on every return would raise a second
  /// prompt the moment the first was dismissed.
  void _promptOnceInFront() {
    if (!mounted || !_drawn || _prompted) return;

    // No reported state means a host that has no lifecycle to report, such as
    // a widget test; there the application is as in front as it will ever be.
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;

    _prompted = true;
    context.read<AppLockCubit>().authenticate();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<AppLockCubit, AppLockState>(
      builder: (context, state) {
        final tokens = context.tokens;
        final spacing = tokens.spacing;
        final cubit = context.read<AppLockCubit>();

        return Scaffold(
          key: SecurityKeys.unlockScreen,
          body: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(spacing.xxl),
              child: ConstrainedBox(
                // Width-limited rather than stretched: on a tablet a centred
                // column reads as a lock screen, and a full-width one reads as
                // an empty page.
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.mist,
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(spacing.xl),
                          child: Icon(
                            Icons.lock_outline,
                            size: 48,
                            color: tokens.ink,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: spacing.xl),
                    Text(
                      AppLockRules.unlockTitle,
                      style: AppTypography.screenTitle(context),
                      textAlign: TextAlign.center,
                    ),
                    SizedBox(height: spacing.m),
                    Text(
                      AppLockRules.unlockInstruction,
                      style: AppTypography.body(
                        context,
                      )?.copyWith(color: tokens.slate),
                      textAlign: TextAlign.center,
                    ),
                    if (state.message != null) ...[
                      SizedBox(height: spacing.xl),
                      Semantics(
                        key: SecurityKeys.unlockMessage,
                        // A live region, so a screen reader announces a
                        // rejection without the user having to go looking for
                        // the text that appeared.
                        liveRegion: true,
                        child: Text(
                          state.message!,
                          style: AppTypography.body(
                            context,
                          )?.copyWith(color: tokens.danger),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                    SizedBox(height: spacing.xxl),
                    if (state.isAuthenticating)
                      const CircularProgressIndicator(
                        key: SecurityKeys.authenticatingIndicator,
                      )
                    else if (state.canRetry)
                      Semantics(
                        button: true,
                        label: AppLockRules.unlockSemanticsLabel,
                        excludeSemantics: true,
                        child: FilledButton.icon(
                          key: SecurityKeys.unlockRetryButton,
                          onPressed: cubit.authenticate,
                          icon: const Icon(Icons.fingerprint),
                          label: const Text(AppLockRules.unlockActionLabel),
                        ),
                      ),
                    if (state.needsDeviceSetup &&
                        widget.onOpenSettings != null) ...[
                      SizedBox(height: spacing.m),
                      // Offered *instead of* a retry, not alongside it: nothing
                      // the user does here can succeed until they enrol
                      // something, so a retry button would be inert.
                      TextButton(
                        key: SecurityKeys.openSettingsButton,
                        onPressed: widget.onOpenSettings,
                        child: const Text('Open device settings'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
