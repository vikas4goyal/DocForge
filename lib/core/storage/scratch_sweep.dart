/// Start-of-run cleanup for the app's private working folders.
library;

import 'dart:io';

/// Empties each of [directories], leaving the directories themselves in place.
///
/// These are the private folders that hold a file only while one operation is
/// using it: a PDF being built, a copy handed to the share sheet, a page
/// decrypted so it could be recompressed. Each operation removes what it made,
/// but only if it gets to finish. A run that was killed part-way leaves its
/// files behind, and some of them are readable copies of documents the user
/// protected with a password.
///
/// Call it once at startup, before anything can be using the folders: nothing
/// in them is carried from one run to the next, so everything found is left
/// over.
///
/// Returns how many entries were removed. A folder that cannot be read or an
/// entry that cannot be deleted is skipped: this is housekeeping, and it must
/// never be the reason the app fails to start.
Future<int> emptyScratchDirectories(Iterable<Directory> directories) async {
  var removed = 0;
  for (final directory in directories) {
    try {
      if (!directory.existsSync()) continue;
      await for (final entity in directory.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
          removed++;
        } on FileSystemException {
          // Left for the next start.
        }
      }
    } on FileSystemException {
      // Left for the next start.
    }
  }
  return removed;
}

/// Removes the entries of [directories] that were last changed before
/// [olderThan] ago, leaving newer ones alone.
///
/// For a working folder that something outside this run can fill before the
/// sweep happens. The inbox for files shared into the app is one: a share
/// that starts the app is copied there by the platform side before any of
/// this code runs, so emptying the folder would delete the very file about to
/// be imported. Anything older than [olderThan] cannot belong to this run.
///
/// Returns how many entries were removed, and skips what it cannot read or
/// delete for the same reason [emptyScratchDirectories] does.
Future<int> removeStaleScratchEntries(
  Iterable<Directory> directories, {
  required Duration olderThan,
  DateTime? now,
}) async {
  final cutoff = (now ?? DateTime.now()).subtract(olderThan);
  var removed = 0;
  for (final directory in directories) {
    try {
      if (!directory.existsSync()) continue;
      await for (final entity in directory.list(followLinks: false)) {
        try {
          final changed = entity.statSync().modified;
          if (!changed.isBefore(cutoff)) continue;
          await entity.delete(recursive: true);
          removed++;
        } on FileSystemException {
          // Left for the next start.
        }
      }
    } on FileSystemException {
      // Left for the next start.
    }
  }
  return removed;
}
