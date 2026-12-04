import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/storage/public_storage/in_memory_public_file_store.dart';
import 'package:doc_scanly/features/document_library/application/usecases/document_queries.dart';
import 'package:doc_scanly/features/document_library/domain/folder_move_rules.dart';
import 'package:doc_scanly/features/document_library/domain/move_destination.dart';
import 'package:doc_scanly/features/document_library/presentation/library_keys.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late InMemoryPublicFileStore store;
  late LoadMoveDestinations load;

  setUp(() {
    store = InMemoryPublicFileStore()
      ..folderPaths.addAll([
        'Tax',
        'Tax/2026',
        'archive',
        'Archive2',
        'Archive2/Tax',
        '.docscanly-trash',
        '.docscanly-trash/t1/payload',
      ]);
    load = LoadMoveDestinations(store);
  });

  MoveDestination at(List<MoveDestination> all, String path) =>
      all.singleWhere((destination) => destination.displayPath == path);

  group('forFolder', () {
    test('lists Root first, then visible folders in path order', () async {
      final result = (await load.forFolder(const ['Tax'])).valueOrNull!;

      expect(result.first.isRoot, isTrue);
      expect(result.map((d) => d.displayPath).skip(1), [
        'archive',
        'Archive2',
        'Archive2/Tax',
        'Tax',
        'Tax/2026',
      ]);
    });

    test(
      'disables itself, descendants, current parent and collisions',
      () async {
        final result = (await load.forFolder(const ['Tax'])).valueOrNull!;

        expect(result.first.refusal, FolderMoveRefusal.alreadyThere);
        expect(at(result, 'Tax').refusal, FolderMoveRefusal.intoItself);
        expect(at(result, 'Tax/2026').refusal, FolderMoveRefusal.intoItself);
        expect(at(result, 'Archive2').refusal, FolderMoveRefusal.nameTaken);
        expect(at(result, 'archive').isEligible, isTrue);
        expect(at(result, 'Archive2/Tax').isEligible, isTrue);
      },
    );

    test('reports a tree that cannot be read', () async {
      store.failures['listRecursive'] = const Failure.storage();

      expect(
        (await load.forFolder(const ['Tax'])).failureOrNull,
        isA<StorageFailure>(),
      );
    });
  });

  group('forDocuments', () {
    test('disables only the single shared current folder', () async {
      final result = (await load.forDocuments([
        const ['Tax'],
        const ['Tax'],
      ])).valueOrNull!;

      expect(at(result, 'Tax').refusal, FolderMoveRefusal.alreadyThere);
      expect(result.first.isEligible, isTrue);
      expect(at(result, 'Tax/2026').isEligible, isTrue);
    });

    test('a mixed selection may be gathered into any folder', () async {
      final result = (await load.forDocuments([
        const ['Tax'],
        const <String>[],
      ])).valueOrNull!;

      expect(result.every((destination) => destination.isEligible), isTrue);
    });
  });

  test('path tokens are unique and the root comes first', () async {
    final result = (await load.forFolder(const ['archive'])).valueOrNull!;
    final tokens = result.map((d) => d.pathToken).toList();

    expect(result.first.isRoot, isTrue);
    expect(tokens.toSet(), hasLength(tokens.length));
  });

  test('keys stay unique for a folder named root and names with __', () {
    const root = MoveDestination(folders: []);
    const named = MoveDestination(folders: ['root']);
    const joined = MoveDestination(folders: ['a__b']);
    const nested = MoveDestination(folders: ['a', 'b']);
    final keys = {
      LibraryKeys.moveDestinationRoot,
      for (final destination in [named, joined, nested])
        LibraryKeys.moveDestination(destination.pathToken),
    };

    expect(root.isRoot, isTrue);
    expect(keys, hasLength(4));
  });
}
