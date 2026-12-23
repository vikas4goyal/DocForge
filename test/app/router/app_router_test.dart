import 'package:doc_scanly/app/router/app_router.dart';
import 'package:doc_scanly/app/router/app_routes.dart';
import 'package:doc_scanly/app/router/route_gates.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/features/app_security/presentation/widgets/app_lock_shield.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/marker_screens.dart';

/// Pumps the router at [location] with the given gate states.
///
/// The lock is not the router's to enforce any more — the root widget lays the
/// unlock screen over the router — so the router is pumped under the same
/// shield here. The lock tests below then hold the pair to what the router's
/// redirect used to guarantee on its own.
Future<GoRouter> pumpRouter(
  WidgetTester tester, {
  String location = AppRoutes.home,
  bool locked = false,
  bool needsOnboarding = false,
  bool includeStorageLocation = false,
}) async {
  final screens = markerScreens(includeStorageLocation: includeStorageLocation);
  final lockGate = FakeAppLockGate(isLocked: locked);
  final router = createAppRouter(
    guard: RouteGuard(
      onboardingGate: FakeOnboardingGate(needsOnboarding: needsOnboarding),
    ),
    screens: screens,
    initialLocation: location,
  );

  await tester.pumpWidget(
    MaterialApp.router(
      routerConfig: router,
      builder: (context, child) => AppLockShield(
        gate: lockGate,
        lockScreen: screens.unlock,
        child: child!,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  group('every route resolves', () {
    final expected = <String, String>{
      AppRoutes.home: 'home',
      AppRoutes.scan: 'scan',
      AppRoutes.documents: 'documents',
      AppRoutes.folders: 'folders',
      AppRoutes.search: 'search',
      AppRoutes.favourites: 'favourites',
      AppRoutes.archive: 'archive',
      AppRoutes.trash: 'trash',
      AppRoutes.settings: 'settings',
      AppRoutes.about: 'about',
      AppRoutes.privacy: 'privacy',
    };

    for (final entry in expected.entries) {
      testWidgets('${entry.key} renders ${entry.value}', (tester) async {
        await pumpRouter(tester, location: entry.key);

        expect(find.text(entry.value), findsOneWidget);
      });
    }

    testWidgets('every declared route is covered by this test', (tester) async {
      // Guards against a route being added to AppRoutes.all without a test.
      final untested = AppRoutes.all
          .where((r) => r != AppRoutes.onboarding)
          .where((r) => !expected.containsKey(r))
          .toList();

      expect(untested, isEmpty, reason: 'untested routes: $untested');
    });
  });

  group('parameterised routes', () {
    testWidgets('document detail receives its typed id', (tester) async {
      await pumpRouter(
        tester,
        location: AppRoutes.documentDetail(const DocumentId('doc-42')),
      );

      expect(find.text('documentDetail:doc-42'), findsOneWidget);
    });

    testWidgets('document viewer resolves directly without building Detail', (
      tester,
    ) async {
      await pumpRouter(
        tester,
        location: AppRoutes.documentView(const DocumentId('doc-42')),
      );

      expect(find.text('viewer:doc-42'), findsOneWidget);
      expect(find.text('documentDetail:doc-42'), findsNothing);
    });

    testWidgets('document edit receives its typed id', (tester) async {
      await pumpRouter(
        tester,
        location: AppRoutes.documentEdit(const DocumentId('doc-7')),
      );

      expect(find.text('documentEdit:doc-7'), findsOneWidget);
    });

    testWidgets('folder detail receives its typed id', (tester) async {
      await pumpRouter(
        tester,
        location: AppRoutes.folderDetail(const FolderId('folder-3')),
      );

      expect(find.text('folderDetail:folder-3'), findsOneWidget);
    });

    test('location builders produce the documented paths', () {
      expect(AppRoutes.documentDetail(const DocumentId('a')), '/documents/a');
      expect(
        AppRoutes.documentEdit(const DocumentId('a')),
        '/documents/a/edit',
      );
      expect(
        AppRoutes.documentView(const DocumentId('a')),
        '/documents/a/view',
      );
      expect(AppRoutes.folderDetail(const FolderId('b')), '/folders/b');
    });
  });

  group('iOS-only storage route', () {
    testWidgets('is registered when iOS composition supplies the screen', (
      tester,
    ) async {
      await pumpRouter(
        tester,
        location: AppRoutes.storageLocation,
        includeStorageLocation: true,
      );

      expect(find.text('storageLocation'), findsOneWidget);
    });

    testWidgets('is absent from Android composition', (tester) async {
      await pumpRouter(tester, location: AppRoutes.storageLocation);

      expect(find.text('That page does not exist'), findsOneWidget);
      expect(find.text('storageLocation'), findsNothing);
    });

    test('typed destination uses the stable location', () {
      expect(const StorageLocationRoute().location, AppRoutes.storageLocation);
      expect(AppRoutes.iosOnly, [AppRoutes.storageLocation]);
      expect(AppRoutes.all, isNot(contains(AppRoutes.storageLocation)));
    });
  });

  group('unknown routes', () {
    testWidgets('show a not-found state with a way back to Home', (
      tester,
    ) async {
      await pumpRouter(tester, location: '/does/not/exist');

      expect(find.byKey(const Key('route_not_found_screen')), findsOneWidget);
      expect(find.text('That page does not exist'), findsOneWidget);
    });

    testWidgets('do not crash the application', (tester) async {
      await pumpRouter(tester, location: '/nonsense');

      expect(tester.takeException(), isNull);
    });

    testWidgets('the way back actually returns to Home', (tester) async {
      await pumpRouter(tester, location: '/nope');

      await tester.tap(find.text('Go to Home'));
      await tester.pumpAndSettle();

      expect(find.text('home'), findsOneWidget);
    });
  });

  group('lock gate', () {
    testWidgets('a locked app shows the unlock screen instead of Home', (
      tester,
    ) async {
      await pumpRouter(tester, locked: true);

      expect(find.text('unlock'), findsOneWidget);
      expect(find.text('home', skipOffstage: false), findsNothing);
    });

    testWidgets('a locked app cannot reach a document', (tester) async {
      await pumpRouter(
        tester,
        location: AppRoutes.documentDetail(const DocumentId('doc-1')),
        locked: true,
      );

      // No document title, thumbnail or content may render behind the lock —
      // and here it is not even built, painted or not.
      expect(find.text('unlock'), findsOneWidget);
      expect(
        find.textContaining('documentDetail', skipOffstage: false),
        findsNothing,
      );
    });

    testWidgets('a locked app reveals no route at all', (tester) async {
      // The redirect used to be what covered "every route". With the lock above
      // the router, this is the same promise stated over the whole route table.
      for (final route in AppRoutes.all) {
        await pumpRouter(tester, location: route, locked: true);

        expect(find.text('unlock'), findsOneWidget, reason: route);
        expect(
          find.byType(Navigator, skipOffstage: false),
          findsNothing,
          reason: '$route was built behind the lock',
        );
      }
    });

    testWidgets('an unlocked app does not show the unlock screen', (
      tester,
    ) async {
      await pumpRouter(tester);

      expect(find.text('unlock', skipOffstage: false), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('the unlock screen is not a route', (tester) async {
      // A location for it would be a second way to reach it, and a way to be
      // left on it with nothing underneath.
      await pumpRouter(tester, location: '/unlock');

      expect(find.text('unlock', skipOffstage: false), findsNothing);
      expect(find.text('Go to Home'), findsOneWidget);
    });
  });

  group('onboarding gate', () {
    testWidgets('a first launch shows onboarding', (tester) async {
      await pumpRouter(tester, needsOnboarding: true);

      expect(find.text('onboarding'), findsOneWidget);
    });

    testWidgets('a first launch cannot reach any other route', (tester) async {
      await pumpRouter(
        tester,
        location: AppRoutes.settings,
        needsOnboarding: true,
      );

      expect(find.text('onboarding'), findsOneWidget);
      expect(find.text('settings'), findsNothing);
    });

    testWidgets('a returning user goes straight to Home', (tester) async {
      await pumpRouter(tester);

      expect(find.text('home'), findsOneWidget);
      expect(find.text('onboarding'), findsNothing);
    });

    testWidgets('onboarding is unreachable once complete', (tester) async {
      await pumpRouter(tester, location: AppRoutes.onboarding);

      expect(find.text('onboarding'), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });
  });

  group('gate ordering', () {
    testWidgets('the lock is evaluated before onboarding', (tester) async {
      // Both gates active. The lock must win, so nothing renders before
      // authentication — including onboarding.
      await pumpRouter(tester, locked: true, needsOnboarding: true);

      expect(find.text('unlock'), findsOneWidget);
      expect(find.text('onboarding', skipOffstage: false), findsNothing);
    });

    testWidgets('onboarding follows once the app is unlocked', (tester) async {
      await pumpRouter(tester, needsOnboarding: true);

      expect(find.text('onboarding'), findsOneWidget);
      expect(find.text('unlock', skipOffstage: false), findsNothing);
    });
  });

  group('RouteGuard', () {
    RouteGuard guard({bool locked = false, bool needsOnboarding = false}) =>
        RouteGuard(
          lockGate: FakeAppLockGate(isLocked: locked),
          onboardingGate: FakeOnboardingGate(needsOnboarding: needsOnboarding),
        );

    test('allows any route when both gates are open', () {
      expect(guard().redirectFor(AppRoutes.home), isNull);
      expect(guard().redirectFor(AppRoutes.settings), isNull);
    });

    test('takes no part in the lock', () {
      // The lock is enforced above the router. A redirect here as well would
      // replace the page stack on every re-lock, which is the loss of the
      // user's place the overlay exists to prevent — so a locked gate must
      // change nothing about where navigation goes.
      for (final onboarding in [true, false]) {
        for (final route in [...AppRoutes.all, '/documents/x', '/unlock']) {
          expect(
            guard(locked: true, needsOnboarding: onboarding).redirectFor(route),
            guard(needsOnboarding: onboarding).redirectFor(route),
            reason: '$route is redirected differently while locked',
          );
        }
      }
    });

    test('does not redirect the onboarding route to itself', () {
      expect(
        guard(needsOnboarding: true).redirectFor(AppRoutes.onboarding),
        isNull,
      );
    });

    test('sends a returning user away from onboarding', () {
      expect(guard().redirectFor(AppRoutes.onboarding), AppRoutes.home);
    });

    test('no route redirects to itself, for any gate combination', () {
      // A self-redirect is the classic router hang; this asserts the whole
      // matrix rather than the cases that happened to come to mind.
      for (final locked in [true, false]) {
        for (final onboarding in [true, false]) {
          final g = guard(locked: locked, needsOnboarding: onboarding);
          for (final route in AppRoutes.all) {
            expect(
              g.redirectFor(route),
              isNot(route),
              reason:
                  '$route redirects to itself '
                  '(locked: $locked, onboarding: $onboarding)',
            );
          }
        }
      }
    });

    test('redirects always converge within one further step', () {
      // Following a redirect must land somewhere allowed, or the router loops.
      for (final locked in [true, false]) {
        for (final onboarding in [true, false]) {
          final g = guard(locked: locked, needsOnboarding: onboarding);
          for (final route in AppRoutes.all) {
            final first = g.redirectFor(route);
            if (first == null) continue;

            expect(
              g.redirectFor(first),
              isNull,
              reason:
                  '$route -> $first still redirects '
                  '(locked: $locked, onboarding: $onboarding)',
            );
          }
        }
      }
    });
  });
}
