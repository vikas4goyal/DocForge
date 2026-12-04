/// A bounded, lazily derived first-page preview for a document.
library;

import 'dart:io';

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/theme/app_tokens.dart';
import 'package:doc_scanly/core/widgets/paper_sheet.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:material_ui/material_ui.dart';

/// Resolves a cached thumbnail-sized rendering of one document page.
typedef DocumentThumbnailLoader =
    Future<Result<String>> Function(Document document, int pageNumber);

/// Synchronously returns an already-cached thumbnail path, or null.
typedef DocumentThumbnailPeek =
    String? Function(Document document, int pageNumber);

/// Where a [DocumentThumbnail] gets its image from.
///
/// [peek] answers immediately from what is already cached, so a row whose
/// preview was rendered on an earlier launch paints it on its first frame;
/// [load] renders (and caches) one when [peek] has nothing. Built at the
/// composition root over the library's thumbnail use case, and from fixtures
/// in previews and tests.
@immutable
class DocumentThumbnailSource {
  /// Creates a source from a [load]er and an optional synchronous [peek].
  const DocumentThumbnailSource({required this.load, this.peek});

  /// Renders, caches and returns the thumbnail when it is not cached.
  final DocumentThumbnailLoader load;

  /// Returns the cached thumbnail without any rendering, when there is one.
  final DocumentThumbnailPeek? peek;
}

/// Displays the first page of [document] without exposing its source PDF.
///
/// The widget uses [LibraryKeys.documentThumbnail] and announces
/// [LibrarySemantics.documentThumbnail]. A preview already cached for the
/// document's current content is shown on the first frame; otherwise
/// [LibraryKeys.documentThumbnailLoading] is shown while [thumbnails] renders
/// one. If [thumbnails] is absent or fails, a stable PDF placeholder is shown.
class DocumentThumbnail extends StatefulWidget {
  /// Creates a bounded preview for [document].
  const DocumentThumbnail({
    required this.document,
    super.key,
    this.thumbnails,
    this.width = 44,
    this.height = 56,
  });

  /// The document whose first page is represented.
  final Document document;

  /// Supplies page 1 as a private cached image path.
  final DocumentThumbnailSource? thumbnails;

  /// Width of the preview box in logical pixels.
  final double width;

  /// Height of the preview box in logical pixels.
  final double height;

  @override
  State<DocumentThumbnail> createState() => _DocumentThumbnailState();
}

class _DocumentThumbnailState extends State<DocumentThumbnail> {
  String? _cachedPath;
  Future<Result<String>>? _request;

  @override
  void initState() {
    super.initState();
    _requestThumbnail();
  }

  @override
  void didUpdateWidget(covariant DocumentThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.document;
    final after = widget.document;
    // A content change (size or revision) needs a new preview; a rename or
    // move of the same content does not, and re-requesting then would flash.
    if (before.id != after.id ||
        before.isProtected != after.isProtected ||
        before.sizeInBytes != after.sizeInBytes ||
        before.contentRevisionInstant != after.contentRevisionInstant ||
        (oldWidget.thumbnails == null && widget.thumbnails != null)) {
      _requestThumbnail();
    }
  }

  void _requestThumbnail() {
    final source = widget.thumbnails;
    if (widget.document.isProtected || source == null) {
      _cachedPath = null;
      _request = null;
      return;
    }
    // Peek first: a hit paints the preview immediately, with no loader frame.
    _cachedPath = source.peek?.call(widget.document, 1);
    // Store the Future once so an unrelated parent rebuild cannot reopen and
    // rerender the same PDF while the row remains mounted.
    _request = _cachedPath == null ? source.load(widget.document, 1) : null;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // Nothing will ever be drawn on a protected or source-less preview, so it
    // shows the blank (mist) sheet rather than an empty white page.
    final blank = widget.document.isProtected || widget.thumbnails == null;

    return Semantics(
      image: true,
      label: LibrarySemantics.documentThumbnail(widget.document.title),
      child: ExcludeSemantics(
        child: SizedBox(
          key: LibraryKeys.documentThumbnail(widget.document.id.value),
          width: widget.width,
          height: widget.height,
          child: PaperSheet(blank: blank, child: _content(context, tokens)),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, AppTokens tokens) {
    if (widget.document.isProtected) return _protectedPlaceholder(tokens);
    final cached = _cachedPath;
    if (cached != null) return _image(context, tokens, cached);
    final request = _request;
    if (request == null) return _placeholder(tokens);

    return FutureBuilder<Result<String>>(
      future: request,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(
            child: SizedBox.square(
              key: LibraryKeys.documentThumbnailLoading(
                widget.document.id.value,
              ),
              dimension: 18,
              child: const CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }

        final path = snapshot.data?.valueOrNull;
        if (path == null) return _placeholder(tokens);
        return _image(context, tokens, path);
      },
    );
  }

  Widget _image(BuildContext context, AppTokens tokens, String path) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: (widget.width * pixelRatio).ceil(),
      cacheHeight: (widget.height * pixelRatio).ceil(),
      // Keeps the previous frame while a rebuilt row re-resolves the same
      // file, so scrolling back to a row never flashes the placeholder.
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => _placeholder(tokens),
    );
  }

  /// A failed or missing preview: the PDF glyph on the mist face, so it never
  /// reads as a genuinely blank first page.
  Widget _placeholder(AppTokens tokens) => ColoredBox(
    color: tokens.mist,
    child: Center(
      child: Icon(Icons.picture_as_pdf_outlined, size: 24, color: tokens.slate),
    ),
  );

  Widget _protectedPlaceholder(AppTokens tokens) =>
      Center(child: Icon(Icons.lock_outline, size: 24, color: tokens.slate));
}
