/// The Cubit driving the import flow.
///
/// Every method is emit / await a use case / emit. Which file types are
/// accepted, which permission a source needs and what a rejection says are
/// rules in the domain layer and are unit-tested there.
library;

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/isolates/cancellation.dart';
import 'package:doc_scanly/features/document_import/application/usecases/import_usecases.dart';
import 'package:doc_scanly/features/document_import/domain/import_rules.dart';
import 'package:doc_scanly/features/document_import/domain/repositories/import_repository.dart';
import 'package:doc_scanly/features/document_import/presentation/cubit/import_state.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Gives back a file once the import that was handed it has finished.
typedef ReleaseImportSource = Future<void> Function(String path);

/// Drives importing from the gallery, device files and the share sheet.
class ImportCubit extends Cubit<ImportState> {
  /// Creates the Cubit over its pickers and use cases.
  ///
  /// `releaseSource` is called once for every path an import was given, as
  /// soon as that file is finished with — whether it became a document, failed
  /// or was abandoned. It is how the private copy of a file shared from
  /// another application gets deleted; an import of the user's own files
  /// leaves it out.
  ImportCubit(
    this._gallery,
    this._files,
    this._import, {
    this.folders = const [],
    this._releaseSource,
  }) : super(const ImportState.initial());

  final GalleryPicker _gallery;
  final FileBrowser _files;
  final ImportFiles _import;
  final ReleaseImportSource? _releaseSource;

  /// The library folder PDFs are imported into, relative to the root.
  ///
  /// Held here rather than passed per call so a password retry lands in the
  /// same folder as the first attempt.
  final List<String> folders;

  /// The token cancelling an in-flight import.
  ///
  /// Held here rather than in the state because it is a handle on running work,
  /// not something the UI renders.
  CancellationToken? _token;

  /// The paths not yet imported, failed or skipped, in selection order.
  ///
  /// What a password retry resumes from. Re-running the whole selection
  /// instead would import every earlier PDF a second time.
  List<String> _remaining = const [];

  /// Every path the current import was handed, until it is given back.
  final _held = <String>{};

  /// What is known about a path beyond its name, keyed by path.
  Map<String, String> _mimeTypes = const {};

  /// The first reason a file could not be imported.
  ///
  /// Shown only when nothing at all was imported; otherwise the count says
  /// what the user needs to know.
  Failure? _firstFailure;

  /// Imports images chosen from the photo library.
  Future<void> fromGallery() async {
    emit(
      state.copyWith(
        status: ImportStatus.choosing,
        source: ImportSource.gallery,
      ),
    );

    await _pick(_gallery.pickImages(), ImportSource.gallery);
  }

  /// Imports PDFs or images chosen from device files.
  Future<void> fromFiles() async {
    emit(
      state.copyWith(status: ImportStatus.choosing, source: ImportSource.files),
    );

    await _pick(_files.pickFiles(), ImportSource.files);
  }

  /// Imports [files] handed over by another application.
  Future<void> fromShareSheet(List<SharedFile> files) => _start(
    [for (final file in files) file.path],
    ImportSource.shareSheet,
    mimeTypes: {
      for (final file in files)
        if (file.mimeType != null) file.path: file.mimeType!,
    },
  );

  /// Retries the protected PDF with the password the user entered.
  ///
  /// The import picks up at the file that asked, and the password is offered
  /// to that file only. Files already imported are not touched again.
  Future<void> submitPassword(String password) async {
    final path = state.protectedFilePath;
    if (state.status != ImportStatus.awaitingPassword || path == null) return;

    await _run(state.source ?? ImportSource.files, passwords: {path: password});
  }

  /// Leaves the protected PDF out and carries on with whatever follows it.
  ///
  /// Declining one file's password is not a reason to drop the files after
  /// it. When it was the only file, this simply ends the import.
  Future<void> cancelPassword() async {
    final path = state.protectedFilePath;
    if (state.status != ImportStatus.awaitingPassword || path == null) return;

    _remaining = [
      for (final remaining in _remaining)
        if (remaining != path) remaining,
    ];

    if (_remaining.isEmpty) {
      await _settle();
      return;
    }

    // Said before the wait below, so a second tap finds no question left to
    // answer and does not start the rest of the import twice.
    emit(state.copyWith(status: ImportStatus.importing));
    await _release([path]);
    if (isClosed) return;

    await _run(state.source ?? ImportSource.files);
  }

  /// Abandons an in-flight import.
  void cancel() {
    _token?.cancel();
    _token = null;
  }

  /// Returns to the sources after a failure.
  void dismissError() => emit(const ImportState.initial());

  /// Opens a picker and imports whatever it returns.
  Future<void> _pick(
    Future<Result<List<String>>> picking,
    ImportSource source,
  ) async {
    final picked = await picking;
    if (isClosed) return;

    switch (picked) {
      case Success(:final value):
        if (value.isEmpty) {
          // A cancelled picker. Nothing was selected, so the sheet returns to
          // its sources with nothing said.
          emit(const ImportState.initial());
          return;
        }
        await _start(value, source);
      case Failed(:final failure):
        emit(
          state.copyWith(
            // A refused permission has its own view, the only one offering a
            // route to system settings.
            status: failure is PermissionFailure
                ? ImportStatus.permissionDenied
                : ImportStatus.failure,
            failure: failure,
          ),
        );
    }
  }

