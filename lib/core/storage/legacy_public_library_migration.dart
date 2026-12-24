/// One-time compatibility migration for the retired public-folder identity.
library;

import 'dart:async';
import 'dart:io';

/// Result of a legacy public-folder migration.
class LegacyPublicLibraryMigrationReport {
  /// Creates a report.
  const LegacyPublicLibraryMigrationReport({
    this.copiedFiles = 0,
    this.failedFiles = 0,
    this.removedSource = false,
  });

  /// Number of payloads copied and verified during this run.
  final int copiedFiles;

  /// Number of payloads that could not be moved and are still in the retired
  /// folder, to be tried again on the next start.
  final int failedFiles;

  /// Whether all retired source trees were cleaned up.
  final bool removedSource;
}

/// Copies retired iOS folder trees into DocScanly before normal writes begin.
///
/// The retired names are intentionally isolated in this migration. Copy and
/// byte verification happen before cleanup, and a repeated run adopts copies
/// that were already verified before an interruption.
class LegacyPublicLibraryMigration {
  /// Creates the migration inside [documentsContainer].
  const LegacyPublicLibraryMigration(this.documentsContainer);

  /// The application Documents container.
  final Directory documentsContainer;

  /// The folder the retired product kept its library in.
  ///
  /// Public so a test of the start-up that runs this migration can place a
  /// document there without spelling the retired name a second time.
  static const legacyLibraryName = 'DocForge';
  static const _currentLibraryName = 'DocScanly';
  static const _legacyTrashName = '.docforge-trash';
  static const _currentTrashName = '.docscanly-trash';

  /// Copies, verifies, and removes each retired public tree.
  ///
  /// Never throws. This runs while the app is starting, before there is
  /// anything on screen, and a move that cannot finish right now (a full
  /// disk, a file that will not read) is no reason to refuse to open: the
  /// documents it could not move stay where they were, untouched, and the
  /// next start tries them again. The report says how many those were.
  Future<LegacyPublicLibraryMigrationReport> run() async {
    final source = Directory('${documentsContainer.path}/$legacyLibraryName');
    if (!source.existsSync()) {
      return const LegacyPublicLibraryMigrationReport(removedSource: true);
    }

    var copied = 0;
    var failed = 0;
    try {
      final destination = Directory(
        '${documentsContainer.path}/$_currentLibraryName',
      );
      await destination.create(recursive: true);

      await for (final entity in source.list(recursive: true)) {
        final rawRelative = entity.path.substring(source.path.length + 1);
        final parts = rawRelative.split(Platform.pathSeparator);
        if (parts.first == _legacyTrashName) parts[0] = _currentTrashName;
        final target =
            '${destination.path}/${parts.join(Platform.pathSeparator)}';
        try {
          if (entity is Directory) {
            await Directory(target).create(recursive: true);
          } else if (entity is File) {
            if (await _move(entity, File(target))) copied++;
          }
        } on FileSystemException {
          // One payload that will not move does not stop the others.
          failed++;
        }
      }

      await _deleteEmptyTree(source);
    } on Object {
      // The listing itself failed, or the folder could not be made. Whatever
      // was not moved is still in the retired folder.
      failed++;
    }
    return LegacyPublicLibraryMigrationReport(
      copiedFiles: copied,
      failedFiles: failed,
      removedSource: !source.existsSync(),
    );
  }

  /// Moves [entity] to [target], returning whether its bytes were copied.
  ///
  /// False when an identical file was already at [target], which is what a
  /// run interrupted after its copy leaves behind: the source is then just
  /// removed.
  ///
  /// The copy is written beside its destination under a dot-name and renamed
  /// into place only once it has been compared with the source. Copying
  /// straight onto the name meant a run killed part-way left a cut-short file
  /// there; the next run, seeing a file that differed, kept that broken one
  /// under the document's name and filed the real document as "(legacy 1)".
  /// The working name is the one the library store uses, so a leftover is
  /// removed by the store's own start-up tidy.
  Future<bool> _move(File entity, File target) async {
    await target.parent.create(recursive: true);
    var destination = target;
    if (target.existsSync()) {
      if (await _sameBytes(entity, target)) {
        await entity.delete();
        return false;
      }
      // An unexpected independently-created destination is preserved. The
      // legacy payload receives a stable suffix and reconciliation surfaces
      // both instead of one silently replacing the other.
      destination = await _collisionTarget(target);
    }

    final staged = File(
      '${destination.parent.path}/'
      '.docscanly-${DateTime.now().microsecondsSinceEpoch}.part',
    );
    try {
      await entity.copy(staged.path);
      if (!await _sameBytes(entity, staged)) {
        throw const FileSystemException('legacy copy verification failed');
      }
      await staged.rename(destination.path);
    } on Object {
      // The source has not been touched, so nothing is lost by giving up.
      try {
        if (staged.existsSync()) staged.deleteSync();
      } on FileSystemException {
        // The failure that led here is the one worth reporting.
      }
      rethrow;
    }
    await entity.delete();
    return true;
  }

  Future<File> _collisionTarget(File target) async {
    final dot = target.path.lastIndexOf('.');
    final stem = dot > target.parent.path.length
        ? target.path.substring(0, dot)
        : target.path;
    final extension = dot > target.parent.path.length
        ? target.path.substring(dot)
        : '';
    var sequence = 1;
    while (true) {
      final candidate = File('$stem (legacy $sequence)$extension');
      if (!candidate.existsSync()) return candidate;
      sequence++;
    }
  }

  Future<bool> _sameBytes(File first, File second) async {
    if (await first.length() != await second.length()) return false;
    final firstStream = first.openRead();
    final secondStream = second.openRead();
    final firstIterator = StreamIterator<List<int>>(firstStream);
    final secondIterator = StreamIterator<List<int>>(secondStream);
    try {
      var firstBytes = <int>[];
      var secondBytes = <int>[];
      var firstIndex = 0;
      var secondIndex = 0;
      while (true) {
        if (firstIndex == firstBytes.length) {
          if (!await firstIterator.moveNext()) {
            return secondIndex == secondBytes.length &&
                !await secondIterator.moveNext();
          }
          firstBytes = firstIterator.current;
          firstIndex = 0;
        }
        if (secondIndex == secondBytes.length) {
          if (!await secondIterator.moveNext()) return false;
          secondBytes = secondIterator.current;
          secondIndex = 0;
        }
        final count =
            (firstBytes.length - firstIndex) <
                (secondBytes.length - secondIndex)
            ? firstBytes.length - firstIndex
            : secondBytes.length - secondIndex;
        for (var index = 0; index < count; index++) {
          if (firstBytes[firstIndex + index] !=
              secondBytes[secondIndex + index]) {
            return false;
          }
        }
        firstIndex += count;
        secondIndex += count;
      }
    } finally {
      await firstIterator.cancel();
      await secondIterator.cancel();
    }
  }

  Future<void> _deleteEmptyTree(Directory root) async {
    final directories = <Directory>[];
    await for (final entity in root.list(recursive: true)) {
      if (entity is Directory) directories.add(entity);
    }
    directories.sort((a, b) => b.path.length.compareTo(a.path.length));
    for (final directory in directories) {
      if (directory.existsSync() && directory.listSync().isEmpty) {
        await directory.delete();
      }
    }
    if (root.existsSync() && root.listSync().isEmpty) await root.delete();
  }
}
