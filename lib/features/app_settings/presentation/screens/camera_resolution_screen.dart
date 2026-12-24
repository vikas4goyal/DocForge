/// Capability-driven camera-resolution Settings screen.
library;

import 'dart:async';

import 'package:doc_scanly/core/contracts/models/camera_resolution.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/core/permissions/permission_service.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/core/widgets/app_state_views.dart';
import 'package:doc_scanly/features/app_settings/domain/app_settings.dart';
import 'package:doc_scanly/features/app_settings/presentation/cubit/settings_cubit.dart';
import 'package:doc_scanly/features/app_settings/presentation/settings_keys.dart';
import 'package:doc_scanly/features/app_settings/presentation/widgets/settings_widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// Lists only resolution choices the active camera can satisfy.
class CameraResolutionScreen extends StatefulWidget {
  /// Creates the screen.
  const CameraResolutionScreen({
    required this.onBack,
    super.key,
    this.onOpenSettings,
  });

  /// Returns to the parent Settings screen.
  final VoidCallback onBack;

  /// Opens this application's page in the system settings.
  ///
  /// Needed when camera access has been refused for good: the system will not
  /// ask again, so Settings is the only place it can be granted. When null the
  /// screen opens the settings itself, so the control is never missing just
  /// because whoever pushed this screen had nothing to pass.
  final VoidCallback? onOpenSettings;

  @override
  State<CameraResolutionScreen> createState() => _CameraResolutionScreenState();
}

class _CameraResolutionScreenState extends State<CameraResolutionScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    context.read<SettingsCubit>().loadCameraResolutionOptions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;

    // Back from Settings, most likely. Only a final refusal is looked at
    // again: that state can change nowhere else, and re-asking after a first
    // refusal would raise the system prompt again the moment it was dismissed
    // — the prompt itself sends the app to the background and back.
    final cubit = context.read<SettingsCubit>();
    final current = cubit.state;
    if (current.cameraResolutionStatus == CameraResolutionStatus.failure &&
        _needsSettings(current.cameraResolutionFailure)) {
      cubit.loadCameraResolutionOptions(refresh: true);
    }
  }

  /// Whether [failure] is one only the system settings can put right.
  static bool _needsSettings(Failure? failure) =>
      failure?.presentation.action == RecoveryAction.openSettings;

  /// Opens the system settings when nothing was supplied to do it.
  static void _openSystemSettings() =>
      unawaited(const PluginPermissionService().openSettings());

  void _retry() => context.read<SettingsCubit>().loadCameraResolutionOptions(
    // A retry must re-query the camera, not replay a cached answer.
    refresh: true,
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: SettingsKeys.cameraResolutionScreen,
      appBar: AppBar(
        title: const Text('Camera resolution'),
        leading: BackButton(onPressed: widget.onBack),
      ),
      body: BlocBuilder<SettingsCubit, SettingsState>(
        builder: (context, state) => SafeArea(
          child: switch (state.cameraResolutionStatus) {
            CameraResolutionStatus.idle ||
            CameraResolutionStatus.loading => const AppLoadingIndicator(
              semanticsLabel: 'Loading camera resolutions',
            ),
            CameraResolutionStatus.failure
                when _needsSettings(state.cameraResolutionFailure) =>
              _AccessRefused(
                failure: state.cameraResolutionFailure!,
                onOpenSettings: widget.onOpenSettings ?? _openSystemSettings,
                onRetry: _retry,
              ),
            CameraResolutionStatus.failure => AppErrorView(
              failure: state.cameraResolutionFailure ?? const Failure.camera(),
              onRetry: _retry,
              retryKey: SettingsKeys.cameraResolutionRetry,
            ),
            CameraResolutionStatus.unavailable => _ResolutionList(
              state: state,
              capabilitiesUnavailable: true,
            ),
            CameraResolutionStatus.supported => _ResolutionList(state: state),
          },
        ),
      ),
    );
  }
}

