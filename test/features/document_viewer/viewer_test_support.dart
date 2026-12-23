/// Shared fakes for the viewer tests.
library;

import 'package:doc_scanly/core/contracts/contracts.dart';
import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/contracts/models/page.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/previews/fakes/fake_document_file_resolver.dart';
import 'package:doc_scanly/core/storage/key_value_store.dart';
import 'package:doc_scanly/core/storage/public_storage/document_file_resolver.dart';
import 'package:doc_scanly/features/document_viewer/application/usecases/viewer_usecases.dart';
import 'package:doc_scanly/features/document_viewer/infrastructure/repositories/pdfrx_renderer.dart';
import 'package:doc_scanly/features/document_viewer/presentation/cubit/viewer_cubit.dart';

/// The document every viewer test opens.
Document harnessDocument() => Document(
  id: const DocumentId('doc-1'),
  title: 'Invoice 2026',
  createdAt: DateTime.utc(2026, 3, 14),
  updatedAt: DateTime.utc(2026, 3, 14),
  pageCount: 3,
  sizeInBytes: 40960,
  libraryPath: LibraryPath.parse('doc-1.pdf'),
);

/// A secure store held in memory.
class InMemorySecureStore implements SecureStore {
  /// Creates a store whose operations fail with [failure] when set.
  InMemorySecureStore({this.failure});

  /// When set, every read fails with this.
  final Failure? failure;

  /// What has been written.
  final values = <String, String>{};

  @override
  Future<Result<String?>> read(String key) async {
    final configured = failure;
    if (configured != null) return Result<String?>.failure(configured);
    return Result<String?>.success(values[key]);
  }

  @override
  Future<Result<void>> write(String key, String value) async {
    values[key] = value;
    return const Result<void>.success(null);
  }

  @override
  Future<Result<void>> delete(String key) async {
    values.remove(key);
    return const Result<void>.success(null);
  }
}

/// A preference store held in memory.
///
/// Exists so a test can assert that *nothing* reached it — the password rule is
/// "secure storage only", and the only way to check that is to have somewhere
/// else to look.
class InMemoryPreferences implements PreferenceStore {
  /// What has been written.
  final values = <String, Object?>{};

  @override
  Future<Result<bool?>> readBool(String key) async =>
      Result<bool?>.success(values[key] as bool?);

  @override
  Future<Result<String?>> readString(String key) async =>
      Result<String?>.success(values[key] as String?);

  @override
  Future<Result<int?>> readInt(String key) async =>
      Result<int?>.success(values[key] as int?);

  @override
  // ignore: avoid_positional_boolean_parameters
  Future<Result<void>> writeBool(String key, bool value) async {
    values[key] = value;
    return const Result<void>.success(null);
  }

  @override
  Future<Result<void>> writeString(String key, String value) async {
    values[key] = value;
    return const Result<void>.success(null);
  }

  @override
  Future<Result<void>> writeInt(String key, int value) async {
    values[key] = value;
    return const Result<void>.success(null);
  }

  @override
  Future<Result<void>> remove(String key) async {
    values.remove(key);
    return const Result<void>.success(null);
  }
}

/// A document reader returning one fixed document.
class StubViewerDocuments implements DocumentReader {
  /// Creates a reader that finds the fixture unless [found] is false.
  StubViewerDocuments({bool found = true, this.failure})
    : document = found ? harnessDocument() : null;

  /// The current stored document, or null when it no longer exists.
  Document? document;

  /// A configured transient lookup failure.
  Failure? failure;

  @override
  Future<Result<Document>> findById(DocumentId id) async {
    final configured = failure;
    if (configured != null) return Result<Document>.failure(configured);
    final value = document;
    return value == null
        ? const Result<Document>.failure(Failure.notFound())
        : Result<Document>.success(value);
  }

  @override
  Future<Result<List<Document>>> query({
    DocumentFilter filter = DocumentFilter.all,
    DocumentSort sort = DocumentSort.modifiedDescending,
    FolderId? folderId,
    int? limit,
    int offset = 0,
  }) async => Result<List<Document>>.success([?document]);

  @override
  Future<Result<List<DocumentPage>>> pagesOf(DocumentId id) async =>
      const Result<List<DocumentPage>>.success([]);
}

/// A file resolver that records what was resolved and what was given back.
///
/// Stands in for Android, where resolving a document copies it into the cache
/// and the copy stays there until somebody releases it.
class RecordingDocumentFileResolver implements DocumentFileResolver {
  /// Every document resolved, by where it was stored at the time.
  final resolved = <String>[];

  /// Every document released, by where it was stored when it was resolved.
  final released = <String>[];

  /// When set, resolving waits for this, so a test can act while a document
  /// is still opening.
  Future<void>? gate;

  @override
  Future<Result<String>> pathFor(Document document) async {
    await gate;
    resolved.add(document.libraryPath.relative);
    return Result<String>.success('/cache/${document.libraryPath.relative}');
  }

  @override
  Future<Result<void>> release(Document document) async {
    released.add(document.libraryPath.relative);
    return const Result<void>.success(null);
  }
}

/// Builds viewer Cubits over in-memory collaborators.
class ViewerHarness {
  /// Creates a harness.
  ViewerHarness({
    FakePdfRenderer? renderer,
    bool documentFound = true,
    Failure? secretsFailure,
    this.favouriteFailure,
    this.files = const FakeDocumentFileResolver(),
  }) : renderer = renderer ?? FakePdfRenderer(),
       documents = StubViewerDocuments(found: documentFound),
       secrets = InMemorySecureStore(failure: secretsFailure);

  /// The renderer under the viewer.
  final FakePdfRenderer renderer;

  /// The document source.
  final StubViewerDocuments documents;

  /// The secure store passwords go to.
  final InMemorySecureStore secrets;

  /// A configured favourite persistence failure.
  Failure? favouriteFailure;

  /// Where a document's readable file comes from.
  final DocumentFileResolver files;

  /// The preference store nothing should ever reach.
  final preferences = InMemoryPreferences();

  /// The open use case over this harness.
  OpenDocumentForViewing get openUseCase =>
      OpenDocumentForViewing(documents, renderer, secrets, files);

  /// Opens [id] through the use case.
  Future<Result<ViewableDocument>> open(DocumentId id, {String? password}) =>
      openUseCase(id, password: password);

  /// Builds a Cubit over this harness.
  ViewerCubit cubit() => ViewerCubit(
    const DocumentId('doc-1'),
    openUseCase,
    RememberDocumentPassword(secrets),
    ForgetDocumentPassword(secrets),
    documents.findById,
    _toggleFavourite,
  );

  Future<Result<Document>> _toggleFavourite(DocumentId id) async {
    final failure = favouriteFailure;
    if (failure != null) return Result<Document>.failure(failure);
    final current = documents.document;
    if (current == null) {
      return const Result<Document>.failure(Failure.notFound());
    }
    final updated = current.copyWith(isFavourite: !current.isFavourite);
    documents.document = updated;
    return Result<Document>.success(updated);
  }
}
