/// Coordinates the onboarding flow's UI state.
library;

import 'package:doc_scanly/features/onboarding/application/usecases/onboarding_usecases.dart';
import 'package:doc_scanly/features/onboarding/presentation/cubit/onboarding_state.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Owns which onboarding step is showing.
///
/// Holds no business logic: the rule that onboarding completes exactly once
/// lives in the use case and is unit-tested there. Camera permission is not
/// asked here; it is requested just in time when the user first takes a photo.
class OnboardingCubit extends Cubit<OnboardingState> {
  /// Creates the Cubit over its use case.
  OnboardingCubit(this._completeOnboarding) : super(const OnboardingState());

  final CompleteOnboarding _completeOnboarding;

  /// Advances from the welcome screen to the privacy introduction.
  void continueFromWelcome() =>
      emit(state.copyWith(step: OnboardingStep.privacy));

  /// Finishes the flow from the privacy introduction.
  Future<void> continueFromPrivacy() => _finish();

  /// Persists completion, then moves to the finished step.
  ///
  /// The flag is written *before* the finished state is emitted so the router's
  /// gate cannot observe a completed flow whose flag has not landed yet.
  Future<void> _finish() async {
    await _completeOnboarding();
    emit(state.copyWith(step: OnboardingStep.finished));
  }
}
