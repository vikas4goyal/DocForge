/// The redirect gate that guards every route, and fakes for both gates.
///
/// Only **onboarding** is a redirect. The application lock used to be one as
/// well, and no longer is: redirecting to an unlock route replaced the whole
/// page stack, which discarded whatever the user was doing each time the app
/// re-locked. The lock is now a screen laid *over* the router by
/// `AppLockShield`, so the pages underneath survive it and no route can be
/// reached around it.
///
/// The ordering rule that used to live here still holds, and is kept by the
/// shield rather than by this file: nothing — onboarding included — is built
/// before the lock is satisfied (`design.md` §8).
///
/// The gates are injected implementations of core contracts, so the router
/// depends on no feature and either gate can be faked in a navigation test.
library;

import 'package:doc_scanly/core/contracts/contracts.dart';

/// Routes that must remain reachable regardless of gate state.
///
/// Without these the gate would redirect to a location that itself redirects,
/// producing an infinite loop rather than a screen.
abstract final class GateExemptRoutes {
  /// Where the onboarding gate sends a first-time user.
  static const onboarding = '/onboarding';
}

/// Decides where navigation should be redirected, if anywhere.
///
/// Pure and synchronous: GoRouter's redirect runs on every navigation and
/// cannot await, so the gate exposes its state synchronously.
class RouteGuard {
  /// Creates a guard over [onboardingGate].
  ///
  /// [lockGate] is accepted and ignored. The lock is enforced above the
  /// router, and this guard deliberately takes no part in it: a redirect that
  /// also moved a locked user would bring back the very loss of state the
  /// shield was introduced to stop. The parameter stays so the tests can hand
  /// the guard a locked gate and prove it changes nothing.
  const RouteGuard({required this.onboardingGate, AppLockGate? lockGate});

  /// Reports whether onboarding still needs to run.
  final OnboardingGate onboardingGate;

  /// Returns the location to redirect to, or null to allow [location].
  String? redirectFor(String location) {
    if (onboardingGate.needsOnboarding) {
      return location == GateExemptRoutes.onboarding
          ? null
          : GateExemptRoutes.onboarding;
    }

    // Onboarding is complete, so its route is no longer reachable.
    if (location == GateExemptRoutes.onboarding) return '/';

    return null;
  }
}

/// An [AppLockGate] with a settable state, for tests and previews.
class FakeAppLockGate implements AppLockGate {
  /// Creates a gate that is initially locked when [isLocked] is true.
  FakeAppLockGate({this.isLocked = false});

  /// Whether the application is currently locked. Settable by tests.
  @override
  bool isLocked;

  @override
  Stream<bool> get lockChanges => const Stream<bool>.empty();
}

/// An [OnboardingGate] with a settable state, for tests and previews.
class FakeOnboardingGate implements OnboardingGate {
  /// Creates a gate that initially needs onboarding when [needsOnboarding] is
  /// true.
  FakeOnboardingGate({this.needsOnboarding = false});

  /// Whether onboarding is still required. Settable by tests.
  @override
  bool needsOnboarding;

  @override
  Stream<bool> get onboardingChanges => const Stream<bool>.empty();
}
