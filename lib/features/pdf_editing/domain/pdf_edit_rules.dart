/// The rules governing what may be done to a PDF and what the result means.
///
/// Pure: no Flutter, no plugins, no file system. Which operations are allowed,
/// which pages they act on, what order a merge follows, where a split falls and
/// how a size change is reported are all decisions — and the PDF engine cannot
/// run in the host test VM, so every one of them is tested here rather than
/// through it (`design.md` §29).
library;

import 'dart:math' as math;

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/pdf_quality.dart';
import 'package:doc_scanly/core/failures/failure.dart';

/// An editing operation the user can invoke.
enum PdfEditOperation {
  /// Turn one page a quarter turn clockwise.
  rotate('Rotate', 'Rotate the selected page 90 degrees clockwise'),

  /// Remove selected pages.
  delete('Delete', 'Delete the selected pages'),

  /// Copy selected pages into a new document.
  extract('Extract', 'Create a new document from the selected pages'),

  /// Insert a copy of a page after it.
  duplicate('Duplicate', 'Insert a copy of the selected page after it'),

  /// Move the selected page one position toward the start.
  moveEarlier('Move earlier', 'Move the selected page earlier'),

  /// Move the selected page one position toward the end.
  moveLater('Move later', 'Move the selected page later'),

  /// Replace the document pages with a reviewed drag-and-drop order.
  reorder('Reorder', 'Save the new page order'),

  /// Join several documents into one.
  merge('Merge', 'Combine the selected documents into one'),

  /// Divide a document in two.
  split('Split', 'Divide this document into two at the chosen page'),

  /// Reduce the file size.
  compress('Compress', 'Reduce this document’s file size'),

  /// Stamp text across every page.
  watermark('Watermark', 'Add a text watermark to every page'),

  /// Require a password to open the file.
  protect('Protect', 'Require a password to open this document'),

  /// Remove an existing password.
  removePassword('Remove password', 'Remove this document’s password');

  const PdfEditOperation(this.label, this.semanticsLabel);

  /// The visible label of the control.
  final String label;

  /// What a screen reader announces for the control.
  final String semanticsLabel;

  /// Whether this operation needs at least one page selected.
  bool get needsSelection => switch (this) {
    PdfEditOperation.rotate ||
    PdfEditOperation.delete ||
    PdfEditOperation.extract ||
    PdfEditOperation.duplicate ||
    PdfEditOperation.moveEarlier ||
    PdfEditOperation.moveLater => true,
    _ => false,
  };

  /// Whether this operation produces a *new* document rather than changing one.
  ///
  /// Drives what happens afterwards: a new document is opened, whereas an
  /// in-place edit leaves the user looking at the document they were editing.
  bool get producesNewDocument => switch (this) {
    PdfEditOperation.extract ||
    PdfEditOperation.merge ||
    PdfEditOperation.split => true,
    _ => false,
  };
}

/// What an editing operation produced.
class EditedPdf {
  /// Creates a description of an edited file.
  const EditedPdf({
    required this.filePath,
    required this.pageCount,
    required this.sizeInBytes,
  });

  /// Where the result is on disk.
  final String filePath;

  /// How many pages it has.
  final int pageCount;

  /// Its size in bytes.
  final int sizeInBytes;
}

/// A PDF's metadata, as the metadata view shows it.
class PdfMetadata {
  /// Creates a metadata record.
  const PdfMetadata({
    required this.title,
    required this.pageCount,
    required this.sizeInBytes,
    required this.createdAt,
    required this.updatedAt,
    required this.isProtected,
  });

  /// The document's title.
  final String title;

  /// How many pages it has.
  final int pageCount;

  /// Its size in bytes.
  final int sizeInBytes;

  /// When it was created.
  final DateTime createdAt;

  /// When it was last modified.
  final DateTime updatedAt;

  /// Whether it needs a password to open.
  final bool isProtected;
}

/// Decisions about editing a PDF.
abstract final class PdfEditRules {
  /// The fewest pages a document may contain.
  ///
  /// A document with no pages is not a document; the library has no way to show
  /// one and the viewer has nothing to render.
  static const minimumPageCount = 1;

  /// The fewest documents a merge needs.
  static const minimumMergeCount = 2;

  /// Suffix used for the file an operation writes before it is put in place.
  ///
  /// Distinct from the `.partial` suffix used elsewhere so a stray file makes
  /// it obvious which subsystem left it.
  static const workingSuffix = '.editing';

  /// The quality preset used when compressing.
  ///
  /// Chosen to be visibly lossless on a scanned page at reading size while
  /// still recovering meaningful space from camera-resolution images.
  static const compressionImageQuality = 60;

  /// Pixels per PDF point a page is rasterized at when nothing on it says how
  /// many pixels it holds: 200 DPI, which keeps body text readable.
  ///
  /// Used for a page of text or drawings that carries only a small image — a
  /// logo, a signature, a chart. Such an image says nothing about the page, so
  /// the page's own size decides how many pixels it needs.
  static const pageRasterDensity = 200 / 72;

