/// The two blocking states a scan can start in.
///
/// Both are full-screen rather than a banner: neither leaves anything usable
/// behind them, and the spec requires each to carry its own specific recovery
/// rather than a generic retry.
library;

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/features/document_scanning/presentation/scan_keys.dart';
import 'package:flutter/material.dart';

/// Shown when camera permission has been refused.
class ScanPermissionDeniedView extends StatelessWidget {
  /// Creates the permission-denied view.
  const ScanPermissionDeniedView({
    required this.permanentlyDenied,
    required this.onOpenSettings,
    super.key,
    this.onRetry,
  });

  /// Whether the user chose "don't ask again".
  ///
  /// Decides which control is offered: re-requesting a permanently denied
  /// permission shows no system prompt, so a retry button would do nothing at
  /// all — the worst kind of control.
  final bool permanentlyDenied;

  /// Opens the system settings.
  final VoidCallback onOpenSettings;

  /// Re-requests the permission. Ignored when [permanentlyDenied].
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return _ScanBlockingView(
      viewKey: ScanKeys.permissionDeniedView,
      icon: Icons.no_photography_outlined,
      title: 'Camera permission not granted',
      // States what the permission is for and where to change it, not merely
      // that it is missing.
      message: permanentlyDenied
          ? 'DocScanly needs camera access to scan documents. Open Settings '
                'and turn on Camera for DocScanly.'
          : 'DocScanly needs camera access to scan documents. Try again, or '
                'turn on Camera for DocScanly in Settings.',
      colour: theme.colorScheme.primary,
      actions: [
        if (permanentlyDenied)
          FilledButton(
            key: ScanKeys.permissionSettingsButton,
            onPressed: onOpenSettings,
            child: const Text('Open settings'),
          )
        else ...[
          FilledButton(
            key: ScanKeys.permissionRetryButton,
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: ScanKeys.permissionSettingsButton,
            onPressed: onOpenSettings,
            child: const Text('Open settings'),
          ),
        ],
      ],
    );
  }
}

/// Explains why DocScanly needs the camera, before the system prompt.
///
/// Pops `true` for "Continue", which goes on to the system permission prompt,
/// and `false` for "Not now", which leaves the camera closed.
class CameraAccessDialog extends StatelessWidget {
  /// Creates the camera-access explanation.
  const CameraAccessDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: ScanKeys.cameraAccessDialog,
      icon: const ExcludeSemantics(child: Icon(Icons.photo_camera_outlined)),
      title: const Text('Camera access'),
      content: const Text(
        'DocScanly needs your camera to scan documents. It is used only to '
        'capture the pages you scan, and images stay on this device.\n\n'
        'Next, your device will ask whether to allow camera access.',
      ),
      actions: [
        TextButton(
          key: ScanKeys.cameraAccessNotNowButton,
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Not now'),
        ),
        FilledButton(
          key: ScanKeys.cameraAccessContinueButton,
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

/// Shown when the camera could not be started.
class ScanCameraErrorView extends StatelessWidget {
  /// Creates the camera-error view.
  const ScanCameraErrorView({
    required this.failure,
    required this.onRetry,
    required this.onImportInstead,
    super.key,
  });

  /// Why the camera is unusable.
  final Failure failure;

  /// Tries to open the camera again.
  final VoidCallback onRetry;

  /// Offers the photo library instead.
  ///
  /// Required by the spec: a camera that another app is holding may stay held,
  /// and a user with a photo of the document already taken should not be stuck.
  final VoidCallback onImportInstead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return _ScanBlockingView(
      viewKey: ScanKeys.cameraErrorView,
      icon: Icons.videocam_off_outlined,
      title: 'The camera is unavailable',
      message: failure.presentation.message,
      colour: theme.colorScheme.error,
      actions: [
        FilledButton(
          key: ScanKeys.cameraRetryButton,
          onPressed: onRetry,
          child: const Text('Try again'),
        ),
        const SizedBox(height: 8),
        TextButton(
          key: ScanKeys.importInsteadButton,
          onPressed: onImportInstead,
          child: const Text('Choose from gallery instead'),
        ),
      ],
    );
  }
}

/// Shared layout for the two blocking scan states.
class _ScanBlockingView extends StatelessWidget {
  const _ScanBlockingView({
    required this.viewKey,
    required this.icon,
    required this.title,
    required this.message,
    required this.colour,
    required this.actions,
  });

  final Key viewKey;
  final IconData icon;
  final String title;
  final String message;
  final Color colour;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      key: viewKey,
      child: SingleChildScrollView(
        // Scrollable so every control stays reachable at the maximum system
        // text scale rather than being clipped off the bottom.
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Decorative: the heading below carries the meaning, so announcing
            // an icon name would only add noise for a screen reader.
            ExcludeSemantics(child: Icon(icon, size: 48, color: colour)),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ...actions,
          ],
        ),
      ),
    );
  }
}
