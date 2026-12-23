/// The rules governing what may be imported and what happens to it.
///
/// Pure: no Flutter, no plugins, no file system. Which file types are accepted,
/// which permission a source needs, what a rejection says and how many
/// documents a batch produced are all decisions, and every one is unit-tested
/// without a picker in sight.
library;

import 'package:doc_scanly/core/contracts/models/scanned_page_bundle.dart';
import 'package:doc_scanly/core/failures/failure.dart';

/// Where imported content came from.
enum ImportSource {
  /// The device camera, which starts the scanning flow.
  camera('Camera', 'Scan a new page with the camera'),

  /// The photo library.
  gallery('Photo gallery', 'Choose images from the photo gallery'),

  /// Files stored on the device.
  files('Device files', 'Choose a PDF or images from device files'),

  /// Content handed to the application by another application.
  shareSheet(
    'Shared with DocScanly',
    'Content shared from another application',
  );

  const ImportSource(this.label, this.semanticsLabel);

  /// The visible label of this source.
  final String label;

  /// What a screen reader announces, describing where content comes from.
  final String semanticsLabel;

  /// The page source recorded on a bundle imported this way.
  PageSource get pageSource => switch (this) {
    ImportSource.camera => PageSource.camera,
    ImportSource.gallery => PageSource.gallery,
    ImportSource.files => PageSource.files,
    ImportSource.shareSheet => PageSource.shareSheet,
  };

  /// The permission this source needs, or null when it needs none.
  ///
  /// The share sheet needs none: the other application has already granted
  /// access to the content by sending it. Requesting one anyway would be a
  /// prompt the user cannot connect to anything they did.
  PermissionKind? get permission => switch (this) {
    ImportSource.camera => PermissionKind.camera,
    ImportSource.gallery => PermissionKind.photos,
    ImportSource.files => PermissionKind.files,
    ImportSource.shareSheet => null,
  };
}

/// What an imported file turned out to be.
enum ImportedFileKind {
  /// A supported still image, which becomes a page.
  image,

  /// A PDF, which becomes a document directly.
  pdf,

  /// Something DocScanly cannot read.
  unsupported,
}

/// One file selected for import.
class ImportCandidate {
  /// Creates a candidate at [path].
  const ImportCandidate({
    required this.path,
    required this.kind,
    this.mimeType,
  });

  /// Where the file is now, before anything has been copied.
  final String path;

  /// What it turned out to be.
  final ImportedFileKind kind;

  /// What whoever supplied the file said it is, when they said.
  final String? mimeType;

  /// Whether this candidate can be imported at all.
  bool get isSupported => kind != ImportedFileKind.unsupported;
}

/// Decisions about importing.
abstract final class ImportRules {
  /// Image extensions DocScanly can turn into a page.
  ///
  /// HEIC is included because it is the iPhone camera's default format, and
  /// omitting it would reject most of a typical photo library.
  static const imageExtensions = <String>{
    'jpg',
    'jpeg',
    'png',
    'heic',
    'heif',
    'webp',
    'bmp',
    'tif',
    'tiff',
  };

  /// The one document extension DocScanly can import.
  static const pdfExtension = 'pdf';

  /// The directory name, inside app-private storage, holding imported pages.
  static const stagingDirectoryName = 'import_staging';

  /// The directory name, inside the cache, holding files shared into the app.
  ///
  /// Written by the Android side of the sharing plugin, one sub-directory per
  /// shared file, so this has to stay the same as `SharedInbox.DIRECTORY` in
  /// `third_party/receive_sharing_intent`.
  static const sharedInboxDirectoryName = 'shared_inbox';

  /// The MIME types DocScanly can import, and the extension each stands for.
  ///
  /// Used only when a file's own name does not say what it is.
  static const _extensionsByMimeType = <String, String>{
    'application/pdf': pdfExtension,
    'image/jpeg': 'jpg',
    'image/jpg': 'jpg',
    'image/png': 'png',
    'image/heic': 'heic',
    'image/heif': 'heif',
    'image/webp': 'webp',
    'image/bmp': 'bmp',
    'image/x-ms-bmp': 'bmp',
    'image/tiff': 'tif',
  };

