/// A [PdfEditorRepository] backed by `pdf_manipulator`.
///
/// Deliberately thin. Every decision — which pages, in what order, whether an
/// operation is allowed at all, whether a compression was worth keeping, how
/// many pixels a page is rendered at — was made in the domain layer, and the
/// atomic replace was done by `AtomicPdfWrite`. What is left here is: open,
/// call, map the error.
///
/// That split is not tidiness for its own sake. `pdf_manipulator` is backed by
/// a native engine that does not load in the host test VM, exactly as the
/// OpenCV edge detector does not (§22). Anything decided in this file would be
/// untestable until the app runs on a device, so nothing is decided here.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/pdf_editing/domain/pdf_edit_rules.dart';
import 'package:doc_scanly/features/pdf_editing/domain/repositories/pdf_editor_repository.dart';
import 'package:doc_scanly/features/pdf_editing/infrastructure/repositories/pdfrx_pdf_unlocker.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_manipulator/io.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';

/// Edits PDFs using the `pdf_manipulator` engine.
///
/// Holds one [Pdf] handle for its lifetime and disposes it in [dispose]: the
/// engine spins up a worker per handle, and creating one per operation would
/// pay that cost on every rotate.
class PdfManipulatorEditor implements PdfEditorRepository {
  /// Creates the repository.
  ///
  /// [unlock] writes an unprotected copy of a protected PDF. It is a parameter
  /// only so a test can stand in for PDFium, which does not load on a host
  /// machine.
  PdfManipulatorEditor({PdfUnlocker unlock = unlockPdfWithPdfium})
    // A named public `unlock` parameter is clearer than exposing the private
    // field name solely to use an initializing formal.
    // ignore: prefer_initializing_formals
    : _unlock = unlock;

  final _pdf = Pdf();
  final PdfUnlocker _unlock;

  /// The page index the engine reads as "every page".
  static const _everyPage = -1;

  /// How to save an edit so the result is protected with [password] again.
  ///
  /// Only ever used on a document that is open without protection; see
  /// [_edit] for why.
  static PdfSaveOptions _protectedWith(String? password) => password == null
      ? const PdfSaveOptions.fullRewrite()
      : PdfSaveOptions.fullRewrite(
          encryption: PdfEncryptionConfig(
            ownerPassword: password,
            userPassword: password,
          ),
        );

  /// Runs [work] on a copy of [sourcePath] that is not protected.
  ///
  /// The editing engine is never given a protected document. Asked to save
  /// one it had opened with its password, it copied each page's data across
  /// still encrypted, so the result opened and had the right number of pages
  /// but showed nothing on any of them: rotating a page, deleting one, adding
  /// a watermark or compressing destroyed a protected document. So a protected
  /// source is unlocked first, by [_unlock], and the engine works on that.
  ///
  /// The unlocked copy is written beside [destinationPath], which is always
  /// inside the application's private working folder, and removed before this
  /// returns, whether or not [work] succeeded. A source with no [password] is
  /// handed over as it is.
  Future<T> _withUnlocked<T>(
    String sourcePath,
    String destinationPath,
    String? password,
    Future<T> Function(String plainPath) work,
  ) async {
    if (password == null) return work(sourcePath);

    final unlocked = File('$destinationPath.unlocked');
    try {
      await _unlock(sourcePath, unlocked.path, password);
      return await work(unlocked.path);
    } finally {
      if (unlocked.existsSync()) unlocked.deleteSync();
    }
  }

  /// Opens [sourcePath], applies [change] and saves the result to [sink].
  ///
  /// The result is protected with [password] again unless [protectResult] is
  /// false; putting protection on a document that has none is something the
  /// engine does correctly.
  Future<void> _edit(
    String sourcePath,
    String destinationPath,
    DataSink sink, {
    required String? password,
    required Future<void> Function(PdfEditor editor) change,
    bool protectResult = true,
  }) => _withUnlocked(sourcePath, destinationPath, password, (plainPath) async {
    final editor = await _pdf.edit(FileSource(File(plainPath)));
    try {
      await change(editor);
      await editor.save(
        sink,
        options: protectResult
            ? _protectedWith(password)
            // Left as the engine read it: this is an intermediate that is
            // about to be recompressed or merged, and squeezing it here would
            // be work done twice.
            : const PdfSaveOptions.fullRewrite(
                compress: false,
                garbageCollect: false,
              ),
      );
    } finally {
      await editor.dispose();
    }
  });

