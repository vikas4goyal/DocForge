/// The camera capture screen.
library;

import 'dart:async';

import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/features/document_scanning/domain/scan_session.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_cubits.dart';
import 'package:doc_scanly/features/document_scanning/presentation/cubit/scan_states.dart';
import 'package:doc_scanly/features/document_scanning/presentation/scan_keys.dart';
import 'package:doc_scanly/features/document_scanning/presentation/widgets/on_scrim_spinner.dart';
import 'package:doc_scanly/features/document_scanning/presentation/widgets/scan_error_views.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// Builds the live camera preview.
///
/// Injected rather than built here because a `CameraPreview` needs the plugin's
/// controller, which a widget test cannot create — and a screen that reached
/// for one directly could not be tested or previewed at all.
typedef CameraPreviewBuilder = Widget Function(BuildContext context);

/// The opaque surround of the live preview and its controls.
///
/// The palette has no opaque camera colour, only the translucent
/// [AppTokens.cameraScrim] meant for controls laid over the image. The frame
/// around the viewfinder is the same dark in both themes — the preview is a
/// live image of unknown brightness, and a paper surround would bleed through
/// the scrim and make the two themes frame the same photo differently — so it
/// is the scrim at full opacity.
Color _cameraSurround(AppTokens tokens) =>
    tokens.cameraScrim.withValues(alpha: 1);

/// Captures pages with the device camera.
///
/// Releases the camera on every exit path: moving on to review, abandoning the
/// scan, and — as the backstop — the Cubit closing when the route is popped.
class ScanCaptureScreen extends StatefulWidget {
  /// Creates the capture screen.
  const ScanCaptureScreen({
    required this.previewBuilder,
    required this.onFinished,
    required this.onPageCaptured,
    required this.onCancelled,
    required this.onOpenSettings,
    required this.onImportInstead,
    super.key,
  });

  /// Builds the live preview.
  final CameraPreviewBuilder previewBuilder;

  /// Called with the captured pages once the user is done.
  final VoidCallback onFinished;

  /// Called with each page as it is captured, before the flow moves on.
  ///
  /// Gives the page straight to the editors while the document is still in
  /// front of the user: edges are never more obviously wrong than in the second
  /// after the shot, and correcting there saves finding the page again in a
  /// list later.
  final Future<void> Function(int index, CapturedPage page) onPageCaptured;

  /// Called when the user abandons the scan.
  final VoidCallback onCancelled;

  /// Opens the system settings so camera access can be granted.
  final VoidCallback onOpenSettings;

  /// Offers the photo library instead of the camera.
  final VoidCallback onImportInstead;

  @override
  State<ScanCaptureScreen> createState() => _ScanCaptureScreenState();
}

