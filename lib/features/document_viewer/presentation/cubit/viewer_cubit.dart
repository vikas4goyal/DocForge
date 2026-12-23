/// The Cubit driving the document viewer.
///
/// Every method is emit / await a use case / emit. Page clamping, zoom limits
/// and what counts as a valid page number are rules in the domain layer and are
/// unit-tested there.
library;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/document_viewer/application/usecases/viewer_usecases.dart';
import 'package:doc_scanly/features/document_viewer/domain/repositories/pdf_renderer.dart';
import 'package:doc_scanly/features/document_viewer/presentation/cubit/viewer_state.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Drives the document viewer.
class ViewerCubit extends Cubit<ViewerState> {
  /// Creates the Cubit for [_documentId] over its collaborators.
  ViewerCubit(
    this._documentId,
    this._open,
    this._rememberPassword,
    this._forgetPassword,
    this._loadMetadata,
    this._toggleFavourite,
  ) : super(const ViewerState.initial());

  final DocumentId _documentId;
  final OpenDocumentForViewing _open;
  final RememberDocumentPassword _rememberPassword;
  final ForgetDocumentPassword _forgetPassword;
  final LoadViewerMetadata _loadMetadata;
  final ToggleViewerFavourite _toggleFavourite;

  /// The document as it was when its file was resolved for viewing.
  ///
  /// Kept apart from [ViewerState.document], which is replaced whenever the
  /// metadata is refreshed. The file has to be released by the address it was
  /// resolved under, and a rename made from the viewer changes the address in
  /// the state.
  Document? _opened;

  /// Opens the document.
  Future<void> load() async {
    emit(state.copyWith(status: ViewerStatus.loading));

    final result = await _open(_documentId);
    // The user can leave the viewer while the document is still opening.
    if (isClosed) return _giveBack(result);

    switch (result) {
      case Success(:final value):
        await _showDocument(value);
      case Failed(:final failure):
        emit(
          state.copyWith(
            // A protected document is not an error: the prompt is the normal
            // path for one, and showing an error view would suggest something
            // had gone wrong.
            status: failure is AuthFailure
                ? ViewerStatus.locked
                : ViewerStatus.failure,
            failure: failure is AuthFailure ? null : failure,
          ),
        );
    }
  }

  /// Opens the document with the password the user has entered.
  Future<void> unlock(String password, {bool remember = false}) async {
    emit(state.copyWith(status: ViewerStatus.loading));

    final result = await _open(_documentId, password: password);
    if (isClosed) return _giveBack(result);

    switch (result) {
      case Success(:final value):
        // Keep the credential in secure storage for password-preserving edits;
        // only the explicit checkbox enables automatic viewing next time.
        await _rememberPassword(_documentId, password, autoUnlock: remember);
        await _showDocument(value, passwordRemembered: remember);
      case Failed(:final failure):
        emit(
          state.copyWith(
            status: failure is AuthFailure
                ? ViewerStatus.locked
                : ViewerStatus.failure,
            failure: failure is AuthFailure ? null : failure,
            // A wrong password is not an error state: the prompt stays up and
            // says so.
            passwordRejected: failure is AuthFailure,
          ),
        );
    }
  }

  /// Forgets automatic unlocking while keeping the currently open PDF usable.
  Future<void> forgetPassword() async {
    if (!state.passwordRemembered) return;
    final result = await _forgetPassword(_documentId);
    if (isClosed) return;
    switch (result) {
      case Success():
        emit(
          state.copyWith(passwordRemembered: false, clearActionFailure: true),
        );
      case Failed(:final failure):
        emit(state.copyWith(actionFailure: failure));
    }
  }

  /// Moves to [page], clamped into the document's range.
  ///
  /// Clamping rather than rejecting means a number beyond the end takes the
  /// user to the last page, which is what they were reaching for.
  void goToPage(int page) => emit(
    state.copyWith(
      page: ViewerRules.clampPage(page, pageCount: state.pageCount),
    ),
  );

  /// Records that the visible page changed as the user scrolled.
  void pageChanged(int page) => goToPage(page);

  /// Toggles favourite status while keeping the readable PDF in place.
  ///
  /// Repeated activation while persistence is in progress is ignored. A typed
  /// failure is exposed as [ViewerState.actionFailure] rather than replacing
  /// the open document with a fatal error view.
  Future<void> toggleFavourite() async {
    if (!state.isReady || state.isFavouriteWorking) return;

    emit(state.copyWith(isFavouriteWorking: true, clearActionFailure: true));
    final result = await _toggleFavourite(_documentId);
    if (isClosed) return;

    switch (result) {
      case Success(:final value):
        emit(
          state.copyWith(
            document: value,
            isFavouriteWorking: false,
            clearActionFailure: true,
          ),
        );
      case Failed(:final failure):
        emit(state.copyWith(isFavouriteWorking: false, actionFailure: failure));
    }
  }

  /// Refreshes document metadata after a secondary screen closes.
  ///
  /// The resolved PDF, password, page count and current page remain unchanged.
  /// A not-found result marks the document unavailable; other failures are
  /// nonfatal and leave reading available.
  Future<void> refreshMetadata() async {
    if (!state.isReady) return;

    final result = await _loadMetadata(_documentId);
    if (isClosed) return;

    switch (result) {
      case Success(:final value):
        emit(
          state.copyWith(
            document: value,
            isUnavailable: false,
            clearActionFailure: true,
          ),
        );
      case Failed(:final failure) when failure is NotFoundFailure:
        emit(state.copyWith(isUnavailable: true, clearActionFailure: true));
      case Failed(:final failure):
        emit(state.copyWith(actionFailure: failure));
    }
  }

  /// Retries after a failure.
  Future<void> retry() => load();

  /// Releases the file the viewer was reading.
  ///
  /// On Android that file is a copy made in the cache for the renderer. The
  /// viewer is the only thing that knows when it is finished with, and a copy
  /// per document ever opened is what was left behind when nobody released it.
  @override
  Future<void> close() async {
    final opened = _opened;
    _opened = null;

    await super.close();
    if (opened != null) await _open.release(opened);
  }

  /// Releases a file that was resolved for a viewer that has since closed.
  ///
  /// [close] has already run and found nothing to release, because the open
  /// had not finished. Without this the copy would stay behind for good.
  Future<void> _giveBack(Result<ViewableDocument> result) async {
    final viewable = result.valueOrNull;
    if (viewable != null) await _open.release(viewable.document);
  }

  /// Emits the open document.
  Future<void> _showDocument(
    ViewableDocument viewable, {
    bool? passwordRemembered,
  }) async {
    if (isClosed) return _open.release(viewable.document);
    _opened = viewable.document;
    emit(
      state.copyWith(
        status: ViewerStatus.ready,
        document: viewable.document,
        filePath: viewable.filePath,
        pageCount: viewable.pageCount,
        password: viewable.password,
        passwordRemembered: passwordRemembered ?? viewable.passwordRemembered,
        page: ViewerRules.clampPage(state.page, pageCount: viewable.pageCount),
        isUnavailable: false,
        isFavouriteWorking: false,
        clearActionFailure: true,
      ),
    );
  }
}
