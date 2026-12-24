/// Proves the root widget itself puts the lock in front of the application.
///
/// What the lock hides, and that hiding costs the user nothing, is tested in
/// `test/features/app_security/lock_navigation_test.dart` against a tree that
/// test builds for itself. This is the same journey through the real
/// [DocScanlyApp], so the guarantee is known to hold for the widget the
/// application actually runs and not only for a faithful copy of it.
library;

import 'dart:async';

import 'package:doc_scanly/app/app.dart';
import 'package:doc_scanly/app/fake_dependencies.dart';
import 'package:doc_scanly/app/router/app_router.dart';
import 'package:doc_scanly/app/router/app_routes.dart';
import 'package:doc_scanly/app/router/route_gates.dart';
import 'package:doc_scanly/core/theme/theme_mode_controller.dart';
import 'package:doc_scanly/features/app_security/application/usecases/app_lock_usecases.dart';
import 'package:doc_scanly/features/app_security/infrastructure/repositories/local_auth_authenticator.dart';
import 'package:doc_scanly/features/app_security/presentation/widgets/app_lock_observer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../support/marker_screens.dart';

void main() {
  Future<({AppLockGateImpl gate, GoRouter router})> pumpApp(
    WidgetTester tester, {
    bool lockEnabled = true,
  }) async {
    final gate = AppLockGateImpl(
      IsAppLockEnabled(InMemoryAppLockConfiguration(enabled: lockEnabled)),
    );
    addTearDown(gate.dispose);
    await gate.load();

    final screens = markerScreens();
    final router = createAppRouter(
      guard: RouteGuard(onboardingGate: FakeOnboardingGate()),
      screens: screens,
    );
    addTearDown(router.dispose);
    final themeMode = ThemeModeController();
    addTearDown(themeMode.dispose);

    await tester.pumpWidget(
      // Wrapped exactly as the composition root wraps it.
      AppLockObserver(
        gate: gate,
        child: DocScanlyApp(
          dependencies: buildFakeAppDependencies(),
          router: router,
          themeMode: themeMode,
          lockGate: gate,
          lockScreen: screens.unlock,
        ),
      ),
    );
    await tester.pumpAndSettle();

    return (gate: gate, router: router);
  }

  testWidgets('a cold start with the lock on shows the unlock screen first', (
    tester,
  ) async {
    await pumpApp(tester);

    expect(find.text(RouteMarkers.unlock), findsOneWidget);
    // Not built at all, so there is nothing to flash for a frame.
    expect(find.text(RouteMarkers.home, skipOffstage: false), findsNothing);
    expect(find.byType(Navigator, skipOffstage: false), findsNothing);
  });

  testWidgets('with the lock off the application opens directly', (
    tester,
  ) async {
    await pumpApp(tester, lockEnabled: false);

    expect(find.text(RouteMarkers.home), findsOneWidget);
    expect(find.text(RouteMarkers.unlock, skipOffstage: false), findsNothing);
  });

  testWidgets('going to the background and back returns to the same place', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    app.gate.markUnlocked();
    await tester.pumpAndSettle();

    // Somewhere other than Home, with a dialogue open on top of it.
    unawaited(app.router.push(AppRoutes.settings));
    await tester.pumpAndSettle();
    showDialog<void>(
      context: app.router.routerDelegate.navigatorKey.currentContext!,
      builder: (_) => const AlertDialog(title: Text('Discard changes?')),
    );
    await tester.pumpAndSettle();
    final settings = tester.element(
      find.text(RouteMarkers.settings, skipOffstage: false),
    );

    // The real signal, through the real observer.
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
    // Locked already, before any frame: nothing was awaited or pumped.
    expect(app.gate.isLocked, isTrue);

    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // One frame, the first one drawn on return.
    await tester.pump();

    expect(find.text(RouteMarkers.unlock), findsOneWidget);
    expect(find.text(RouteMarkers.settings), findsNothing);
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.text('Discard changes?').hitTestable(), findsNothing);
    expect(find.semantics.byLabel('Discard changes?'), findsNothing);
    expect(find.semantics.byLabel(RouteMarkers.settings), findsNothing);

    app.gate.markUnlocked();
    await tester.pumpAndSettle();

    expect(find.text(RouteMarkers.unlock, skipOffstage: false), findsNothing);
    expect(find.text('Discard changes?'), findsOneWidget);
    expect(
      tester.element(find.text(RouteMarkers.settings, skipOffstage: false)),
      same(settings),
    );

    semantics.dispose();
  });
}
