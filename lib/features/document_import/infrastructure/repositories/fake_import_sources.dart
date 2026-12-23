/// Substitutes for the import seams.
///
/// Ship in `lib/` rather than in `test/` because previews need them too, and a
/// preview that reached the real photo picker would open one while the
/// developer was looking at a widget.
library;

import 'dart:async';

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/features/document_import/domain/repositories/import_repository.dart';

/// A [GalleryPicker] answering with a fixed selection.
class FakeGalleryPicker implements GalleryPicker {
  /// Creates a picker returning [paths], or failing with [failure].
  ///
  /// An empty [paths] stands for the user cancelling the picker.
  FakeGalleryPicker({this.paths = const [], this.failure});

  /// The paths the user "selected", in selection order.
  final List<String> paths;

  /// When set, every call fails with this.
  final Failure? failure;

  /// How many times the picker was opened.
  int openCount = 0;

  @override
  Future<Result<List<String>>> pickImages() async {
    openCount++;

    final configured = failure;
    return configured == null
        ? Result<List<String>>.success(paths)
        : Result<List<String>>.failure(configured);
  }
}

/// A [FileBrowser] answering with a fixed selection.
class FakeFileBrowser implements FileBrowser {
  /// Creates a browser returning [paths], or failing with [failure].
  FakeFileBrowser({this.paths = const [], this.failure});

  /// The paths the user "selected", in selection order.
  final List<String> paths;

  /// When set, every call fails with this.
  final Failure? failure;

  /// How many times the browser was opened.
  int openCount = 0;

  @override
  Future<Result<List<String>>> pickFiles() async {
    openCount++;

    final configured = failure;
    return configured == null
        ? Result<List<String>>.success(paths)
        : Result<List<String>>.failure(configured);
  }
}

/// A [SharedContentSource] driven by the test.
///
/// Also a [SharedContentInbox], so a test can say what the sender called a
/// file and see which files were given back.
class FakeSharedContentSource implements SharedContentInbox {
  /// Creates a source whose cold-launch payload is [pendingPaths].
  ///
  /// [mimeTypes] is what the "sender" said each path is, keyed by path.
  FakeSharedContentSource({
    this.pendingPaths = const [],
    this.mimeTypes = const {},
  });

  /// What was waiting when the application launched.
  final List<String> pendingPaths;

  /// What each shared path was declared to be.
  final Map<String, String> mimeTypes;

  /// Every path given back, in order.
  final List<String> released = [];

  final _controller = StreamController<List<String>>.broadcast();

  /// Whether the source has been disposed.
  bool isDisposed = false;

  /// Delivers [paths] as if another application had just shared them.
  void emit(List<String> paths) => _controller.add(paths);

  @override
  Future<Result<List<String>>> pending() async =>
      Result<List<String>>.success(pendingPaths);

  @override
  Stream<List<String>> get incoming => _controller.stream;

  @override
  String? mimeTypeOf(String path) => mimeTypes[path];

  @override
  Future<void> release(String path) async => released.add(path);

  @override
  Future<void> dispose() async {
    isDisposed = true;
    await _controller.close();
  }
}

/// An [ImportedPdfInspector] answering with a fixed page count.
class FakePdfInspector implements ImportedPdfInspector {
  /// Creates an inspector reporting [pageCount].
  ///
  /// When [requiresPassword] is true a call without a password fails with an
  /// authentication failure, which is how the protected-PDF path is exercised
  /// without a real encrypted file. [password] narrows that to the one
  /// password that opens it; left null, any password does.
  ///
  /// [isProtectedFile] and [failureFor] decide per file instead, for a batch
  /// in which only some of the PDFs are protected or damaged. Both are given
  /// the path being inspected, which is the staged copy and not the original.
  FakePdfInspector({
    this.pageCount = 1,
    this.requiresPassword = false,
    this.password,
    this.isProtectedFile,
    this.failure,
    this.failureFor,
  });

  /// What a successful inspection reports.
  final int pageCount;

  /// Whether a password is needed before the file can be read.
  final bool requiresPassword;

  /// The only password that opens a protected file, when one is set.
  final String? password;

  /// Says whether the file at a path is protected, overriding
  /// [requiresPassword].
  final bool Function(String filePath)? isProtectedFile;

  /// When set, every call fails with this.
  final Failure? failure;

  /// Says why the file at a path cannot be read, or null when it can.
  final Failure? Function(String filePath)? failureFor;

  /// Every path inspected, in order.
  final List<String> inspected = [];

  /// The password offered with each inspection, in order.
  final List<String?> offered = [];

  @override
  Future<Result<InspectedPdf>> inspect(
    String filePath, {
    String? password,
  }) async {
    inspected.add(filePath);
    offered.add(password);

    final configured = failure ?? failureFor?.call(filePath);
    if (configured != null) return Result<InspectedPdf>.failure(configured);

    final isProtected = isProtectedFile?.call(filePath) ?? requiresPassword;
    final expected = this.password;
    final opens =
        !isProtected ||
        (password != null && (expected == null || password == expected));

    if (!opens) return const Result<InspectedPdf>.failure(Failure.auth());

    return Result<InspectedPdf>.success(
      InspectedPdf(pageCount: pageCount, isProtected: isProtected),
    );
  }
}
