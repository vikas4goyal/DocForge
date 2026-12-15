import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/failures/result.dart';
import 'package:doc_scanly/core/storage/public_storage/create_under_free_name.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/core/storage/public_storage/public_file_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reports the first [refusals] names as taken, without listing them.
class _RefusingStore extends InMemoryPublicFileStore {
  _RefusingStore(this.refusals);

  int refusals;

  @override
  Future<Result<CreatedFile>> createFile(
    LibraryPath path,
    String sourcePath,
  ) async {
    if (refusals == 0) return super.createFile(path, sourcePath);
    refusals--;
    return const Result<CreatedFile>.failure(
      Failure.validation(issue: ValidationIssue.duplicateDocumentName),
    );
  }
}

void main() {
  Future<Result<CreatedFile>> create(PublicFileStore store) =>
      createUnderFreeName(
        store,
        title: 'Scan',
        folders: const [],
        sourcePath: '/staged.pdf',
      );

  test('uses the title when nothing has it', () async {
    final result = await create(InMemoryPublicFileStore());

    expect(result.valueOrNull!.path.relative, 'Scan.pdf');
  });

  test('moves on from every name refused at the write', () async {
    final store = _RefusingStore(2)..files['Scan.pdf'] = 'listed';

    final result = await create(store);

    expect(result.valueOrNull!.path.relative, 'Scan (4).pdf');
    expect(store.files['Scan.pdf'], 'listed');
  });

  test('a folder with the name is stepped around', () async {
    final store = InMemoryPublicFileStore()..folderPaths.add('Scan.pdf');

    final result = await create(store);

    expect(result.valueOrNull!.path.relative, 'Scan (2).pdf');
  });

  test('gives up when every name is refused', () async {
    final result = await create(_RefusingStore(1000));

    expect(result.failureOrNull, isA<ValidationFailure>());
  });

  test('any other failure is reported at once', () async {
    final store = InMemoryPublicFileStore()
      ..failures['writeFile'] = const Failure.storageFull();

    final result = await create(store);

    expect(result.failureOrNull, isA<StorageFullFailure>());
    expect(store.files, isEmpty);
  });

  test('an unreadable folder is reported, not written into', () async {
    final store = InMemoryPublicFileStore()
      ..failures['list'] = const Failure.storage();

    final result = await create(store);

    expect(result.failureOrNull, isA<StorageFailure>());
    expect(store.files, isEmpty);
  });
}