  /// The longest edge, in pixels, a page-derived render may have.
  ///
  /// A poster-sized page would otherwise ask for a bitmap of several hundred
  /// megabytes, which the device cannot hold.
  static const maximumRasterDimension = 4096;

  /// How far an image's shape may differ from its page's and still count as
  /// filling the page.
  ///
  /// Five percent: a scanner that trims or pads a margin still produces a
  /// page-filling image, while a logo or a photograph beside text does not.
  static const pageFillingShapeTolerance = 0.05;

  /// The pixel box a page is rendered into when compressed to [scalePercent].
  ///
  /// [pageWidth] and [pageHeight] are the page's size in points, after its
  /// rotation. [largestImageWidth] and [largestImageHeight] are the pixel size
  /// of the largest image on the page, or zero when it has none.
  ///
  /// The page's own size is the reference. An image only takes over when it
  /// fills the page — a scan — because then its pixels *are* the page, and the
  /// percentage has to mean a percentage of them. Taking the largest image as
  /// the reference whatever its size rendered a page of text at the size of
  /// its letterhead logo, which left the text unreadable.
  static ({int width, int height}) compressionRenderBox({
    required double pageWidth,
    required double pageHeight,
    required int scalePercent,
    int largestImageWidth = 0,
    int largestImageHeight = 0,
  }) {
    final quality = PdfQualityPercent(value: scalePercent);

    // A page the engine reports no size for can only be measured by what is
    // on it. Without this it would be rendered one pixel square.
    if (pageWidth <= 0 || pageHeight <= 0) {
      final hasImage = largestImageWidth > 0 && largestImageHeight > 0;
      return (
        width: quality.scaleDimension(
          hasImage ? largestImageWidth : _unknownPageWidth,
        ),
        height: quality.scaleDimension(
          hasImage ? largestImageHeight : _unknownPageHeight,
        ),
      );
    }

    final filling = _pageFillingDensity(
      pageWidth,
      pageHeight,
      largestImageWidth,
      largestImageHeight,
    );
    final reference = filling == null
        ? _bounded(
            pageWidth * pageRasterDensity,
            pageHeight * pageRasterDensity,
          )
        // Not bounded: this is the scan's own resolution, and the percentage
        // the user chose is a percentage of it.
        : (
            width: math.max(1, (pageWidth * filling).round()),
            height: math.max(1, (pageHeight * filling).round()),
          );

    return (
      width: quality.scaleDimension(reference.width),
      height: quality.scaleDimension(reference.height),
    );
  }

  /// An A4 page at [pageRasterDensity], for a page of unknown size with
  /// nothing on it to measure by.
  static const _unknownPageWidth = 1654;
  static const _unknownPageHeight = 2339;

  /// The pixels per point of an image that fills the page, or null when the
  /// largest image does not.
  ///
  /// Filling means the same shape as the page, within
  /// [pageFillingShapeTolerance], and at least one pixel per point. The second
  /// condition keeps a small picture that merely happens to have the page's
  /// proportions from being mistaken for a scan.
  static double? _pageFillingDensity(
    double pageWidth,
    double pageHeight,
    int imageWidth,
    int imageHeight,
  ) {
    if (pageWidth <= 0 ||
        pageHeight <= 0 ||
        imageWidth <= 0 ||
        imageHeight <= 0) {
      return null;
    }

    double? best;
    // Both ways up: a page rotated a quarter turn stores its scan unrotated.
    for (final (width, height) in [
      (imageWidth, imageHeight),
      (imageHeight, imageWidth),
    ]) {
      final shape = (width / height) / (pageWidth / pageHeight);
      if ((shape - 1).abs() > pageFillingShapeTolerance) continue;

      final density = math.min(width / pageWidth, height / pageHeight);
      if (density < 1) continue;
      if (best == null || density > best) best = density;
    }
    return best;
  }

  /// [width] by [height] as whole pixels, shrunk in proportion until neither
  /// edge exceeds [maximumRasterDimension].
  static ({int width, int height}) _bounded(double width, double height) {
    final longest = math.max(width, height);
    final scale = longest > maximumRasterDimension
        ? maximumRasterDimension / longest
        : 1.0;
    return (
      width: (width * scale).round().clamp(1, maximumRasterDimension),
      height: (height * scale).round().clamp(1, maximumRasterDimension),
    );
  }

  /// Whether [pages] may be deleted from a document of [pageCount].
  ///
  /// The rule the spec states directly: an operation that would empty a
  /// document is refused rather than attempted and rolled back.
  static bool canDelete(Set<int> pages, {required int pageCount}) =>
      pages.isNotEmpty && pageCount - pages.length >= minimumPageCount;

  /// The failure returned when [canDelete] is false.
  static const wouldEmptyDocument = Failure.validation(
    issue: ValidationIssue.documentWouldHaveNoPages,
  );

