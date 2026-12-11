import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late InMemoryPublicFileStore store;

  setUp(() {
    store = InMemoryPublicFileStore()
      ..folderPaths.addAll(['Tax', 'Tax/2026', 'Taxes', 'Archive'])
      ..files['Tax/2026/Receipt.pdf'] = 'a'
      ..files['Taxes/Other.pdf'] = 'b';
  });

  test('moves the folder subtree and nothing that merely shares a prefix', () {
    return store.moveFolder(const ['Tax'], const ['Archive']).then((result) {
      expect(result.isSuccess, isTrue);
      expect(
        store.folderPaths,
        containsAll(['Archive/Tax', 'Archive/Tax/2026']),
      );
      expect(store.files.keys, contains('Archive/Tax/2026/Receipt.pdf'));
      expect(store.folderPaths, isNot(contains('Tax')));
      // "Taxes" starts with "Tax" but is a different folder.
      expect(store.files.keys, contains('Taxes/Other.pdf'));
      expect(store.folderPaths, contains('Taxes'));
    });
  });

  test('creates missing destination ancestors', () async {
    await store.moveFolder(const ['Tax'], const ['New', 'Deep']);

    expect(store.folderPaths, containsAll(['New', 'New/Deep', 'New/Deep/Tax']));
  });

  test('refuses an occupied destination', () async {
    store.folderPaths.add('Archive/Tax');

    final result = await store.moveFolder(const ['Tax'], const ['Archive']);

    expect(result.failureOrNull, isA<ValidationFailure>());
    expect(store.files.keys, contains('Tax/2026/Receipt.pdf'));
  });

  test('refuses the root and a missing source', () async {
    expect(
      (await store.moveFolder(const [], const [])).failureOrNull,
      isA<ValidationFailure>(),
    );
    expect(
      (await store.moveFolder(const ['Absent'], const [])).failureOrNull,
      isA<NotFoundFailure>(),
    );
  });

  test('injects a pending failure', () async {
    store.failures['moveFolder'] = const Failure.storage();

    final result = await store.moveFolder(const ['Tax'], const ['Archive']);

    expect(result.failureOrNull, isA<StorageFailure>());
    expect(store.folderPaths, contains('Tax'));
  });
}