class _ScanCaptureScreenState extends State<ScanCaptureScreen>
    with WidgetsBindingObserver {
  /// Set by whichever exit is taken first, and never cleared.
  ///
  /// Every way out awaits something before it leaves — the camera being
  /// released, the session being discarded — and the controls stay live while
  /// it does. Without this a second tap in that gap, or Cancel pressed while a
  /// shot is still being taken, ran a second exit: two pops, the second of
  /// which removed the screen *underneath* this one.
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Straight to the system permission prompt: no custom message in front of
    // it (App Review guideline 5.1.1(iv)). A refusal lands on the
    // permission-denied view, which links to Settings.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(context.read<ScanCaptureCubit>().start());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Settings, most likely: if access was granted there, the camera
    // should simply open rather than leave the refusal on screen.
    if (state != AppLifecycleState.resumed || _leaving || !mounted) return;
    unawaited(context.read<ScanCaptureCubit>().recheckCameraAccess());
  }

  /// Abandons the scan and leaves.
  Future<void> _cancel() async {
    if (_leaving) return;
    _leaving = true;

    await context.read<ScanCaptureCubit>().abandon();
    // Gone already — the system back gesture, say — so there is nothing left
    // of this screen to leave, and the callback would pop someone else's.
    if (!mounted) return;
    widget.onCancelled();
  }

  /// Keeps what was captured and leaves.
  Future<void> _finish() async {
    if (_leaving) return;
    final cubit = context.read<ScanCaptureCubit>();
    // Not while a shot is being taken. Leaving now would release the camera
    // under it, and the page — one the user watched being captured — would
    // land after this screen had stopped handing pages on. The control is
    // drawn disabled for the same stretch; this covers the frame before it is.
    if (cubit.state.status == ScanCaptureStatus.capturing) return;
    _leaving = true;

    await cubit.release();
    if (!mounted) return;
    widget.onFinished();
  }

  /// Takes one page and, outside batch mode, leaves with it.
  Future<void> _shoot() async {
    if (_leaving) return;
    final cubit = context.read<ScanCaptureCubit>();

    final before = cubit.pages.length;
    await cubit.capture();
    // Cancelled, or closed, while the shot was being taken: the session this
    // page belonged to has been thrown away.
    if (_leaving || !mounted) return;

    // Only when a page actually landed: a refused permission or a full disk
    // leaves the count unchanged, and opening an editor over nothing would
    // turn a failed shot into a puzzle.
    if (cubit.pages.length > before) {
      await widget.onPageCaptured(cubit.pages.length - 1, cubit.pages.last);
      if (_leaving || !mounted) return;
    }

    // In batch mode the preview stays put for the next page, which is exactly
    // what batch mode means.
    if (!cubit.state.batchMode && cubit.pages.isNotEmpty) {
      _leaving = true;
      // Navigation does not need to wait for the native camera controller to
      // dispose. `release` and Cubit teardown are both idempotent, so the crop
      // preview can open while the device resource is released in the
      // background.
      unawaited(cubit.release());
      widget.onFinished();
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ScanCaptureCubit, ScanCaptureState>(
      listenWhen: (previous, current) =>
          previous.failure != current.failure && current.failure != null,
      listener: (context, state) {
        // A failure while the preview is running — a failed capture, a failed
        // torch — is transient: the camera still works and the captured pages
        // are intact, so it belongs in a snackbar rather than on a full screen.
        if (state.status != ScanCaptureStatus.failure) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(state.message ?? '')));
        }
      },
      builder: (context, state) {
        final tokens = context.tokens;
        // The blocking failure views are ordinary themed screens with nothing
        // behind them; only a running camera gets the dark camera chrome.
        final cameraChrome = state.status != ScanCaptureStatus.failure;
        final surround = cameraChrome ? _cameraSurround(tokens) : null;
        final onSurround = cameraChrome ? tokens.cameraOnScrim : null;

        return Scaffold(
          key: ScanKeys.cameraScreen,
          backgroundColor: surround,
          appBar: AppBar(
            backgroundColor: surround,
            foregroundColor: onSurround,
            // No tonal tint when content scrolls beneath: the camera chrome is
            // one flat surround.
            surfaceTintColor: Colors.transparent,
            title: _PageCounter(count: state.pageCount, colour: onSurround),
            leading: IconButton(
              key: ScanKeys.captureCancelButton,
              tooltip: 'Cancel scanning',
              onPressed: _cancel,
              icon: const Icon(Icons.close),
            ),
            actions: [
              if (state.status == ScanCaptureStatus.ready)
                _TorchToggle(isOn: state.torchOn),
            ],
          ),
          body: switch (state.status) {
            ScanCaptureStatus.failure when state.isPermissionDenied =>
              ScanPermissionDeniedView(
                permanentlyDenied: state.isPermanentlyDenied,
                onOpenSettings: widget.onOpenSettings,
                onRetry: () => context.read<ScanCaptureCubit>().start(),
              ),
            ScanCaptureStatus.failure => ScanCameraErrorView(
              failure: state.failure ?? cameraUnavailableFailure,
              onRetry: () => context.read<ScanCaptureCubit>().start(),
              onImportInstead: widget.onImportInstead,
            ),
            ScanCaptureStatus.idle || ScanCaptureStatus.preparing =>
              const Center(child: OnScrimSpinner()),
            ScanCaptureStatus.ready || ScanCaptureStatus.capturing => Stack(
              fit: StackFit.expand,
              children: [
                widget.previewBuilder(context),
                Positioned(
                  top: tokens.spacing.m,
                  left: tokens.spacing.m,
                  right: tokens.spacing.m,
                  child: Center(
                    child: Semantics(
                      label: state.resolutionLabel,
                      liveRegion: true,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.cameraScrim,
                          borderRadius: tokens.radii.containerRadius,
                        ),
                        child: Padding(
                          key: ScanKeys.cameraResolutionStatus,
                          padding: EdgeInsets.symmetric(
                            horizontal: tokens.spacing.m,
                            vertical: tokens.spacing.xs,
                          ),
                          child: Text(
                            state.resolutionLabel.replaceAll(', ', ' • '),
                            style: AppTypography.supporting(
                              context,
                            )?.copyWith(color: tokens.cameraOnScrim),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (state.status == ScanCaptureStatus.capturing)
                  const Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(minHeight: 3),
                  ),
              ],
            ),
          },
          bottomNavigationBar: state.status == ScanCaptureStatus.failure
              ? null
              : _CaptureControls(
                  state: state,
                  onShutter: _shoot,
                  onDone: _finish,
                ),
        );
      },
    );
  }
}

/// The shutter, batch toggle and done control.
class _CaptureControls extends StatelessWidget {
  const _CaptureControls({
    required this.state,
    required this.onShutter,
    required this.onDone,
  });

  final ScanCaptureState state;

  /// Takes a page. Owned by the screen, which decides whether to leave after.
  final VoidCallback onShutter;

