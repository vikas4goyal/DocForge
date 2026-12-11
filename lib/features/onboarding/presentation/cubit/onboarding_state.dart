/// State for the onboarding flow.
library;

import 'package:equatable/equatable.dart';

/// Which step of the onboarding flow is showing.
enum OnboardingStep {
  /// Welcome screen.
  welcome,

  /// Privacy and offline introduction.
  privacy,

  /// The flow is done and the user should be sent to Home.
  finished,
}

/// Immutable state of the onboarding flow.
///
/// Camera permission is not part of onboarding: it is requested just in time,
/// when the user first chooses to take a photo.
///
/// Extends [Equatable] with every field in [props], so `emit` de-duplicates
/// identical states and `bloc_test` can assert on the sequence by value.
class OnboardingState extends Equatable {
  /// Creates an onboarding state.
  const OnboardingState({this.step = OnboardingStep.welcome});

  /// The step currently showing.
  final OnboardingStep step;

  /// Whether the flow has finished and the user should be routed to Home.
  bool get isFinished => step == OnboardingStep.finished;

  /// Returns a copy with the given fields replaced.
  OnboardingState copyWith({OnboardingStep? step}) {
    return OnboardingState(step: step ?? this.step);
  }

  @override
  List<Object?> get props => [step];
}