  /// Returns the lower-cased extension of [path], without its dot.
  ///
  /// Returns an empty string when there is none — a file with no extension is
  /// a file DocScanly cannot classify, which is a rejection rather than a crash.
  static String extensionOf(String path) {
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  /// Returns the extension [mimeType] stands for, or an empty string.
  ///
  /// Empty for a missing type, a wildcard such as `image/*`, and any type
  /// DocScanly cannot import.
  static String extensionForMimeType(String? mimeType) {
    if (mimeType == null) return '';
    // Parameters such as "; charset=binary" are not part of the type.
    final type = mimeType.split(';').first.trim().toLowerCase();
    return _extensionsByMimeType[type] ?? '';
  }

  /// Returns the extension the file at [path] should be handled under.
  ///
  /// Its own, when that is one DocScanly can import. Otherwise the one
  /// [mimeType] stands for, and an empty string when neither says anything
  /// useful.
  static String importableExtensionOf(String path, {String? mimeType}) {
    final extension = extensionOf(path);
    if (extension == pdfExtension || imageExtensions.contains(extension)) {
      return extension;
    }
    return extensionForMimeType(mimeType);
  }

  /// Classifies the file at [path] by its extension, then by [mimeType].
  ///
  /// Extension rather than content, deliberately: the pickers on both platforms
  /// already filter by type, the file may be a security-scoped URL that cannot
  /// be read until it has been copied, and a PDF that is not really a PDF is
  /// caught when it is opened — which is the check that actually matters and
  /// which happens anyway.
  ///
  /// [mimeType] is consulted only when the extension settles nothing. A file
  /// shared from another application can arrive as "Statement" or
  /// "download.bin" with the sender saying it is a PDF, and refusing it for
  /// its name would be refusing a file we were told how to read.
  static ImportedFileKind kindFor(String path, {String? mimeType}) {
    final extension = importableExtensionOf(path, mimeType: mimeType);
    if (extension == pdfExtension) return ImportedFileKind.pdf;
    if (imageExtensions.contains(extension)) return ImportedFileKind.image;
    return ImportedFileKind.unsupported;
  }

  /// Classifies every path in [paths], preserving selection order.
  ///
  /// Order is preserved because the gallery scenario requires the selected
  /// images to become pages "in selection order", and a set or a map would lose
  /// exactly that.
  ///
  /// [mimeTypes] holds what is known about a path beyond its name, keyed by
  /// path. Paths missing from it are classified by extension alone.
  static List<ImportCandidate> classify(
    Iterable<String> paths, {
    Map<String, String> mimeTypes = const {},
  }) => [
    for (final path in paths)
      ImportCandidate(
        path: path,
        kind: kindFor(path, mimeType: mimeTypes[path]),
        mimeType: mimeTypes[path],
      ),
  ];

  /// The message shown when a selected file is of a type DocScanly cannot read.
  ///
  /// Names the supported types, which the spec requires: "unsupported file" on
  /// its own leaves the user with no idea what to select instead.
  static const unsupportedTypeMessage =
      'DocScanly can import PDFs and images (JPEG, PNG, HEIC, WebP, BMP and '
      'TIFF). That file is neither.';

  /// The title of a document suggested by an imported file at [path].
  ///
  /// The file's own name without its extension, because an imported file
  /// already has a name the user chose and a generated timestamp would discard
  /// it. Returns null when there is nothing usable, in which case the
  /// configured naming pattern applies.
  static String? suggestedTitle(String path) {
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    final base = (dot <= 0 ? name : name.substring(0, dot)).trim();
    return base.isEmpty ? null : base;
  }

  /// How the outcome of importing [count] documents is reported.
  ///
  /// The multiple-files scenario requires the user to be told how many
  /// documents were created, which a silent return to Home would not.
  static String importedCountMessage(int count) => switch (count) {
    0 => 'Nothing was imported.',
    1 => '1 document imported.',
    _ => '$count documents imported.',
  };

  /// How the outcome of a batch is reported when it did not all succeed.
  ///
  /// [imported] documents were created and [failed] files could not be. A
  /// batch that lost a file says so: reporting only the successes would leave
  /// the user counting documents to find out one is missing.
  static String outcomeMessage({required int imported, required int failed}) {
    if (failed <= 0) return importedCountMessage(imported);
    if (imported <= 0) {
      return failed == 1
          ? '1 file could not be imported.'
          : '$failed files could not be imported.';
    }
    return '$imported imported, $failed failed.';
  }

  /// The label shown while [completed] of [total] files are imported.
  static String progressLabel(int completed, int total) =>
      total <= 1 ? 'Importing…' : 'Importing file $completed of $total…';

  /// Whether a batch containing [candidates] can proceed at all.
  ///
  /// A batch with nothing supported in it is rejected before any work starts,
  /// so no partial document is created for a selection that could never have
  /// produced one.
  static bool hasAnythingToImport(List<ImportCandidate> candidates) =>
      candidates.any((candidate) => candidate.isSupported);
}
