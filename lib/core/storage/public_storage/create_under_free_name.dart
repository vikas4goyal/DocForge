/// Puts a new document into the library without replacing anything.
library;

import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';

/// How many names are tried before giving up.
///
/// Each retry means another file took the chosen name in the moment before the
/// write, so reaching this is a store that reports every name as taken.
const _maximumAttempts = 20;

/// Copies [sourcePath] into [folders] as a PDF named after [title].
///
/// The name is de-duplicated against the folder's contents, and again whenever
/// the store reports that the chosen one was taken in the meantime, so a save
/// neither overwrites a document nor fails because of one.
Future<Result<CreatedFile>> createUnderFreeName(
  PublicFileStore store, {
  required String title,
  required List<String> folders,
  required String sourcePath,
}) async {
  final existing = await store.list(folders);
  // Propagated, not defaulted to empty: a folder that cannot be read is not
  // one to write into.
  if (existing case Failed(:final failure)) {
    return Result<CreatedFile>.failure(failure);
  }

  // Names refused by the store are remembered here rather than found by
  // listing again: on Android's flat fallback the file lands in the library
  // root, whose contents a listing of [folders] does not show.
  final taken = <String>{
    for (final entry in existing.valueOrNull!)
      if (!entry.isFolder) entry.name,
  };
  final desired = LibraryPath.pdfFileName(LibraryPath.sanitiseName(title));

  for (var attempt = 1; ; attempt++) {
    final LibraryPath path;
    try {
      path = LibraryPath.inFolder(
        folders,
        LibraryPath.deduplicate(desired, taken),
      );
    } on InvalidLibraryPath catch (error) {
      return Result<CreatedFile>.failure(
        Failure.validation(
          issue: ValidationIssue.illegalName,
          debugDetail: '$error',
        ),
      );
    }

    final created = await store.createFile(path, sourcePath);
    final nameTaken = switch (created.failureOrNull) {
      ValidationFailure(issue: ValidationIssue.duplicateDocumentName) => true,
      _ => false,
    };
    if (!nameTaken || attempt == _maximumAttempts) return created;
    taken.add(path.fileName);
  }
}
