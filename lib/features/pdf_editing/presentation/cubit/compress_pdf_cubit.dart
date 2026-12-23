/// Cubit orchestration for exact calculation, preview, and compression commit.
library;

import 'dart:async';

import 'package:doc_scanly/core/contracts/models/pdf_quality.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/jobs/pdf_jobs.dart';
import 'package:doc_scanly/features/pdf_editing/application/usecases/compression_workflow.dart';
import 'package:doc_scanly/features/pdf_editing/domain/compression_candidate.dart';
import 'package:doc_scanly/features/pdf_editing/presentation/cubit/compress_pdf_state.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Builds current compression inputs without importing infrastructure.
typedef CompressionRequestFactory =
    CompressionWorkflowRequest Function({
      required PageQualityPlan qualityPlan,
      required CompressionDestination? destination,
    });

/// Drives one route-scoped Compress PDF screen.
class CompressPdfCubit extends Cubit<CompressPdfState> {
  /// Creates the Cubit with the specified 80% document default.
  factory CompressPdfCubit({
    required String title,
    required int pageCount,
    required int originalBytes,
    required CalculateCompressedSize calculate,
    required PrepareCompressionPreview preparePreview,
    required SaveCompressedPdf save,
    required CompressionRequestFactory requestFactory,
  }) => CompressPdfCubit._(
    CompressPdfState(
      title: title,
      pageCount: pageCount,
      originalBytes: originalBytes,
      qualityPlan: PageQualityPlan(
        documentQuality: PdfQualityPercent(value: 80),
      ),
    ),
    calculate,
    preparePreview,
    save,
    requestFactory,
  );

  /// Creates a deterministic Cubit frozen at [state] for previews and goldens.
  factory CompressPdfCubit.forPreview({
    required CompressPdfState state,
    required CalculateCompressedSize calculate,
    required PrepareCompressionPreview preparePreview,
    required SaveCompressedPdf save,
    required CompressionRequestFactory requestFactory,
  }) => CompressPdfCubit._(
    state,
    calculate,
    preparePreview,
    save,
    requestFactory,
  );

  CompressPdfCubit._(
    super.initialState,
    this._calculate,
    this._preparePreview,
    this._save,
    this._requestFactory,
  );

  final CalculateCompressedSize _calculate;
  final PrepareCompressionPreview _preparePreview;
  final SaveCompressedPdf _save;
  final CompressionRequestFactory _requestFactory;
  final RouteJobController _calculationJob = RouteJobController();
  final RouteJobController _previewJob = RouteJobController();
  final RouteJobController _commitJob = RouteJobController();

  /// How many size calculations have been started.
  ///
  /// A preview and a commit both stop the running calculation. Comparing this
  /// before and after tells them whether the user changed a setting — and so
  /// started a newer calculation — while they were at work.
  int _calculationsStarted = 0;

  /// Starts initial exact-size calculation.
  Future<void> load() => recalculate();

  /// Updates document quality while retaining explicit page exceptions.
  void documentQualityChanged(int percent) {
    emit(
      state.copyWith(
        qualityPlan: state.qualityPlan.copyWith(
          documentQuality: PdfQualityPercent(value: percent),
        ),
        clearCalculatedBytes: true,
        showAllPassThroughReview: false,
        showNoBenefitReview: false,
        clearPendingDestination: true,
      ),
    );
    unawaited(recalculate());
  }

  /// Sets one zero-based page's explicit quality.
  void pageQualityChanged(int pageIndex, int percent) {
    _checkPage(pageIndex);
    emit(
      state.copyWith(
        qualityPlan: state.qualityPlan.withOverride(
          '$pageIndex',
          PdfQualityPercent(value: percent),
        ),
        clearCalculatedBytes: true,
        showAllPassThroughReview: false,
        showNoBenefitReview: false,
        clearPendingDestination: true,
      ),
    );
    unawaited(recalculate());
  }

  /// Makes one page follow document quality again.
  void useDocumentQuality(int pageIndex) {
    _checkPage(pageIndex);
    emit(
      state.copyWith(
        qualityPlan: state.qualityPlan.withoutOverride('$pageIndex'),
        clearCalculatedBytes: true,
        showAllPassThroughReview: false,
        showNoBenefitReview: false,
        clearPendingDestination: true,
      ),
    );
    unawaited(recalculate());
  }

  /// Removes every page exception.
  void resetPageQualities() {
    emit(
      state.copyWith(
        qualityPlan: state.qualityPlan.resetOverrides(),
        clearCalculatedBytes: true,
        showAllPassThroughReview: false,
        showNoBenefitReview: false,
        clearPendingDestination: true,
      ),
    );
    unawaited(recalculate());
  }

