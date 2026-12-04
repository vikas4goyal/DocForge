/// Pushed screens opened from the Settings destination.
library;

import 'dart:async';

import 'package:doc_scanly/core/failures/failure_messages.dart';
import 'package:doc_scanly/core/formatting/display_formatting.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/theme/app_typography.dart';
import 'package:doc_scanly/features/app_settings/domain/app_settings.dart';
import 'package:doc_scanly/features/app_settings/presentation/cubit/settings_cubit.dart';
import 'package:doc_scanly/features/app_settings/presentation/settings_keys.dart';
import 'package:doc_scanly/features/app_settings/presentation/widgets/settings_widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

/// Selects a directory through the current platform's document picker.
///
/// Returns the selected path, or null when the user cancels. Platform failures
/// may be thrown and are converted to visible feedback by the calling screen.
typedef DirectoryPicker = Future<String?> Function();

/// Creates typed routes for every pushed Settings detail screen.
abstract final class SettingsDetailRoutes {
  /// Creates the default-save-location route for [currentPath].
  ///
  /// [pickDirectory] supplies the platform edge and [onSelected] persists an
  /// accepted choice. Picker cancellation returns null and causes no write.
  static Route<void> saveLocation({
    required String? currentPath,
    required DirectoryPicker pickDirectory,
    required Future<void> Function(String? path) onSelected,
  }) => MaterialPageRoute<void>(
    builder: (_) => DefaultSaveLocationScreen(
      currentPath: currentPath,
      pickDirectory: pickDirectory,
      onSelected: onSelected,
    ),
  );

  /// Creates storage details backed by [settings].
  ///
  /// [onManageLocation] is absent on platforms without cloud library storage.
  static Route<void> storage({
    required SettingsCubit settings,
    VoidCallback? onManageLocation,
  }) => MaterialPageRoute<void>(
    builder: (_) => BlocProvider<SettingsCubit>.value(
      value: settings,
      child: StorageDetailsScreen(onManageLocation: onManageLocation),
    ),
  );
}

/// Chooses whether exports ask each time or start in a preferred folder.
class DefaultSaveLocationScreen extends StatelessWidget {
  /// Creates the default-save-location screen.
  ///
  /// [currentPath] is null for “Ask each time”; [pickDirectory] is an injected
  /// platform edge and [onSelected] persists an accepted value.
  const DefaultSaveLocationScreen({
    required this.currentPath,
    required this.pickDirectory,
    required this.onSelected,
    super.key,
  });

  /// The selected directory, or null when every export asks.
  final String? currentPath;

  /// Opens the platform directory picker.
  final DirectoryPicker pickDirectory;

  /// Persists a path, or null for “Ask each time.”
  final Future<void> Function(String? path) onSelected;

  @override
  Widget build(BuildContext context) {
    final asksEachTime = currentPath == null;
    final tokens = context.tokens;
    final selectedMark = Icon(Icons.check, color: tokens.accent);

    return Scaffold(
      key: SettingsKeys.saveLocationScreen,
      appBar: AppBar(title: const Text('Default save location')),
      body: _SettingsDetailWidth(
        child: ListView(
          padding: EdgeInsets.only(bottom: tokens.spacing.xl),
          children: [
            SettingsGroup(
              children: [
                Semantics(
                  label: SettingsSemantics.askEachTime(selected: asksEachTime),
                  button: true,
                  selected: asksEachTime,
                  excludeSemantics: true,
                  child: ListTile(
                    key: SettingsKeys.saveLocationAskEachTime,
                    title: const Text(SettingsCopy.systemSaveLocation),
                    subtitle: const Text(
                      'Choose a destination whenever you export',
                    ),
                    trailing: asksEachTime ? selectedMark : null,
                    onTap: () => unawaited(_askEachTime(context)),
                  ),
                ),
                Semantics(
                  label: SettingsSemantics.chooseFolder,
                  button: true,
                  excludeSemantics: true,
                  child: ListTile(
                    key: SettingsKeys.saveLocationChooseFolder,
                    title: const Text('Choose a folder…'),
                    // The full path here, where the user is deciding, so two
                    // folders with the same name can be told apart.
                    subtitle: currentPath == null
                        ? null
                        : Text(
                            '${SettingsCopy.exportsStartHere}:\n$currentPath',
                          ),
                    trailing: currentPath == null
                        ? const Icon(Icons.chevron_right)
                        : selectedMark,
                    onTap: () => unawaited(_chooseFolder(context)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _askEachTime(BuildContext context) async {
    await onSelected(null);
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> _chooseFolder(BuildContext context) async {
    try {
      final path = await pickDirectory();
      // Cancellation is deliberately a no-op: null is also the persisted
      // meaning of “Ask each time,” but cancelling is not selecting it.
      if (path == null || path.isEmpty) return;
      await onSelected(path);
      if (context.mounted) Navigator.of(context).pop();
    } on Object {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The folder picker could not be opened.')),
      );
    }
  }
}

/// Displays current document storage usage and its management actions.
class StorageDetailsScreen extends StatefulWidget {
  /// Creates storage details backed by the nearest [SettingsCubit].
  ///
  /// [onManageLocation] is supplied only where iCloud library storage exists.
  const StorageDetailsScreen({super.key, this.onManageLocation});

  /// Opens the platform's library storage-location screen.
  final VoidCallback? onManageLocation;

  @override
  State<StorageDetailsScreen> createState() => _StorageDetailsScreenState();
}

class _StorageDetailsScreenState extends State<StorageDetailsScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(context.read<SettingsCubit>().refreshStorage());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: SettingsKeys.storageScreen,
      appBar: AppBar(
        title: const Text('Storage'),
        actions: [
          IconButton(
            key: SettingsKeys.storageRefresh,
            tooltip: SettingsSemantics.refreshStorage,
            onPressed: context.read<SettingsCubit>().refreshStorage,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: BlocBuilder<SettingsCubit, SettingsState>(
        builder: (context, state) {
          final storage = state.storage;
          final tokens = context.tokens;
          final spacing = tokens.spacing;
          final gutter = spacing.gutterFor(MediaQuery.sizeOf(context).width);
          return _SettingsDetailWidth(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                gutter,
                spacing.xl,
                gutter,
                spacing.xxl,
              ),
              children: [
                if (state.isRefreshingStorage) const LinearProgressIndicator(),
                if (state.storageFailure != null) ...[
                  SizedBox(height: spacing.l),
                  Text(
                    state.storageFailure!.presentation.message,
                    style: AppTypography.body(
                      context,
                    )?.copyWith(color: tokens.danger),
                  ),
                ],
                SizedBox(height: spacing.xl),
                Text(
                  storage == null
                      ? '—'
                      : DisplayFormatting.fileSize(storage.totalBytes),
                  style: AppTypography.screenTitle(context),
                ),
                SizedBox(height: spacing.s),
                Text(
                  storage == null
                      ? 'Storage usage is not available yet'
                      : '${storage.documentCount} '
                            '${storage.documentCount == 1 ? 'document' : 'documents'}',
                  style: AppTypography.body(
                    context,
                  )?.copyWith(color: tokens.slate),
                ),
                if (widget.onManageLocation != null) ...[
                  SizedBox(height: spacing.xxl),
                  Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      key: SettingsKeys.storageManageLocation,
                      leading: const Icon(Icons.cloud_outlined),
                      title: const Text('Manage storage location'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: widget.onManageLocation,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SettingsDetailWidth extends StatelessWidget {
  const _SettingsDetailWidth({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: child,
    ),
  );
}