  /// Begins a new import of [paths].
  Future<void> _start(
    List<String> paths,
    ImportSource source, {
    Map<String, String> mimeTypes = const {},
  }) async {
    // Anything a previous import still holds is finished with by definition.
    await _releaseHeld();
    if (isClosed) return;

    _remaining = [...paths];
    _held.addAll(paths);
    _mimeTypes = mimeTypes;
    _firstFailure = null;

    // From a clean state, so nothing a previous import counted or staged is
    // reported as part of this one.
    emit(
      const ImportState.initial().copyWith(
        status: ImportStatus.importing,
        source: source,
      ),
    );

    await _run(source);
  }

  /// Imports what is left in [_remaining] and folds the events into state.
  ///
  /// Returns when the import has finished or has stopped to ask for a
  /// password. [passwords] answers such a question, per path.
  Future<void> _run(
    ImportSource source, {
    Map<String, String> passwords = const {},
  }) async {
    final token = CancellationToken();
    _token = token;

    emit(state.copyWith(status: ImportStatus.importing, source: source));

    await for (final event in _import(
      [..._remaining],
      source: source,
      token: token,
      passwords: passwords,
      mimeTypes: _mimeTypes,
      folders: folders,
    )) {
      if (isClosed) return;

      switch (event) {
        case ImportProgressed(:final progress):
          emit(state.copyWith(progress: progress));
        case ImportedDocument(:final document, :final sourcePath):
          emit(state.copyWith(imported: [...state.imported, document]));
          if (sourcePath != null) await _finished([sourcePath]);
        case ImportReadyForReview(:final bundle):
          // Images are the last thing an import does, so nothing is left.
          _remaining = const [];
          emit(
            state.copyWith(status: ImportStatus.readyForReview, bundle: bundle),
          );
        case ImportNeedsPassword(:final sourcePath):
          emit(
            state.copyWith(
              status: ImportStatus.awaitingPassword,
              protectedFilePath: sourcePath,
              // Only a prompt for a file that was just offered a password
              // means the entry was wrong. The first prompt for each file is
              // simply that file asking.
              passwordRejected: passwords.containsKey(sourcePath),
            ),
          );
          // Not finished: the file that asked, and everything after it, is
          // still waiting, so those are not given back yet.
          return;
        case ImportFailed(:final failure, :final sourcePaths)
            when failure.isCancellation:
          await _finished(sourcePaths);
          _remaining = const [];
        case ImportFailed(:final failure, :final sourcePaths):
          _firstFailure ??= failure;
          if (sourcePaths.isEmpty) {
            // The import as a whole could not go ahead.
            _remaining = const [];
          } else {
            emit(
              state.copyWith(
                failedCount: state.failedCount + sourcePaths.length,
              ),
            );
            await _finished(sourcePaths);
          }
      }
    }

    if (isClosed) return;
    _token = null;

    await _settle();
  }

  /// Takes [paths] off the list of files still to be dealt with, and gives
  /// them back.
  ///
  /// At once, not when the whole import ends. The next file may stop at a
  /// password prompt, and a process killed there is handed the share again:
  /// whatever has not been given back by then is imported a second time.
  Future<void> _finished(List<String> paths) async {
    if (paths.isEmpty) return;
    _remaining = [
      for (final remaining in _remaining)
        if (!paths.contains(remaining)) remaining,
    ];
    await _release(paths);
  }

  /// Ends the import: gives its files back and emits how it turned out.
  Future<void> _settle() async {
    _remaining = const [];
    await _releaseHeld();
    if (isClosed) return;

    // Images are on their way to review, which is its own outcome.
    if (state.status == ImportStatus.readyForReview) return;

    if (state.imported.isNotEmpty) {
      // At least one document exists, so this is a result to report — with
      // the count of what was lost — and not an error view that would hide
      // the documents that were created.
      emit(state.copyWith(status: ImportStatus.done));
      return;
    }

    final failure = _firstFailure;
    if (failure != null && !failure.isCancellation) {
      emit(state.copyWith(status: ImportStatus.failure, failure: failure));
      return;
    }

    // Cancelled, or a protected file was declined, with nothing imported: the
    // sheet returns to its sources with nothing said.
    emit(const ImportState.initial());
  }

  /// Gives back every file the import was handed and still holds.
  Future<void> _releaseHeld() => _release([..._held]);

  /// Gives back [paths], leaving out any that already were.
  Future<void> _release(List<String> paths) async {
    // Taken off the list before the first wait, so closing in the middle of
    // this does not give the same file back twice.
    final held = [
      for (final path in paths)
        if (_held.remove(path)) path,
    ];
    final release = _releaseSource;
    if (release == null) return;

    for (final path in held) {
      try {
        await release(path);
      } on Object {
        // Best-effort: a copy that will not delete must not turn a finished
        // import into a failed one.
      }
    }
  }

  @override
  Future<void> close() async {
    _token?.cancel();
    // Closed first, so an import still running stops folding events into
    // state before its files are taken away from under it.
    final closed = super.close();
    // Closed mid-import or with a password prompt still up: nothing more will
    // happen to these files, so they are given back now.
    await _releaseHeld();
    return closed;
  }
}
