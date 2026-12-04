/// A bounded, lazily derived first-page preview for a document.
library;

import 'dart:io';

import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/failures/result.dart';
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
    final theme = Theme.of(context);

    return Semantics(
      image: true,
      label: LibrarySemantics.documentThumbnail(widget.document.title),
      child: ExcludeSemantics(
        child: SizedBox(
          key: LibraryKeys.documentThumbnail(widget.document.id.value),
          width: widget.width,
          height: widget.height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(6),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: _content(context, theme),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, ThemeData theme) {
    if (widget.document.isProtected) return _protectedPlaceholder(theme);
    final cached = _cachedPath;
    if (cached != null) return _image(context, theme, cached);
    final request = _request;
    if (request == null) return _placeholder(theme);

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
        if (path == null) return _placeholder(theme);
        return _image(context, theme, path);
      },
    );
  }

  Widget _image(BuildContext context, ThemeData theme, String path) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: (widget.width * pixelRatio).ceil(),
      cacheHeight: (widget.height * pixelRatio).ceil(),
      // Keeps the previous frame while a rebuilt row re-resolves the same
      // file, so scrolling back to a row never flashes the placeholder.
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => _placeholder(theme),
    );
  }

  Widget _placeholder(ThemeData theme) => Center(
    child: Icon(
      Icons.picture_as_pdf_outlined,
      size: 24,
      color: theme.colorScheme.primary,
    ),
  );

  Widget _protectedPlaceholder(ThemeData theme) => Center(
    child: Icon(Icons.lock_outline, size: 24, color: theme.colorScheme.primary),
  );
}
