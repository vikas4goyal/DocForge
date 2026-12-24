/// The root widget.
///
/// Holds the things that must exist above every screen: the dependency graph,
/// the router, the Material 3 themes, and the lock that stands in front of all
/// of them. Everything else is reached through a route.
library;

import 'package:doc_scanly/app/app_dependencies.dart';
import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/storage/storage_keys.dart';
import 'package:doc_scanly/core/theme/app_theme.dart';
import 'package:doc_scanly/core/theme/theme_mode_controller.dart';
import 'package:doc_scanly/features/app_security/presentation/widgets/app_lock_shield.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The DocScanly application.
class DocScanlyApp extends StatelessWidget {
  /// Creates the root widget over an already-built [dependencies] graph and
  /// [router].
  ///
  /// Both are constructed in `main` rather than here so that a test can supply
  /// fakes without the widget reaching for anything itself.
  const DocScanlyApp({
    required this.dependencies,
    required this.router,
    required this.themeMode,
    required this.lockGate,
    required this.lockScreen,
    super.key,
  });

  /// The dependency graph made available to every screen.
  final AppDependencies dependencies;

  /// The router owning every route in the application.
  final GoRouter router;

  /// Which theme to apply, and a way to observe changes to it.
  ///
  /// Listened to rather than read once: the spec requires an explicit theme
  /// selection in settings to apply without a restart, and settings is several
  /// routes below this widget. The initial value is the persisted preference
  /// read from [PreferenceKeys.themeMode] by the composition root.
  final ThemeModeController themeMode;

  /// Reports whether the application is locked.
  ///
  /// Required, with no default: an application built without its lock would
  /// show every document to whoever opened it, and that must not be something
  /// a caller can do by leaving an argument out.
  final AppLockGate lockGate;

  /// Builds the screen shown over everything while [lockGate] reports locked.
  final WidgetBuilder lockScreen;

  @override
  Widget build(BuildContext context) {
    return AppDependenciesScope(
      dependencies: dependencies,
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: themeMode,
        builder: (context, mode, _) => MaterialApp.router(
          title: 'DocScanly',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          highContrastTheme: AppTheme.highContrastLight,
          highContrastDarkTheme: AppTheme.highContrastDark,
          // Supplying both themes plus a mode is what makes a *system* dark-mode
          // change re-render without a restart; rebuilding on the notifier is
          // what makes an *explicit* selection do the same.
          themeMode: mode,
          routerConfig: router,
          // The lock goes here, between the application's themes and its
          // router, rather than being a route. Everything a navigator shows —
          // pages, dialogs, sheets — is inside `child`, so all of it is hidden
          // together and none of it is torn down to show the lock screen.
          builder: (context, child) => AppLockShield(
            gate: lockGate,
            lockScreen: lockScreen,
            child: child!,
          ),
        ),
      ),
    );
  }
}