  /// Leaves with the pages captured so far.
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return ColoredBox(
      color: _cameraSurround(tokens),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            vertical: tokens.spacing.l,
            horizontal: tokens.spacing.xl,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _BatchModeToggle(enabled: state.batchMode),
              _ShutterButton(enabled: state.canCapture, onPressed: onShutter),
              _DoneButton(
                // Held back while a shot is in flight, so the page being taken
                // is part of what Done leaves with.
                enabled:
                    state.pageCount > 0 &&
                    state.status != ScanCaptureStatus.capturing,
                onPressed: onDone,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The shutter.
class _ShutterButton extends StatelessWidget {
  const _ShutterButton({required this.enabled, required this.onPressed});

  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Semantics(
      button: true,
      enabled: enabled,
      label: ScanSemantics.capturePage,
      child: ExcludeSemantics(
        // The one accent control on the screen: everything else over the
        // camera is drawn in the on-scrim colour, so the eye lands here.
        child: IconButton.filled(
          key: ScanKeys.shutterButton,
          onPressed: enabled ? onPressed : null,
          style: IconButton.styleFrom(
            backgroundColor: tokens.accent,
            foregroundColor: tokens.onAccent,
            // Disabled stays legible against the dark surround rather than
            // taking the theme's disabled colours, which assume paper.
            disabledBackgroundColor: tokens.cameraOnScrim.withValues(
              alpha: 0.12,
            ),
            disabledForegroundColor: tokens.cameraOnScrim.withValues(
              alpha: 0.38,
            ),
          ),
          iconSize: 40,
          // Comfortably beyond the 48dp minimum: the shutter is the control
          // the user reaches for one-handed while holding a page steady.
          constraints: const BoxConstraints(minWidth: 72, minHeight: 72),
          icon: const Icon(Icons.camera_alt),
        ),
      ),
    );
  }
}

/// The batch-mode toggle.
class _BatchModeToggle extends StatelessWidget {
  const _BatchModeToggle({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      toggled: enabled,
      label: enabled ? 'Batch mode on' : 'Batch mode off',
      child: ExcludeSemantics(
        child: IconButton(
          key: ScanKeys.batchModeToggle,
          onPressed: () =>
              context.read<ScanCaptureCubit>().setBatchMode(enabled: !enabled),
          // On-scrim in both states — the filled and outlined icons carry the
          // state — so the shutter stays the only accent on the screen.
          color: context.tokens.cameraOnScrim,
          constraints: const BoxConstraints(
            minWidth: AppTheme.minimumTouchTarget,
            minHeight: AppTheme.minimumTouchTarget,
          ),
          icon: Icon(enabled ? Icons.burst_mode : Icons.burst_mode_outlined),
        ),
      ),
    );
  }
}

/// The torch toggle.
class _TorchToggle extends StatelessWidget {
  const _TorchToggle({required this.isOn});

  final bool isOn;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      toggled: isOn,
      label: isOn ? 'Flash on' : 'Flash off',
      child: ExcludeSemantics(
        child: IconButton(
          key: ScanKeys.flashToggle,
          onPressed: () => context.read<ScanCaptureCubit>().setTorch(on: !isOn),
          color: context.tokens.cameraOnScrim,
          constraints: const BoxConstraints(
            minWidth: AppTheme.minimumTouchTarget,
            minHeight: AppTheme.minimumTouchTarget,
          ),
          icon: Icon(isOn ? Icons.flash_on : Icons.flash_off),
        ),
      ),
    );
  }
}

/// The control that finishes capturing.
class _DoneButton extends StatelessWidget {
  const _DoneButton({required this.enabled, required this.onPressed});

  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: ScanSemantics.reviewCaptured,
      child: ExcludeSemantics(
        child: IconButton(
          key: ScanKeys.doneButton,
          onPressed: enabled ? onPressed : null,
          color: context.tokens.cameraOnScrim,
          disabledColor: context.tokens.cameraOnScrim.withValues(alpha: 0.38),
          constraints: const BoxConstraints(
            minWidth: AppTheme.minimumTouchTarget,
            minHeight: AppTheme.minimumTouchTarget,
          ),
          icon: const Icon(Icons.check_circle_outline),
        ),
      ),
    );
  }
}

/// How many pages have been captured so far.
class _PageCounter extends StatelessWidget {
  const _PageCounter({required this.count, this.colour});

  final int count;

  /// The text colour; null takes the app bar's own.
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final label = count == 1 ? '1 page captured' : '$count pages captured';

    return Semantics(
      // Announced as it changes, so a screen-reader user gets confirmation
      // that the shutter actually fired.
      liveRegion: true,
      label: label,
      child: ExcludeSemantics(
        child: Text(
          key: ScanKeys.pageCounter,
          '$count',
          style: AppTypography.sectionTitle(context)?.copyWith(color: colour),
        ),
      ),
    );
  }
}
