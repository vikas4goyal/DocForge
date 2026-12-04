/// A place in the library that documents or a folder can be moved to.
library;

import 'package:doc_scanly/features/document_library/domain/folder_move_rules.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'move_destination.freezed.dart';

/// One row of a move destination picker.
@freezed
abstract class MoveDestination with _$MoveDestination {
  /// Creates a destination at [folders]; empty [folders] is the library root.
  const factory MoveDestination({
    /// Folder segments from the library root.
    required List<String> folders,

    /// Why this destination cannot be chosen, or null when it can.
    FolderMoveRefusal? refusal,
  }) = _MoveDestination;

  const MoveDestination._();

  /// Whether this is the library root.
  bool get isRoot => folders.isEmpty;

  /// Whether the user may choose this destination.
  bool get isEligible => refusal == null;

  /// The destination's path as shown to the user, for example `Tax/2026`.
  ///
  /// The root has no path; widgets label it separately.
  String get displayPath => folders.join('/');

  /// A stable token for widget keys, unique per destination.
  ///
  /// Segment-joined because two folders may share a name under different
  /// parents; the root is `root`.
  String get pathToken => isRoot ? 'root' : folders.join('__');
}
