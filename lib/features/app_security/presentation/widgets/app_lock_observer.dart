/// Bridges the lock gate into the widget layer.
library;

import 'dart:async';

import 'package:doc_scanly/features/app_security/application/usecases/app_lock_usecases.dart';
import 'package:flutter/widgets.dart';

/// Re-locks the application when it leaves the foreground.
///
/// The spec requires the unlock screen again on resume, which a launch-only
/// check would miss entirely — a backgrounded, unlocked session is exactly the
/// one someone else picks the phone up on.
///
/// Locks as the application goes away, not when it comes back, so the lock is
/// already in place for the first frame drawn on return and the previous screen
/// is never shown again first.
///
/// That is all it can promise. It does **not** keep the document out of the app
/// switcher: Flutter stops drawing frames the moment the application is hidden,
/// so the lock screen is not painted until the user returns, and the system's
/// picture of the application is taken from the last frame that was. Covering
/// that picture is the host's job — see `AppLockHostChannel`, which this widget
/// keeps informed.
class AppLockObserver extends StatefulWidget {
  /// Creates the observer around [child].
  const AppLockObserver({required this.gate, required this.child, super.key});

  /// The gate to re-lock.
  final AppLockGateImpl gate;

  /// The subtree below the observer.
  final Widget child;

  @override
  State<AppLockObserver> createState() => _AppLockObserverState();
}

class _AppLockObserverState extends State<AppLockObserver>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      // Leaving the foreground, on both platforms. `hidden` arrives first and
      // `paused` follows; acting on either means a platform that only ever
      // sends one of them still locks. `inactive` is deliberately not used: it
      // also fires for a notification shade pull or an incoming call banner,
      // and re-locking for those would make the app unusable.
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        unawaited(widget.gate.lock());
      case AppLifecycleState.resumed:
        // The host may have missed the report made at startup, or lost it with
        // a rebuilt window.
        widget.gate.reportEnabled();
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
