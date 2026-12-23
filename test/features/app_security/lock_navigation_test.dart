/// Navigation tests for the application lock.
///
/// The property under test is the one the spec states most strongly: with the
/// lock enabled, **no document title, thumbnail or content renders before
/// authentication succeeds** — on launch and on resume alike. It is asserted
/// with the real router under the real shield, mounted the way the root widget
/// mounts them, because that is where it is actually enforced: the lock screen
/// is laid over everything the router shows, so no screen has to remember to
/// check.
///
/// The second property is the one the shield was introduced for: locking must
/// not cost the user their place. Whatever was open — a pushed page, text half
/// typed, a dialogue — is still there, in the same state, after unlocking.
///
/// A note on the assertions. `find.text` skips widgets that are offstage, so
/// "finds nothing" alone would pass for content that is merely unpainted but
/// still focusable or readable by a screen reader. Each guarantee is therefore
/// asserted on the thing it is about: the semantics tree for accessibility, hit
/// testing for touch, focus for the keyboard, and the widget tree itself for
/// "was never built".
library;

import 'dart:async';

import 'package:doc_scanly/app/router/app_router.dart';
import 'package:doc_scanly/app/router/app_routes.dart';
import 'package:doc_scanly/app/router/route_gates.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/features/app_security/application/usecases/app_lock_usecases.dart';
import 'package:doc_scanly/features/app_security/infrastructure/repositories/local_auth_authenticator.dart';
import 'package:doc_scanly/features/app_security/presentation/widgets/app_lock_shield.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const _noteField = Key('note_field');
const _lockScreenButton = Key('lock_screen_button');

/// A stand-in for a screen that would show document content.
///
/// Every route renders one of these, carrying a title no locked launch may
/// reveal, and a field whose text is state that only survives if the screen
/// itself does.
class _DocumentContent extends StatefulWidget {
  const _DocumentContent(this.label);

  final String label;

  @override
  State<_DocumentContent> createState() => _DocumentContentState();
}

class _DocumentContentState extends State<_DocumentContent> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Text('Invoice 2026 — ${widget.label}'),
          const Text('4 pages'),
          const TextField(key: _noteField),
        ],
      ),
    );
  }
}

Widget _documentContent(String label) => _DocumentContent(label);

/// The lock screen. Deliberately see-through, with nothing painted behind its
/// one button: the shield, not the screen it is handed, is what must keep the
/// application underneath out of sight and out of reach.
Widget _lockScreen(BuildContext context) => Scaffold(
  backgroundColor: Colors.transparent,
  body: Center(
    child: TextButton(
      key: _lockScreenButton,
      onPressed: () {},
      child: const Text('Locked'),
    ),
  ),
);

AppScreens _screens() => AppScreens(
  onboarding: (_) => _documentContent('onboarding'),
  unlock: _lockScreen,
  home: (_) => _documentContent('home'),
  scan: (_, _) => _documentContent('scan'),
  documents: (_) => _documentContent('documents'),
  viewer: (_, _) => _documentContent('viewer'),
  documentDetail: (_, _) => _documentContent('detail'),
  documentEdit: (_, _) => _documentContent('edit'),
  folders: (_) => _documentContent('folders'),
  folderDetail: (_, _) => _documentContent('folder'),
  favourites: (_) => _documentContent('favourites'),
  archive: (_) => _documentContent('archive'),
  trash: (_) => _documentContent('trash'),
  search: (_) => _documentContent('search'),
  settings: (_) => _documentContent('settings'),
  about: (_) => _documentContent('about'),
  privacy: (_) => _documentContent('privacy'),
);

/// What a test needs to drive the locked application.
typedef _App = ({
  AppLockGateImpl gate,
  GoRouter router,
  List<bool> backHandlingReports,
});

/// Document content anywhere in the widget tree, painted or not.
final _anyContent = find.textContaining('Invoice 2026', skipOffstage: false);

/// Document content a finger could reach.
final _touchableContent = find.textContaining('Invoice 2026').hitTestable();

/// Document content a screen reader could read.
final _readableContent = find.semantics.byLabel(RegExp('Invoice 2026'));