  @override
  Future<Result<void>> writePages(
    String sourcePath,
    String destinationPath,
    List<int> pages, {
    String? password,
    bool preserveProtection = true,
  }) => _run(
    destinationPath,
    sources: [sourcePath],
    (sink) => _edit(
      sourcePath,
      destinationPath,
      sink,
      password: password,
      protectResult: preserveProtection,
      // `selectPages` keeps exactly these pages, in this order — which is why
      // deleting, extracting and splitting all come through here rather than
      // each calling a different engine method.
      change: (editor) => editor.selectPages(pages),
    ),
  );

  @override
  Future<Result<void>> rotatePage(
    String sourcePath,
    String destinationPath, {
    required int page,
    required int degrees,
    String? password,
  }) => _run(
    destinationPath,
    sources: [sourcePath],
    (sink) => _edit(
      sourcePath,
      destinationPath,
      sink,
      password: password,
      change: (editor) => editor.rotatePage(page, degrees: degrees),
    ),
  );

  @override
  Future<Result<void>> merge(
    List<String> sourcePaths,
    String destinationPath,
  ) => _run(destinationPath, sources: sourcePaths, (sink) async {
    if (sourcePaths.isEmpty) {
      throw ArgumentError.value(
        sourcePaths,
        'sourcePaths',
        'must not be empty',
      );
    }
    // Opened here rather than through the package's `merge` shortcut: that
    // one releases its editor only when every step succeeded, so each failed
    // merge kept a native editor and its source file open.
    final editor = await _pdf.edit(FileSource(File(sourcePaths.first)));
    try {
      for (final path in sourcePaths.skip(1)) {
        await editor.mergeFrom(FileSource(File(path)));
      }
      await editor.save(sink);
    } finally {
      await editor.dispose();
    }
  });

  @override
  Future<Result<void>> compress(
    String sourcePath,
    String destinationPath, {
    int imageQuality = PdfEditRules.compressionImageQuality,
    int? dimensionScalePercent,
    String? password,
  }) => _run(
    destinationPath,
    sources: [sourcePath],
    // Unlocked once, here, so neither way of compressing ever hands the
    // engine a protected document; [password] from here on only says what to
    // protect the result with.
    (sink) => _withUnlocked(
      sourcePath,
      destinationPath,
      password,
      (plainPath) => dimensionScalePercent == null
          ? _compressStructurally(
              plainPath,
              sink,
              imageQuality: imageQuality,
              protectWith: password,
            )
          : _compressAtScale(
              plainPath,
              sink,
              scalePercent: dimensionScalePercent,
              imageQuality: imageQuality,
              protectWith: password,
            ),
    ),
  );

  /// Rasterizes each page at the slider's scale.
  ///
  /// `optimizeImages(quality:)` only changes JPEG quantization and may legally
  /// leave an already-compressed scan byte-for-byte unchanged. Compress PDF's
  /// shared quality contract instead represents width and height percentages,
  /// so candidates below 100% must also reduce raster dimensions. The caller
  /// extracts one page before invoking this method, keeping peak memory bounded.
  ///
  /// How many pixels a page gets is decided by
  /// [PdfEditRules.compressionRenderBox], from the page's own size; the page
  /// written back keeps the size the source page had.
  Future<void> _compressAtScale(
    String sourcePath,
    DataSink sink, {
    required int scalePercent,
    required int imageQuality,
    String? protectWith,
  }) async {
    final source = FileSource(File(sourcePath));
    final document = await _pdf.open(source);
    try {
      final largestImages = <({int width, int height})>[
        for (final page in document.pages)
          await _largestImageOn(document, page.index),
      ];

      // Vector-only PDFs have no meaningful raster dimension to scale. Keep
      // their text/vector content and use the native structural optimizer.
      if (largestImages.every((image) => image.width == 0)) {
        await _compressStructurally(
          sourcePath,
          sink,
          imageQuality: imageQuality,
          protectWith: protectWith,
        );
        return;
      }

      final output = pw.Document();
      for (var index = 0; index < document.pages.length; index++) {
        final page = document.pages[index];
        final box = PdfEditRules.compressionRenderBox(
          pageWidth: page.effectiveWidth,
          pageHeight: page.effectiveHeight,
          scalePercent: scalePercent,
          largestImageWidth: largestImages[index].width,
          largestImageHeight: largestImages[index].height,
        );
        final rendered = await document
            .render(
              pages: PdfPages.single(page.index),
              size: PdfRenderSize(maxWidth: box.width, maxHeight: box.height),
            )
            .first;
        final encoded = await jpegFromPageRender(
          rendered.data,
          quality: imageQuality.clamp(30, 95),
        );
        final memoryImage = pw.MemoryImage(encoded);
        output.addPage(
          pw.Page(
            // The source page's own size. Forcing every page to A4 width
            // changed the printed size of a letter, a receipt or an A3 sheet.
            pageFormat: _pageFormatOf(page, rendered),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Stack(
              children: <pw.Widget>[
                pw.Positioned.fill(
                  child: pw.Image(memoryImage, fit: pw.BoxFit.fill),
                ),
              ],
            ),
          ),
        );
      }
      await sink.write(await output.save());
    } finally {
      await document.dispose();
    }
  }