  /// Supersedes and recalculates exact output bytes.
  Future<void> recalculate() async {
    _calculationsStarted++;
    final ticket = _calculationJob.begin();
    emit(
      state.copyWith(
        calculation: AsyncJobView.queued(generation: ticket.generation),
        clearCalculatedBytes: true,
      ),
    );
    final result = await _guarded(
      () => _calculate(
        _request(),
        token: ticket.token,
        onProgress: (progress) {
          if (!isClosed && _calculationJob.isCurrent(ticket.generation)) {
            emit(
              state.copyWith(
                calculation: AsyncJobView.running(
                  generation: ticket.generation,
                  progress: progress,
                ),
              ),
            );
          }
        },
      ),
    );
    if (isClosed || !_calculationJob.isLatest(ticket.generation)) return;
    emit(switch (result) {
      Success(:final value) => state.copyWith(
        calculation: AsyncJobView.succeeded(
          generation: ticket.generation,
          summary: _summary(value),
        ),
        calculatedBytes: value.exactBytes,
      ),
      Failed(:final failure) when failure.isCancellation => state.copyWith(
        calculation: AsyncJobView.cancelled(generation: ticket.generation),
      ),
      Failed(:final failure) => state.copyWith(
        calculation: AsyncJobView.failed(
          generation: ticket.generation,
          failure: failure,
        ),
      ),
    });
  }

  /// Prepares a temporary candidate and returns its private handle.
  Future<String?> previewPdf() async {
    // The route owns one candidate at a time. A calculation still building
    // would finish after the preview and delete the file the preview had just
    // been handed, so it is stopped here; the preview's own candidate answers
    // the size question once it exists.
    _calculationJob.cancel();
    final calculationsBefore = _calculationsStarted;
    final ticket = _previewJob.begin();
    emit(
      state.copyWith(
        preview: AsyncJobView.running(
          generation: ticket.generation,
          progress: JobProgress(percent: 0),
        ),
        // A new attempt answers the last one's failure, so the screen never
        // shows "could not save" for a Save the user has moved on from.
        commit: state.commit is AsyncJobFailed
            ? const AsyncJobView.idle()
            : null,
      ),
    );
    final result = await _guarded(
      () => _preparePreview(
        _request(),
        token: ticket.token,
        onProgress: (progress) => _emitProgress(
          controller: _previewJob,
          generation: ticket.generation,
          progress: progress,
          preview: true,
        ),
      ),
    );
    if (isClosed || !_previewJob.isLatest(ticket.generation)) return null;
    switch (result) {
      case Success(:final value):
        final handle = _previewSucceeded(ticket.generation, value);
        // Only while the settings are the ones previewed. A change made in
        // the meantime started its own calculation, and that one answers.
        if (_calculationsStarted == calculationsBefore) {
          _adoptCalculatedCandidate(value);
        }
        return handle;
      case Failed(:final failure):
        _previewFailed(ticket.generation, failure);
        _resumeCalculation(calculationsBefore);
        return null;
    }
  }

  /// Cancels preview preparation without changing configuration.
  void cancelPreview() => _previewJob.cancel();

  /// Requests destination selection, first surfacing the all-100 review.
  bool beginDestinationSelection() {
    if (state.isAllPagesPassThrough) {
      emit(state.copyWith(showAllPassThroughReview: true));
      return false;
    }
    return true;
  }

  /// Accepts the all-100 warning so destination selection can continue.
  void acknowledgeAllPassThrough() {
    emit(state.copyWith(showAllPassThroughReview: false));
  }

  /// Closes either review and keeps the current configuration editable.
  void dismissReview() {
    emit(
      state.copyWith(
        showAllPassThroughReview: false,
        showNoBenefitReview: false,
        clearPendingDestination: true,
      ),
    );
  }

  /// Commits to [destination], retaining it if no-benefit review is required.
  Future<CompressionCommitResult?> saveTo(
    CompressionDestination destination, {
    bool allowNoBenefit = false,
  }) async {
    if (!state.canSave) return null;
    _calculationJob.cancel();
    final calculationsBefore = _calculationsStarted;
    final ticket = _commitJob.begin();
    emit(
      state.copyWith(
        pendingDestination: destination,
        showNoBenefitReview: false,
        commit: AsyncJobView.running(
          generation: ticket.generation,
          progress: JobProgress(percent: 0),
        ),
        preview: state.preview is AsyncJobFailed
            ? const AsyncJobView.idle()
            : null,
      ),
    );
    final result = await _guarded(
      () => _save(
        _request(destination: destination),
        token: ticket.token,
        onProgress: (progress) => _emitProgress(
          controller: _commitJob,
          generation: ticket.generation,
          progress: progress,
          preview: false,
        ),
        allowNoBenefit: allowNoBenefit,
      ),
    );
    if (isClosed || !_commitJob.isLatest(ticket.generation)) return null;
    return switch (result) {
      Success(:final value) => _saveSucceeded(ticket.generation, value),
      Failed(:final failure) => _saveFailed(
        ticket.generation,
        failure,
        calculationsBefore: calculationsBefore,
      ),
    };
  }

  /// Continues the retained destination after explicit no-benefit review.
  Future<CompressionCommitResult?> continueWithoutBenefit() {
    final destination = state.pendingDestination;
    if (destination == null) return Future.value();
    return saveTo(destination, allowNoBenefit: true);
  }

