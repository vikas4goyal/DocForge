/// The lock screen, laid over the whole application.
library;

import 'dart:async';

import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:material_ui/material_ui.dart';

/// Hides the application behind the lock screen while the gate reports locked.
///
/// It sits **above the router**, not inside it. The lock used to be a route:
/// locking replaced every page with the unlock page, which threw away whatever
/// the user was in the middle of — a half-scanned document, an open editor, the
/// folder they had drilled into — and unlocking could only send them to Home.
/// Here the application underneath is left exactly as it was and merely hidden,
/// so unlocking returns to the same screen, in the same state.
///
/// Because it wraps the router's whole output, it also covers everything the
/// root navigator shows: dialogs, bottom sheets, menus and routes pushed
/// imperatively. A screen cannot opt out, and none has to remember to opt in.
///
/// While locked, the application underneath is:
///
/// - not painted and not hit-testable ([Offstage]), so nothing of it can be
///   seen or tapped, even through a lock screen that is not opaque;
/// - out of the semantics tree, so a screen reader cannot read a title that the
///   eye cannot see;
/// - out of the focus tree, so a hardware keyboard or switch control cannot
///   reach a control behind the lock, and an open keyboard is dismissed;
/// - not sent the system back action, which would otherwise pop a page nobody
///   can see.
///
/// Until the session has been unlocked once, the application is not built at
/// all. A cold start with the lock enabled therefore reads no document and
/// starts no flow before authentication, and has nothing to flash.
class AppLockShield extends StatefulWidget {
  /// Creates a shield that shows [lockScreen] over [child] while [gate] reports
  /// locked.
  const AppLockShield({
    required this.gate,
    required this.lockScreen,
    required this.child,
    super.key,
  });

  /// Reports whether the application is locked.
  ///
  /// Read on every build rather than copied into this widget's state: a copy
  /// would have to start at some value before the first event arrived, and
  /// either choice is wrong for somebody. A gate that does not know yet reports
  /// locked, which is what makes an unreadable setting fail closed.
  final AppLockGate gate;

  /// Builds the lock screen.
  ///
  /// Built afresh each time the application locks, so each lock gets its own
  /// prompt and no message from an earlier attempt is still showing.
  ///
  /// It is built outside the application's navigator, on purpose: anything it
  /// pushed or showed there would land among the hidden pages. So it must be a
  /// self-contained screen — it has no navigator to push onto and no overlay
  /// for a dialogue, tooltip or text-selection handle.
  final WidgetBuilder lockScreen;

  /// The application: everything the router shows.
  final Widget child;

  @override
  State<AppLockShield> createState() => _AppLockShieldState();
}

class _AppLockShieldState extends State<AppLockShield>
    with WidgetsBindingObserver {
  // Global, so the application keeps its state wherever it sits among this
  // widget's children. Losing it is the bug this widget exists to prevent.
  final _applicationKey = GlobalKey(debugLabel: 'application behind the lock');

  StreamSubscription<bool>? _subscription;

  /// Whether the application has been shown at least once this session.
  bool _opened = false;

  /// What the application last said about handling the system back gesture.
  bool _applicationHandlesBack = false;

  @override
  void initState() {
    super.initState();
    // Registered before the router beneath has been built, and observers are
    // asked in the order they registered — so this one is offered the system
    // back action before the router is.
    WidgetsBinding.instance.addObserver(this);
    _listen();
  }

  @override
  void didUpdateWidget(AppLockShield oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.gate, widget.gate)) {
      unawaited(_subscription?.cancel());
      _listen();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    _subscription = null;
    super.dispose();
  }

  void _listen() {
    _subscription = widget.gate.lockChanges.listen((_) {
      if (!mounted) return;
      setState(() {});
      _reportBackHandling();
    });
  }

  /// Declines the system back action while the application is hidden.
  ///
  /// The action is delivered to whichever observer claims it first, not to what
  /// is under the user's finger, so the router would otherwise pop a page behind
  /// the lock screen. Before the first unlock there is nothing to protect and
  /// the action is left alone, which lets it leave the application as it always
  /// has from the lock screen.
  @override
  Future<bool> didPopRoute() async => widget.gate.isLocked && _opened;

  /// Records who should handle the system back gesture, and withholds the
  /// answer while locked.
  ///
  /// Navigators tell the platform whether they have something to pop. Passed on
  /// while locked, that would have the platform hand a back gesture to a page
  /// behind the lock screen; withheld, the platform treats the gesture as
  /// leaving the application, which is what it means on a lock screen.
  bool _onNavigationNotification(NavigationNotification notification) {
    _applicationHandlesBack = notification.canHandlePop;
    return widget.gate.isLocked;
  }

  /// Tells the platform who handles back now that the lock has changed.
  void _reportBackHandling() {
    NavigationNotification(
      canHandlePop: !widget.gate.isLocked && _applicationHandlesBack,
    ).dispatch(context);
  }

  @override
  Widget build(BuildContext context) {
    final locked = widget.gate.isLocked;
    _opened = _opened || !locked;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (_opened)
          NotificationListener<NavigationNotification>(
            key: _applicationKey,
            onNotification: _onNavigationNotification,
            child: _Hidden(hidden: locked, child: widget.child),
          ),
        if (locked)
          // Opaque whatever the lock screen draws, and with its own messenger:
          // the application's messenger is above this widget, and a lock screen
          // registered with it would display any snack bar raised underneath —
          // "Renamed to …", an imported file's name — on top of the lock.
          ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: ScaffoldMessenger(
              child: Builder(builder: widget.lockScreen),
            ),
          ),
      ],
    );
  }
}

/// Keeps [child] alive but out of sight, reach and hearing while [hidden].
///
/// The same widgets are built whether hidden or not and only their settings
/// change. Swapping one tree for another here would dispose the application
/// underneath, which is exactly what must not happen.
class _Hidden extends StatelessWidget {
  const _Hidden({required this.hidden, required this.child});

  final bool hidden;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      excluding: hidden,
      child: ExcludeFocus(
        excluding: hidden,
        // Animations underneath are paused rather than left running: a spinner
        // nobody can see would otherwise keep the device drawing frames for as
        // long as the lock screen is up.
        child: TickerMode(
          enabled: !hidden,
          child: Offstage(offstage: hidden, child: child),
        ),
      ),
    );
  }
}