/// Camera access has been refused and can only be granted in Settings.
///
/// The shared error view offers one control per failure, and for this one that
/// is "Open settings". Retry is kept beside it: the user comes back from
/// Settings to this screen, and without it the only way to look again was to
/// leave the screen and come back.
class _AccessRefused extends StatelessWidget {
  const _AccessRefused({
    required this.failure,
    required this.onOpenSettings,
    required this.onRetry,
  });

  final Failure failure;
  final VoidCallback onOpenSettings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppErrorView(
              failure: failure,
              onOpenSettings: onOpenSettings,
              retryKey: SettingsKeys.cameraResolutionOpenSettings,
            ),
            TextButton(
              key: SettingsKeys.cameraResolutionRetry,
              onPressed: onRetry,
              child: const Text('Try again'),
            ),
            SizedBox(height: context.tokens.spacing.xl),
          ],
        ),
      ),
    );
  }
}

class _ResolutionList extends StatelessWidget {
  const _ResolutionList({
    required this.state,
    this.capabilitiesUnavailable = false,
  });

  final SettingsState state;
  final bool capabilitiesUnavailable;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<SettingsCubit>();
    final supported = state.supportedCameraResolutions;
    final desired = state.settings.cameraResolution;
    final maximum = const DesiredCameraResolution.fullResolution().resolve(
      supported,
    );
    final resolved = desired.resolve(supported);
    final selectedTier = desired.when<CameraResolutionTier?>(
      fullResolution: () => null,
      tier: (tier) => tier,
    );
    final fellBack =
        selectedTier != null &&
        resolved != null &&
        resolved.tier != selectedTier;

    final tokens = context.tokens;
    final spacing = tokens.spacing;
    final gutter = spacing.gutterFor(MediaQuery.sizeOf(context).width);
    final notice = AppTypography.body(context)?.copyWith(color: tokens.slate);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: EdgeInsets.only(top: spacing.l, bottom: spacing.xl),
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Choose source capture dimensions before cropping and PDF '
                    'quality scaling.',
                    style: AppTypography.body(context),
                  ),
                  if (capabilitiesUnavailable)
                    Padding(
                      padding: EdgeInsets.only(top: spacing.m),
                      child: Text(
                        'Exact choices are unavailable. Full resolution '
                        'requests the camera’s maximum and uses the actual '
                        'captured size.',
                        style: notice,
                      ),
                    ),
                  if (fellBack)
                    Padding(
                      padding: EdgeInsets.only(top: spacing.m),
                      child: Text(
                        '${selectedTier.label} is unavailable on this camera. '
                        'Using ${resolved.displayLabel}.',
                        style: notice,
                      ),
                    ),
                ],
              ),
            ),
            SettingsGroup(
              children: [
                _ResolutionOption(
                  optionKey: SettingsKeys.cameraResolutionOption('full'),
                  title: 'Full resolution',
                  dimensions: maximum == null
                      ? 'Camera maximum'
                      : '${maximum.width} × ${maximum.height}',
                  selected: desired is FullCameraResolution,
                  onSelected: () => cubit.setCameraResolution(
                    const DesiredCameraResolution.fullResolution(),
                  ),
                ),
                for (final resolution in supported)
                  _ResolutionOption(
                    optionKey: SettingsKeys.cameraResolutionOption(
                      resolution.tier.id,
                    ),
                    title: resolution.tier.label,
                    dimensions: '${resolution.width} × ${resolution.height}',
                    selected: selectedTier == resolution.tier,
                    onSelected: () => cubit.setCameraResolution(
                      DesiredCameraResolution.tier(resolution.tier),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ResolutionOption extends StatelessWidget {
  const _ResolutionOption({
    required this.optionKey,
    required this.title,
    required this.dimensions,
    required this.selected,
    required this.onSelected,
  });

  final Key optionKey;
  final String title;
  final String dimensions;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$title, $dimensions',
      selected: selected,
      button: true,
      excludeSemantics: true,
      child: RadioGroup<bool>(
        groupValue: selected,
        onChanged: (_) => onSelected(),
        child: RadioListTile<bool>(
          key: optionKey,
          value: true,
          title: Text(title),
          subtitle: Text(dimensions),
        ),
      ),
    );
  }
}