void main() {
  Future<_App> pumpAt(
    WidgetTester tester,
    String location, {
    bool lockEnabled = true,
    bool onboardingComplete = true,
    Failure? readFailure,
    bool load = true,
  }) async {
    final configuration = InMemoryAppLockConfiguration(
      enabled: lockEnabled,
      failure: readFailure,
    );
    final gate = AppLockGateImpl(IsAppLockEnabled(configuration));
    addTearDown(gate.dispose);

    // Loaded before the first frame, exactly as the composition root does it:
    // the shield must never have to guess.
    if (load) await gate.load();

    final screens = _screens();
    final router = createAppRouter(
      guard: RouteGuard(
        onboardingGate: FakeOnboardingGate(
          needsOnboarding: !onboardingComplete,
        ),
      ),
      screens: screens,
      initialLocation: location,
    );
    addTearDown(router.dispose);

    // What the shield lets the framework hear about who handles system back.
    final backHandlingReports = <bool>[];

    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        // The same seam the root widget uses. The listener sits where the
        // framework's own does, directly above the shield, and passes on what
        // it hears.
        builder: (context, child) =>
            NotificationListener<NavigationNotification>(
              onNotification: (notification) {
                backHandlingReports.add(notification.canHandlePop);
                return false;
              },
              child: AppLockShield(
                gate: gate,
                lockScreen: screens.unlock,
                child: child!,
              ),
            ),
      ),
    );
    await tester.pumpAndSettle();

    return (
      gate: gate,
      router: router,
      backHandlingReports: backHandlingReports,
    );
  }

  /// The location the router is showing, pushed pages included.
  String locationOf(GoRouter router) =>
      router.routerDelegate.currentConfiguration.last.matchedLocation;

  group('a locked launch', () {
    testWidgets('shows the unlock screen instead of Home', (tester) async {
      await pumpAt(tester, AppRoutes.home);

      expect(find.text('Locked'), findsOneWidget);
      expect(_anyContent, findsNothing);
    });

    testWidgets('builds nothing of the application before authentication', (
      tester,
    ) async {
      // Stronger than "hides": a screen that is never built reads no document,
      // starts no flow and has nothing to flash for a frame.
      await pumpAt(tester, AppRoutes.documents);

      expect(find.byType(Navigator, skipOffstage: false), findsNothing);
      expect(find.byType(_DocumentContent, skipOffstage: false), findsNothing);
    });

    testWidgets('reveals nothing from any deep link', (tester) async {
      // A shared link, a notification tap or a restored route must not be a way
      // round the lock.
      for (final location in [
        AppRoutes.home,
        AppRoutes.documents,
        AppRoutes.favourites,
        AppRoutes.archive,
        AppRoutes.folders,
        AppRoutes.search,
        AppRoutes.settings,
        AppRoutes.scan,
        '/documents/abc',
        '/documents/abc/view',
        '/no-such-route',
      ]) {
        await pumpAt(tester, location);

        expect(
          _anyContent,
          findsNothing,
          reason: '$location leaked document content behind the lock',
        );
        expect(find.text('Locked'), findsOneWidget);
      }
    });

    testWidgets('takes precedence over onboarding', (tester) async {
      // Lock first, unconditionally: onboarding is a screen, and a screen shown
      // behind an enabled lock is still a screen shown behind an enabled lock.
      await pumpAt(tester, AppRoutes.home, onboardingComplete: false);

      expect(find.text('Locked'), findsOneWidget);
      expect(_anyContent, findsNothing);
    });

    testWidgets('stays locked while the setting has not been read', (
      tester,
    ) async {
      // The first frame can be asked for before the secure read has finished.
      await pumpAt(tester, AppRoutes.home, lockEnabled: false, load: false);

      expect(find.text('Locked'), findsOneWidget);
      expect(_anyContent, findsNothing);
    });

    testWidgets('stays locked when the setting cannot be read', (tester) async {
      // An unreadable setting is not a disabled lock. Guessing "off" would open
      // every document to whoever holds the phone the day the keystore fails.
      await pumpAt(
        tester,
        AppRoutes.home,
        lockEnabled: false,
        readFailure: const Failure.secureStorageUnavailable(),
      );

      expect(find.text('Locked'), findsOneWidget);
      expect(_anyContent, findsNothing);
    });
  });

  group('after authenticating', () {
    testWidgets('the destination appears', (tester) async {
      final app = await pumpAt(tester, AppRoutes.documents);

      expect(find.text('Locked'), findsOneWidget);

      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      // The route that was asked for, not Home: the lock stood in front of the
      // destination rather than replacing it.
      expect(find.text('Invoice 2026 — documents'), findsOneWidget);
      expect(_touchableContent, findsOneWidget);
    });

    testWidgets('the unlock screen is gone', (tester) async {
      final app = await pumpAt(tester, AppRoutes.home);

      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      expect(find.text('Locked', skipOffstage: false), findsNothing);
    });

    testWidgets('onboarding follows for a first-time user', (tester) async {
      final app = await pumpAt(
        tester,
        AppRoutes.home,
        onboardingComplete: false,
      );

      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      expect(find.text('Invoice 2026 — onboarding'), findsOneWidget);
    });
  });

  group('returning from the background', () {
    testWidgets('content is hidden again before anything is shown', (
      tester,
    ) async {
      // A launch-only check would let a backgrounded, unlocked session be
      // resumed by whoever picks the phone up.
      final app = await pumpAt(tester, AppRoutes.documents);

      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      expect(_touchableContent, findsOneWidget);

      // Not awaited: the application is told it is being hidden and gets no
      // further chance to run before its next frame.
      unawaited(app.gate.lock());
      await tester.pump();

      expect(find.textContaining('Invoice 2026'), findsNothing);
      expect(_touchableContent, findsNothing);
      expect(find.text('Locked'), findsOneWidget);
    });

    testWidgets('a disabled lock does not re-lock on resume', (tester) async {
      final app = await pumpAt(tester, AppRoutes.home, lockEnabled: false);

      await app.gate.lock();
      await tester.pumpAndSettle();

      expect(_touchableContent, findsOneWidget);
      expect(find.text('Locked'), findsNothing);
    });
  });

  group('what was open survives a re-lock', () {
    testWidgets('a pushed route is still there, in the same state', (
      tester,
    ) async {
      final app = await pumpAt(tester, AppRoutes.home);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      // Two pages deep, with something typed: the state a redirect to an
      // unlock route used to throw away.
      unawaited(app.router.push(AppRoutes.settings));
      await tester.pumpAndSettle();
      unawaited(app.router.push(AppRoutes.about));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_noteField).last, 'half written');
      await tester.pump();

      final before = tester.state(find.byType(_DocumentContent).last);
      expect(locationOf(app.router), AppRoutes.about);

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();
      expect(find.text('Locked'), findsOneWidget);
      expect(_touchableContent, findsNothing);

      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      // The same State object, not an equal-looking new one: a rebuilt screen
      // would have reloaded its document and lost whatever was in flight.
      expect(tester.state(find.byType(_DocumentContent).last), same(before));
      expect(find.text('Invoice 2026 — about'), findsOneWidget);
      expect(find.text('half written'), findsOneWidget);
      expect(locationOf(app.router), AppRoutes.about);

      // And the pages beneath it are still beneath it.
      app.router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Invoice 2026 — settings'), findsOneWidget);
      app.router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Invoice 2026 — home'), findsOneWidget);
    });

    testWidgets('a route pushed straight onto the navigator survives too', (
      tester,
    ) async {
      // Scanning, cropping and saving are pushed imperatively; the router's
      // own list of pages knows nothing about them.
      final app = await pumpAt(tester, AppRoutes.home);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      final navigator = app.router.routerDelegate.navigatorKey.currentState!;
      navigator.push<void>(
        MaterialPageRoute<void>(builder: (_) => _documentContent('cropping')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(_noteField).last, 'page 3 of 7');
      await tester.pump();
      final before = tester.state(find.byType(_DocumentContent).last);

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();
      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      expect(tester.state(find.byType(_DocumentContent).last), same(before));
      expect(find.text('Invoice 2026 — cropping'), findsOneWidget);
      expect(find.text('page 3 of 7'), findsOneWidget);
    });

    testWidgets('locking several times keeps the same application', (
      tester,
    ) async {
      final app = await pumpAt(tester, AppRoutes.documents);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      final before = tester.state(find.byType(_DocumentContent));

      for (var round = 0; round < 3; round++) {
        unawaited(app.gate.lock());
        await tester.pumpAndSettle();
        expect(find.text('Locked'), findsOneWidget);

        app.gate.markUnlocked();
        await tester.pumpAndSettle();
      }

      expect(tester.state(find.byType(_DocumentContent)), same(before));
    });
  });

  group('while locked, the application underneath', () {
    testWidgets('is not in the semantics tree', (tester) async {
      // A screen reader reads the semantics tree, not the pixels: content that
      // is only unpainted would still have its title read aloud.
      final semantics = tester.ensureSemantics();

      final app = await pumpAt(tester, AppRoutes.documents);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      // The control: this is how the content appears when it is exposed.
      expect(_readableContent, findsOne);
      expect(find.semantics.byLabel('4 pages'), findsOne);

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();

      expect(_readableContent, findsNothing);
      expect(find.semantics.byLabel('4 pages'), findsNothing);
      expect(find.semantics.byLabel('Locked'), findsOne);

      semantics.dispose();
    });

    testWidgets('cannot be tapped through the lock screen', (tester) async {
      final app = await pumpAt(tester, AppRoutes.documents);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      final field = tester.getCenter(find.byKey(_noteField));

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();

      // The lock screen here is transparent where the field was, so only the
      // shield stands between the finger and the field.
      await tester.tapAt(field);
      await tester.pump();

      expect(tester.testTextInput.hasAnyClients, isFalse);
      expect(find.byKey(_noteField).hitTestable(), findsNothing);
    });

    testWidgets('gives up the keyboard and cannot be focused', (tester) async {
      final app = await pumpAt(tester, AppRoutes.documents);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(_noteField));
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus;
      expect(tester.testTextInput.hasAnyClients, isTrue);

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();

      // Otherwise a hardware keyboard would go on typing into a field behind
      // the lock screen.
      expect(focused!.hasFocus, isFalse);
      expect(tester.testTextInput.hasAnyClients, isFalse);

      // Tab must land on the lock screen's own control, never on the field.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focused.hasFocus, isFalse);
      expect(tester.testTextInput.hasAnyClients, isFalse);
    });

    testWidgets('does not show through a see-through lock screen', (
      tester,
    ) async {
      final app = await pumpAt(tester, AppRoutes.documents);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      unawaited(app.gate.lock());
      await tester.pumpAndSettle();

      // Offstage: laid out nowhere and painted nowhere, rather than painted
      // and then covered.
      final hidden = tester.widget<Offstage>(
        find
            .ancestor(
              of: find.byType(_DocumentContent, skipOffstage: false),
              matching: find.byType(Offstage, skipOffstage: false),
            )
            .last,
      );
      expect(hidden.offstage, isTrue);
    });
  });

  group('a dialogue open when the application locks', () {
    Future<void> openDialog(WidgetTester tester, _App app) async {
      final context = app.router.routerDelegate.navigatorKey.currentContext!;
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete Invoice 2026?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('is covered: not seen, not tappable, not read aloud', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();

      final app = await pumpAt(tester, AppRoutes.documents);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      await openDialog(tester, app);

      expect(find.text('Delete Invoice 2026?'), findsOneWidget);
      expect(find.semantics.byLabel('Delete Invoice 2026?'), findsOne);
      final deleteButton = tester.getCenter(find.text('Delete'));

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();

      // A dialogue lives on the root navigator, above every page. A lock that
      // was only a page would sit underneath it.
      expect(find.text('Delete Invoice 2026?'), findsNothing);
      expect(find.text('Delete').hitTestable(), findsNothing);
      expect(find.semantics.byLabel('Delete Invoice 2026?'), findsNothing);
      expect(find.semantics.byLabel('Delete'), findsNothing);
      expect(find.text('Locked'), findsOneWidget);

      // Tapping where its button was does not press it.
      await tester.tapAt(deleteButton);
      await tester.pumpAndSettle();
      expect(
        find.text('Delete Invoice 2026?', skipOffstage: false),
        findsOneWidget,
      );

      semantics.dispose();
    });

    testWidgets('is still open after unlocking', (tester) async {
      final app = await pumpAt(tester, AppRoutes.documents);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      await openDialog(tester, app);

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();
      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      expect(find.text('Delete Invoice 2026?'), findsOneWidget);

      // And it works: the question the user was asked can still be answered.
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete Invoice 2026?'), findsNothing);
      expect(find.text('Invoice 2026 — documents'), findsOneWidget);
    });

    testWidgets('a bottom sheet is covered as well', (tester) async {
      final app = await pumpAt(tester, AppRoutes.documents);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();

      showModalBottomSheet<void>(
        context: app.router.routerDelegate.navigatorKey.currentContext!,
        builder: (_) => const SizedBox(
          height: 200,
          child: Center(child: Text('Share Invoice 2026')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Share Invoice 2026'), findsOneWidget);

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();

      expect(find.text('Share Invoice 2026'), findsNothing);
      expect(find.text('Share Invoice 2026').hitTestable(), findsNothing);
      expect(
        find.text('Share Invoice 2026', skipOffstage: false),
        findsOneWidget,
      );
    });
  });

  group('a message raised underneath', () {
    testWidgets('is not shown on the lock screen', (tester) async {
      // A save or an import can finish after the application has locked, and
      // its snack bar names the document. The application's messenger shows a
      // snack bar on every scaffold registered with it — which must not
      // include the lock screen's.
      final app = await pumpAt(tester, AppRoutes.documents);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      final messenger = ScaffoldMessenger.of(
        tester.element(find.byType(_DocumentContent)),
      );

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();

      messenger.showSnackBar(
        const SnackBar(content: Text('Saved Invoice 2026.pdf')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('Saved Invoice 2026.pdf'), findsNothing);
      expect(find.text('Saved Invoice 2026.pdf').hitTestable(), findsNothing);
      expect(find.text('Locked'), findsOneWidget);
    });
  });

  group('system back', () {
    testWidgets('cannot dismiss the lock, nor pop a page behind it', (
      tester,
    ) async {
      final app = await pumpAt(tester, AppRoutes.home);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      unawaited(app.router.push(AppRoutes.settings));
      await tester.pumpAndSettle();

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();

      // The platform delivers back to the application, not to a widget, so
      // without the shield the router would pop Settings unseen.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('Locked'), findsOneWidget);
      expect(_touchableContent, findsNothing);
      expect(locationOf(app.router), AppRoutes.settings);

      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      expect(find.text('Invoice 2026 — settings'), findsOneWidget);

      // Unlocked, back works as it always did.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Invoice 2026 — home'), findsOneWidget);
    });

    testWidgets('cannot dismiss a dialogue behind the lock', (tester) async {
      final app = await pumpAt(tester, AppRoutes.home);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      showDialog<void>(
        context: app.router.routerDelegate.navigatorKey.currentContext!,
        builder: (_) => const AlertDialog(title: Text('Unsaved changes')),
      );
      await tester.pumpAndSettle();

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('Unsaved changes', skipOffstage: false), findsOneWidget);

      // Checked again once unlocked: animations underneath are paused while
      // locked, so a dialogue that had been told to close would still be in the
      // tree above, waiting to finish closing.
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      expect(find.text('Unsaved changes'), findsOneWidget);
    });

    testWidgets('leaves the application from a cold-start lock screen', (
      tester,
    ) async {
      // Nothing has been opened yet, so there is nothing to protect: back does
      // what it does on any first screen.
      final platformCalls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          platformCalls.add(call.method);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await pumpAt(tester, AppRoutes.home);
      await tester.binding.handlePopRoute();
      await tester.pump();

      expect(platformCalls, contains('SystemNavigator.pop'));
      expect(find.text('Locked'), findsOneWidget);
    });

    testWidgets('is handed back to the platform while locked', (tester) async {
      // On Android the framework tells the system whether it will handle the
      // back gesture. Left saying "yes" while locked, the system would hand a
      // back swipe to a page behind the lock screen.
      final app = await pumpAt(tester, AppRoutes.home);
      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      unawaited(app.router.push(AppRoutes.settings));
      await tester.pumpAndSettle();
      expect(app.backHandlingReports.last, isTrue);

      unawaited(app.gate.lock());
      await tester.pumpAndSettle();
      expect(app.backHandlingReports.last, isFalse);

      // Something changing underneath must not turn it back on.
      unawaited(app.router.push(AppRoutes.about));
      await tester.pumpAndSettle();
      expect(app.backHandlingReports.last, isFalse);

      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      expect(app.backHandlingReports.last, isTrue);
    });
  });

  group('with the lock disabled', () {
    testWidgets('the destination is shown immediately', (tester) async {
      await pumpAt(tester, AppRoutes.home, lockEnabled: false);

      expect(_touchableContent, findsOneWidget);
      expect(find.text('Locked', skipOffstage: false), findsNothing);
    });
  });

  group('the lock screen', () {
    testWidgets('is built afresh for each lock', (tester) async {
      // Each lock gets its own prompt, and no message from an earlier failed
      // attempt is still showing.
      final app = await pumpAt(tester, AppRoutes.home);
      final first = tester.element(find.byKey(_lockScreenButton));

      app.gate.markUnlocked();
      await tester.pumpAndSettle();
      unawaited(app.gate.lock());
      await tester.pumpAndSettle();

      expect(tester.element(find.byKey(_lockScreenButton)), isNot(same(first)));
    });

    testWidgets('can be used: its own controls take taps', (tester) async {
      await pumpAt(tester, AppRoutes.home);

      expect(find.byKey(_lockScreenButton).hitTestable(), findsOneWidget);
    });
  });
}
