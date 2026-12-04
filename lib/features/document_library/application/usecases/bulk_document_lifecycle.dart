/// Deterministic orchestration for bulk Archive and Trash actions.
library;

import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/document_library/domain/bulk_document_action.dart';

/// One existing single-document lifecycle mutation.
typedef DocumentMutation = Future<Result<dynamic>> Function(DocumentId id);

/// Archives selected documents sequentially and reports every item outcome.
class BulkArchiveDocuments {
  /// Creates the use case over the existing single-document [archive].
  const BulkArchiveDocuments(this.archive);

  /// The source-preserving single-document Archive rule.
  final DocumentMutation archive;

  /// Archives [request] in its supplied visible order.
  Future<BulkDocumentOutcome> call(BulkDocumentRequest request) =>
      _run(request.documentIds, archive);
}

/// Moves selected documents to recoverable Trash after explicit confirmation.
class BulkTrashDocuments {
  /// Creates the use case over the existing single-document [trash].
  const BulkTrashDocuments(this.trash);

  /// The recoverable single-document Trash rule.
  final DocumentMutation trash;

  /// Moves [request] to Trash in supplied order.
  Future<BulkDocumentOutcome> call(BulkDocumentRequest request) async {
    if (!request.destructiveActionConfirmed) {
      return BulkDocumentOutcome(
        failed: [
          for (final id in request.documentIds)
            BulkDocumentFailure(
              documentId: id,
              failure: const Failure.validation(
                issue: ValidationIssue.bulkActionNotConfirmed,
                debugDetail: 'Bulk Trash requires explicit confirmation.',
              ),
            ),
        ],
      );
    }
    return _run(request.documentIds, trash);
  }
}

/// Moves one document into the library folder at the given segments.
typedef DocumentFolderMove =
    Future<Result<dynamic>> Function(DocumentId id, List<String> folders);

/// Moves selected documents to one reviewed destination.
///
/// Enforces that a bulk move only runs against a destination the user chose,
/// and moves each document through the single-document rule — so a name
/// collision fails that document alone, without overwriting anything, while
/// the others still move. Documents already at the destination succeed with
/// no file operation.
class BulkMoveDocuments {
  /// Creates the use case over the existing single-document [move].
  const BulkMoveDocuments(this.move);

  /// The path-addressed single-document Move rule.
  final DocumentFolderMove move;

  /// Moves [request] to its destination in supplied visible order.
  ///
  /// Every document fails with `ValidationIssue.bulkActionNotConfirmed` when
  /// [BulkDocumentRequest.destinationFolders] is null.
  Future<BulkDocumentOutcome> call(BulkDocumentRequest request) async {
    final destination = request.destinationFolders;
    if (destination == null) {
      return BulkDocumentOutcome(
        failed: [
          for (final id in request.documentIds)
            BulkDocumentFailure(
              documentId: id,
              failure: const Failure.validation(
                issue: ValidationIssue.bulkActionNotConfirmed,
                debugDetail: 'Bulk Move requires a chosen destination.',
              ),
            ),
        ],
      );
    }
    return _run(request.documentIds, (id) => move(id, destination));
  }
}

Future<BulkDocumentOutcome> _run(
  List<DocumentId> documentIds,
  DocumentMutation mutate,
) async {
  final succeeded = <DocumentId>[];
  final failed = <BulkDocumentFailure>[];
  for (final id in documentIds) {
    final result = await mutate(id);
    switch (result) {
      case Success():
        succeeded.add(id);
      case Failed(:final failure):
        failed.add(BulkDocumentFailure(documentId: id, failure: failure));
    }
  }
  return BulkDocumentOutcome(succeeded: succeeded, failed: failed);
}
