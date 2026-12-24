/// The seams between importing and the platform's content sources.
///
/// Separate interfaces per source, because each is granted by a different
/// permission, fails in a different way and is substituted independently — a
/// test for the share-sheet path has no interest in the photo library.
library;

import 'package:doc_scanly/core/failures/result.dart';
import 'package:equatable/equatable.dart';

/// Offers the photo library.
abstract interface class GalleryPicker {
  /// Asks the user to choose images, returning their paths in selection order.
  ///
  /// Returns an empty list when the user cancelled. Cancellation is a
  /// successful empty result rather than a failure: nothing went wrong and the
  /// spec requires the application to return to the previous screen with
  /// nothing said.
  ///
  /// Fails with a permission failure when photo access was refused, which the
  /// UI turns into the permission-denied view rather than an error.
  Future<Result<List<String>>> pickImages();
}

/// Offers the device's file browser.
abstract interface class FileBrowser {
  /// Asks the user to choose PDFs or images, returning their paths in order.
  ///
  /// As with [GalleryPicker.pickImages], an empty list means cancelled.
  Future<Result<List<String>>> pickFiles();
}

/// One file another application handed over.
class SharedFile extends Equatable {
  /// Creates a shared file at [path], optionally described by [mimeType].
  const SharedFile(this.path, {this.mimeType});

  /// Where the file is now.
  final String path;

  /// What the sending application said the file is, when it said.
  ///
  /// Carried alongside the path because a name is not always enough: a PDF
  /// shared as "Statement", with no extension, is still a PDF, and the sender
  /// said so.
  final String? mimeType;

  @override
  List<Object?> get props => [path, mimeType];
}

/// Content handed to DocScanly by another application.
///
/// Covers both cases the spec names: a file shared while DocScanly was closed,
/// which is waiting at launch, and one shared while it was already running.
abstract interface class SharedContentSource {
  /// Content that was shared before the application finished launching.
  ///
  /// Empty when DocScanly was opened normally. Read once, at startup, so a
  /// cold-launch share is not lost before anything is listening.
  Future<Result<List<String>>> pending();

  /// Content shared while the application is running.
  ///
  /// A broadcast stream, so both the router and a screen can listen without
  /// one of them consuming the other's events.
  Stream<List<String>> get incoming;

  /// Releases the platform listener.
  Future<void> dispose();
}

/// A [SharedContentSource] that also keeps the copies it hands over.
///
/// On Android a shared file reaches DocScanly as a private copy in an inbox
/// folder. Two things follow that a plain list of paths cannot express: the
/// sender's description of each file has to travel with it, and somebody has
/// to delete the copy afterwards.
///
/// A separate interface rather than more members on [SharedContentSource], so
/// a source with neither — which is every stand-in that only needs to deliver
/// paths — stays three methods long.
abstract interface class SharedContentInbox implements SharedContentSource {
  /// What the sender said the file at [path] is, or null when it did not say.
  String? mimeTypeOf(String path);

  /// Deletes the private copy at [path], once its import has finished.
  ///
  /// Does nothing for a path that is not one of this inbox's copies, so it is
  /// safe to call for anything that was imported.
  Future<void> release(String path);
}

/// What a PDF turned out to be when it was inspected.
class InspectedPdf extends Equatable {
  /// Creates a description of an inspected PDF.
  const InspectedPdf({required this.pageCount, this.isProtected = false});

  /// How many pages it has.
  final int pageCount;

  /// Whether it needed a password to open.
  ///
  /// Read from the file, not inferred from whether a password was to hand: a
  /// password offered to a file that never asked for one does not make it
  /// protected.
  final bool isProtected;

  @override
  List<Object?> get props => [pageCount, isProtected];
}

/// Reports what a PDF file is, without rendering it.
///
/// Declared here rather than reused from the viewer because a feature may not
/// import another feature; the implementation is supplied by the composition
/// root (`design.md` §2).
abstract interface class ImportedPdfInspector {
  /// Opens the PDF at [filePath] and reports what it is.
  ///
  /// Fails with a corrupt-file failure when it cannot be parsed and with an
  /// authentication failure when it is password-protected and [password] does
  /// not open it — which is what the import flow turns into its password
  /// prompt.
  Future<Result<InspectedPdf>> inspect(String filePath, {String? password});
}
