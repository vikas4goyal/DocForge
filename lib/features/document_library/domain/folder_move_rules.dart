/// Which destinations a folder may be moved to.
///
/// Pure value logic over folder segments — no storage, no Flutter — so every
/// rule is unit-testable and both the destination picker and the move use case
/// apply exactly the same ones.
library;

import 'package:doc_scanly/core/failures/failure.dart';

/// Why a folder cannot be moved to a destination.
enum FolderMoveRefusal {
  /// The source is the library root, which cannot move.
  root,

  /// The destination is the folder itself or lies inside it.
  intoItself,

  /// The destination is the folder's current parent: nothing would change.
  alreadyThere,

  /// The destination already holds a folder of the same name.
  nameTaken;

  /// The typed validation issue reported for this refusal.
  ValidationIssue get issue => switch (this) {
    FolderMoveRefusal.root => ValidationIssue.illegalName,
    FolderMoveRefusal.intoItself => ValidationIssue.folderMoveIntoItself,
    FolderMoveRefusal.alreadyThere => ValidationIssue.alreadyAtDestination,
    FolderMoveRefusal.nameTaken => ValidationIssue.duplicateFolderName,
  };
}

/// The rules for moving the folder at a source path beneath a new parent.
abstract final class FolderMoveRules {
  /// Whether [path] is [ancestor] itself or lies beneath it.
  ///
  /// Compares whole segments, so `Tax` is not an ancestor of `Taxes`.
  static bool isAtOrBelow(List<String> path, List<String> ancestor) {
    if (path.length < ancestor.length) return false;
    for (var index = 0; index < ancestor.length; index++) {
      if (path[index] != ancestor[index]) return false;
    }
    return true;
  }

  /// Whether [destinationParent] is where [source] already sits.
  static bool isCurrentParent(
    List<String> source,
    List<String> destinationParent,
  ) =>
      source.isNotEmpty &&
      destinationParent.length == source.length - 1 &&
      isAtOrBelow(source, destinationParent);

  /// Whether [name] matches one of [siblingNames], ignoring case.
  ///
  /// Case-insensitive because both platforms' default filesystems are, and two
  /// folders differing only by case would be one directory on disk.
  static bool collides(String name, Iterable<String> siblingNames) {
    final wanted = name.toLowerCase();
    return siblingNames.any((sibling) => sibling.toLowerCase() == wanted);
  }

  /// Returns why [source] cannot move beneath [destinationParent], or null.
  ///
  /// [destinationFolderNames] are the names of the folders already directly
  /// inside [destinationParent]; pass null to skip the collision rule when the
  /// destination's contents are not known yet (for example while a picker is
  /// still listing them).
  static FolderMoveRefusal? check(
    List<String> source,
    List<String> destinationParent, {
    Iterable<String>? destinationFolderNames,
  }) {
    if (source.isEmpty) return FolderMoveRefusal.root;
    if (isAtOrBelow(destinationParent, source)) {
      return FolderMoveRefusal.intoItself;
    }
    if (isCurrentParent(source, destinationParent)) {
      return FolderMoveRefusal.alreadyThere;
    }
    if (destinationFolderNames != null &&
        collides(source.last, destinationFolderNames)) {
      return FolderMoveRefusal.nameTaken;
    }
    return null;
  }
}