  /// The message shown when a delete is refused.
  static const wouldEmptyDocumentMessage =
      'A document must contain at least one page.';

  /// Whether [documents] can be merged.
  static bool canMerge(List<Document> documents) =>
      documents.length >= minimumMergeCount;

  /// Whether a split at [afterPage] is valid for a document of [pageCount].
  ///
  /// One-based and *exclusive of the last page*: splitting after the final page
  /// would produce an empty second document, which is not a split.
  static bool canSplit(int afterPage, {required int pageCount}) =>
      pageCount > 1 && afterPage >= 1 && afterPage < pageCount;

  /// The zero-based page indices remaining after [removed] are deleted.
  static List<int> pagesAfterDeleting(
    Set<int> removed, {
    required int pageCount,
  }) => [
    for (var index = 0; index < pageCount; index++)
      if (!removed.contains(index)) index,
  ];

  /// The zero-based page indices of a document with [page] duplicated.
  ///
  /// The copy goes immediately after the original, which is what the spec
  /// requires and what makes a duplicated page findable without scrolling.
  static List<int> pagesAfterDuplicating(int page, {required int pageCount}) =>
      [
        for (var index = 0; index < pageCount; index++) ...[
          index,
          if (index == page) index,
        ],
      ];

  /// The two page ranges a split at [afterPage] produces.
  ///
  /// Zero-based, and together they are exactly the original in order — which is
  /// the property the split scenario states and the test asserts.
  static ({List<int> first, List<int> second}) splitRanges(
    int afterPage, {
    required int pageCount,
  }) => (
    first: [for (var index = 0; index < afterPage; index++) index],
    second: [for (var index = afterPage; index < pageCount; index++) index],
  );

  /// [selected] as an ordered, de-duplicated list of zero-based indices.
  ///
  /// A selection arrives in tap order and may contain a page twice if the user
  /// double-tapped. Extraction has to produce pages in *document* order, which
  /// is what sorting here guarantees regardless of how the UI collected them.
  static List<int> orderedSelection(Iterable<int> selected) =>
      (selected.toSet().toList()..sort());

  /// Whether compression produced enough benefit to be worth keeping.
  ///
  /// A rewrite can legitimately come out *larger* — re-encoding already-optimal
  /// images adds overhead — and the spec requires the original to be kept and
  /// the user told, rather than a "compressed" file that is bigger.
  static bool compressionWorthKeeping({
    required int originalBytes,
    required int compressedBytes,
  }) => compressedBytes < originalBytes;

  /// How a size change from [originalBytes] to [newBytes] is reported.
  static String sizeChangeMessage({
    required int originalBytes,
    required int newBytes,
  }) {
    if (newBytes >= originalBytes) {
      return 'This document is already as small as it can be.';
    }

    final saved = originalBytes - newBytes;
    final percent = originalBytes == 0
        ? 0
        : (saved * 100 / originalBytes).round();

    return 'Reduced by $percent% — ${_bytes(originalBytes)} '
        'to ${_bytes(newBytes)}.';
  }

  /// Whether [text] can be used as a watermark.
  static bool isValidWatermark(String text) => text.trim().isNotEmpty;

  /// Whether [password] can be used to protect a document.
  ///
  /// A blank password produces a file that prompts and then accepts nothing,
  /// which is worse than no protection at all.
  static bool isValidPassword(String password) => password.trim().isNotEmpty;

  /// The title given to a document extracted from a document of that title.
  static String extractedTitle(String sourceTitle, int pageCount) =>
      pageCount == 1
      ? '$sourceTitle (1 page)'
      : '$sourceTitle ($pageCount pages)';

  /// The title given to the merged result of [documents].
  ///
  /// Named after the first document rather than joining every title: three
  /// merged statements would otherwise produce a name too long to read in a
  /// list, and the user can rename it.
  static String mergedTitle(List<Document> documents) => documents.isEmpty
      ? 'Merged document'
      : '${documents.first.title} (merged)';

  /// The titles given to the two halves of a split of [sourceTitle].
  static ({String first, String second}) splitTitles(String sourceTitle) =>
      (first: '$sourceTitle (1)', second: '$sourceTitle (2)');

  /// The label announced for the thumbnail of page [pageNumber].
  ///
  /// Names the page *and* whether it is selected, which the accessibility
  /// scenario requires — a thumbnail that only announces "page 3" gives a
  /// screen-reader user no way to know what they have chosen.
  static String pageSemanticsLabel(
    int pageNumber, {
    required int pageCount,
    required bool isSelected,
  }) =>
      'Page $pageNumber of $pageCount, '
      '${isSelected ? 'selected' : 'not selected'}';

  /// The label shown while an operation runs on [completed] of [total] pages.
  static String progressLabel(int completed, int total) =>
      total <= 1 ? 'Working…' : 'Page $completed of $total…';

  /// Formats [bytes] the way the metadata view and size reports show it.
  static String _bytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