  /// Cancels the authoritative commit before verified completion.
  void cancelSave() => _commitJob.cancel();

  CompressionWorkflowRequest _request({CompressionDestination? destination}) =>
      _requestFactory(qualityPlan: state.qualityPlan, destination: destination);

  void _emitProgress({
    required RouteJobController controller,
    required int generation,
    required JobProgress progress,
    required bool preview,
  }) {
    if (isClosed || !controller.isCurrent(generation)) return;
    final job = AsyncJobView.running(
      generation: generation,
      progress: progress,
    );
    emit(preview ? state.copyWith(preview: job) : state.copyWith(commit: job));
  }

  String _previewSucceeded(int generation, PdfCandidate candidate) {
    emit(
      state.copyWith(
        preview: AsyncJobView.succeeded(
          generation: generation,
          summary: _summary(candidate),
        ),
      ),
    );
    return candidate.handle;
  }

  String? _previewFailed(int generation, Failure failure) {
    emit(
      state.copyWith(
        preview: failure.isCancellation
            ? AsyncJobView.cancelled(generation: generation)
            : AsyncJobView.failed(generation: generation, failure: failure),
      ),
    );
    return null;
  }

  CompressionCommitResult _saveSucceeded(
    int generation,
    CompressionCommitResult result,
  ) {
    emit(
      state.copyWith(
        commit: AsyncJobView.succeeded(
          generation: generation,
          summary: JobResultSummary(
            exactBytes: result.resultBytes,
            pageCount: state.pageCount,
          ),
        ),
        calculatedBytes: result.resultBytes,
        result: result,
        showNoBenefitReview: false,
      ),
    );
    return result;
  }

  CompressionCommitResult? _saveFailed(
    int generation,
    Failure failure, {
    required int calculationsBefore,
  }) {
    final needsReview =
        failure is ValidationFailure &&
        failure.debugDetail == 'compressed candidate has no byte-size benefit';
    emit(
      state.copyWith(
        commit: needsReview
            ? const AsyncJobView.idle()
            : failure.isCancellation
            ? AsyncJobView.cancelled(generation: generation)
            : AsyncJobView.failed(generation: generation, failure: failure),
        showNoBenefitReview: needsReview,
      ),
    );

    // Starting the commit stopped the size calculation. Without this the size
    // line stayed on "will be calculated automatically" for good, and the
    // no-benefit review quoted the original's size as if it were the result.
    final reviewed = needsReview ? _save.retainedCandidate : null;
    if (reviewed != null && _calculationsStarted == calculationsBefore) {
      _adoptCalculatedCandidate(reviewed);
    } else {
      _resumeCalculation(calculationsBefore);
    }
    return null;
  }

  /// Records [candidate]'s size as the answer to the size calculation.
  ///
  /// A preview or a refused commit builds exactly the candidate a calculation
  /// would have, so its size is used rather than built a second time. A new
  /// generation is begun so a calculation that was cancelled, but has not
  /// reported back yet, cannot overwrite the answer with "cancelled".
  void _adoptCalculatedCandidate(PdfCandidate candidate) {
    final ticket = _calculationJob.begin();
    emit(
      state.copyWith(
        calculation: AsyncJobView.succeeded(
          generation: ticket.generation,
          summary: _summary(candidate),
        ),
        calculatedBytes: candidate.exactBytes,
      ),
    );
  }

  /// Restarts the size calculation a preview or commit stopped, unless its
  /// answer is already on screen or a newer one has started since.
  ///
  /// [calculationsBefore] is [_calculationsStarted] as it was when the
  /// calculation was stopped.
  void _resumeCalculation(int calculationsBefore) {
    if (isClosed) return;
    if (_calculationsStarted != calculationsBefore) return;
    if (state.calculation is AsyncJobSucceeded &&
        state.calculatedBytes != null) {
      return;
    }
    unawaited(recalculate());
  }

  /// Runs [job], turning anything it throws into a failed result.
  ///
  /// Use cases report through [Result], so a throw is a defect — but one that
  /// must still end the job. Left to escape, it kept the job "running" for
  /// ever and its progress dialog on screen with nothing able to close it.
  Future<Result<T>> _guarded<T>(Future<Result<T>> Function() job) async {
    try {
      return await job();
    } on Object catch (error) {
      // Only the type: the message of an arbitrary error is not known to be
      // free of a title, a path or a password.
      return Result<T>.failure(
        Failure.unexpected(debugDetail: '${error.runtimeType}'),
      );
    }
  }

  JobResultSummary _summary(PdfCandidate candidate) => JobResultSummary(
    exactBytes: candidate.exactBytes,
    pageCount: candidate.pageCount,
    candidateHandle: candidate.handle,
  );

  void _checkPage(int index) {
    if (index < 0 || index >= state.pageCount) {
      throw RangeError.range(index, 0, state.pageCount - 1, 'pageIndex');
    }
  }

  @override
  Future<void> close() async {
    _calculationJob.dispose();
    _previewJob.dispose();
    _commitJob.dispose();
    await super.close();
  }
}