  /// The pixel size of the largest image on [page], or zero when it has none.
  Future<({int width, int height})> _largestImageOn(
    PdfDoc document,
    int page,
  ) async {
    var width = 0;
    var height = 0;
    await for (final image in document.extractImages(
      pages: PdfPages.single(page),
    )) {
      if (image.width * image.height > width * height) {
        width = image.width;
        height = image.height;
      }
    }
    return (width: width, height: height);
  }

  /// The format of the page [rendered] is written back onto.
  ///
  /// The source page's size, so the document prints as it did. A page the
  /// engine reports no size for falls back to A4 width at the render's shape,
  /// which is better than refusing the whole operation.
  pdf.PdfPageFormat _pageFormatOf(PdfPageInfo page, RenderedPage rendered) {
    final width = page.effectiveWidth;
    final height = page.effectiveHeight;
    if (width > 0 && height > 0) return pdf.PdfPageFormat(width, height);

    final fallbackWidth = pdf.PdfPageFormat.a4.width;
    return pdf.PdfPageFormat(
      fallbackWidth,
      fallbackWidth * rendered.height / rendered.width,
    );
  }

  /// Runs the engine's encoder-only compression on an unprotected source.
  ///
  /// Through the editor rather than the package's convenience `compress`, so
  /// the result can be protected with [protectWith] as it is saved.
  Future<void> _compressStructurally(
    String sourcePath,
    DataSink sink, {
    required int imageQuality,
    String? protectWith,
  }) async {
    final editor = await _pdf.edit(FileSource(File(sourcePath)));
    try {
      await editor.optimizeImages(quality: imageQuality);
      await editor.save(sink, options: _protectedWith(protectWith));
    } finally {
      await editor.dispose();
    }
  }

  @override
  Future<Result<void>> watermark(
    String sourcePath,
    String destinationPath, {
    required String text,
    String? password,
  }) => _run(
    destinationPath,
    sources: [sourcePath],
    // Not the package's `watermark` shortcut: it cannot take a password, so
    // through it every protected document failed as "needs a password" even
    // though the caller had supplied it.
    (sink) => _edit(
      sourcePath,
      destinationPath,
      sink,
      password: password,
      // One call for every page, which is what the spec requires and what a
      // per-page loop here would be able to get wrong.
      change: (editor) => editor.addWatermark(_everyPage, text),
    ),
  );

  @override
  Future<Result<void>> protect(
    String sourcePath,
    String destinationPath, {
    required String password,
  }) => _run(destinationPath, sources: [sourcePath], (sink) async {
    // Opened here rather than through the package's `encrypt` shortcut, which
    // releases its editor only on success.
    final editor = await _pdf.edit(FileSource(File(sourcePath)));
    try {
      await editor.save(
        sink,
        options: PdfSaveOptions.fullRewrite(
          // The same password is both owner and user password. DocScanly
          // offers one password, and an owner password the user does not know
          // would leave them unable to remove the protection they added.
          encryption: PdfEncryptionConfig(
            ownerPassword: password,
            userPassword: password,
          ),
        ),
      );
    } finally {
      await editor.dispose();
    }
  });

  @override
  Future<Result<void>> removePassword(
    String sourcePath,
    String destinationPath, {
    required String currentPassword,
  }) async {
    // PDFium takes the protection off and leaves everything else as it was:
    // the text can still be selected and nothing is redrawn. The editing
    // engine's own removal wrote pages that rendered blank, which is why this
    // used to rebuild every page as a picture of itself instead.
    final file = File(destinationPath);
    try {
      file.parent.createSync(recursive: true);
      await _unlock(sourcePath, destinationPath, currentPassword);
      return const Result<void>.success(null);
    } on Object catch (error) {
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } on Object {
          // Best-effort; the caller's working-file cleanup covers this too.
        }
      }
      return Result<void>.failure(
        failureForPdfEngineError(error, paths: [destinationPath, sourcePath]),
      );
    }
  }

  @override
  Future<Result<int>> pageCountOf(String filePath, {String? password}) async {
    try {
      final file = File(filePath);
      if (!file.existsSync()) {
        return const Result<int>.failure(Failure.notFound());
      }

      final document = await _pdf.open(FileSource(file), password: password);
      try {
        return Result<int>.success(document.pageCount);
      } finally {
        await document.dispose();
      }
    } on Object catch (error) {
      return Result<int>.failure(
        failureForPdfEngineError(error, paths: [filePath]),
      );
    }
  }

  /// Opens a sink at [destinationPath], runs [operation], and closes it.
  ///
  /// The sink is closed in a `finally` and the file removed on failure: a
  /// half-written destination left behind would be picked up by the verify step
  /// as a corrupt PDF, which is a confusing way to report "the engine failed".
  ///
  /// [sources] are the files the operation reads. They are named here only so
  /// their paths can be left out when an error's text is read for its cause.
  Future<Result<void>> _run(
    String destinationPath,
    Future<void> Function(DataSink sink) operation, {
    Iterable<String> sources = const [],
  }) async {
    final file = File(destinationPath);

    try {
      file.parent.createSync(recursive: true);
      final sink = await FileSink.create(file);

      try {
        await operation(sink);
      } finally {
        await sink.close();
      }

      return const Result<void>.success(null);
    } on Object catch (error) {
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } on Object {
          // Best-effort; the caller's working-file cleanup covers this too.
        }
      }
      return Result<void>.failure(
        failureForPdfEngineError(error, paths: [destinationPath, ...sources]),
      );
    }
  }

  /// Releases the engine handle.
  Future<void> dispose() => _pdf.dispose();
}

/// Re-encodes a rendered page, which the engine hands over as PNG, as JPEG.
///
/// On another isolate. Decoding and encoding a page are pure Dart and take
/// seconds for a page rendered at a scan's resolution; on the UI isolate that
/// froze the progress dialog and its Cancel button for the whole of it.
///
/// A top-level function so the closure sent to the isolate holds the bytes
/// and the quality and nothing else: one written inside the adapter would
/// drag the open document along, which cannot cross isolates.
Future<Uint8List> jpegFromPageRender(Uint8List png, {required int quality}) =>
    Isolate.run(() {
      final decoded = img.decodeImage(png);
      if (decoded == null) {
        throw const FormatException('page render was not a readable image');
      }
      return img.encodeJpg(decoded, quality: quality);
    });

/// Maps an engine error onto the failure the user is shown.
///
/// The password case has to be distinguished: it is the one failure the UI
/// answers with "try again" rather than an error view.
///
/// The error's type and, for a file error, its operating-system code decide
/// first. Only then is the text read, because the engine reports most of its
/// own failures as a message and nothing else. [paths] are the files the
/// operation touched: they are removed from the text before it is read, since
/// a document called "Password list.pdf" would otherwise turn every failure
/// that names it into "that password did not work".
Failure failureForPdfEngineError(
  Object error, {
  Iterable<String> paths = const [],
}) {
  final detail = '$error';

  switch (error) {
    case PdfPasswordRequired() || PdfWrongPassword() || PdfCryptoError():
      return Failure.auth(debugDetail: detail);
    case PdfCorrupted():
      return Failure.corruptFile(debugDetail: detail);
    case FileSystemException():
      return _failureForFileError(error, detail);
    case PdfIoError(:final FileSystemException cause):
      return _failureForFileError(cause, detail);
    default:
      break;
  }

  var text = error is PdfError ? error.message : detail;
  for (final path in paths) {
    if (path.isEmpty) continue;
    text = text.replaceAll(path, '');
    final name = path.split(Platform.pathSeparator).last;
    if (name.isNotEmpty) text = text.replaceAll(name, '');
  }
  final lowered = text.toLowerCase();

  if (lowered.contains('password') || lowered.contains('encrypt')) {
    return Failure.auth(debugDetail: detail);
  }
  if (lowered.contains('corrupt') || lowered.contains('parse')) {
    return Failure.corruptFile(debugDetail: detail);
  }

  return Failure.pdf(debugDetail: detail);
}

/// A file error is classified by its operating-system code and never by its
/// text, which is mostly the path of the file it happened to.
Failure _failureForFileError(FileSystemException error, String detail) =>
    error.osError?.errorCode == _noSpaceLeftOnDevice
    ? Failure.storageFull(debugDetail: detail)
    : Failure.pdf(debugDetail: detail);

/// `ENOSPC` on Android, iOS and the desktop hosts the tests run on.
const _noSpaceLeftOnDevice = 28;
