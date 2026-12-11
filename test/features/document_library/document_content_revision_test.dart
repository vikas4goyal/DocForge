import 'package:doc_scanly/core/contracts/models/document.dart';
import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/core/contracts/models/library_path.dart';
import 'package:doc_scanly/features/document_library/infrastructure/models/isar_entities.dart';
import 'package:flutter_test/flutter_test.dart';

Document _document({DateTime? contentModifiedAt}) => Document(
  id: const DocumentId('doc-1'),
  title: 'Invoice',
  createdAt: DateTime.utc(2026, 1, 1, 9, 30, 15, 250),
  updatedAt: DateTime.utc(2026, 2),
  pageCount: 1,
  sizeInBytes: 2048,
  libraryPath: LibraryPath.parse('Invoice.pdf'),
  contentModifiedAt: contentModifiedAt,
);

void main() {
  group('Document.contentModifiedAt', () {
    test('round-trips null through the Isar entity', () {
      final restored = DocumentEntity.fromDomain(_document()).toDomain();

      expect(restored.contentModifiedAt, isNull);
    });

    test('round-trips a value through the Isar entity as UTC', () {
      final stamp = DateTime.utc(2026, 3, 4, 5, 6, 7);
      final restored = DocumentEntity.fromDomain(
        _document(contentModifiedAt: stamp),
      ).toDomain();

      expect(restored.contentModifiedAt, stamp);
      expect(restored.contentModifiedAt!.isUtc, isTrue);
    });

    test('round-trips through JSON', () {
      final stamp = DateTime.utc(2026, 3, 4, 5, 6, 7);
      final document = _document(contentModifiedAt: stamp);

      expect(Document.fromJson(document.toJson()), document);
      expect(Document.fromJson(_document().toJson()).contentModifiedAt, isNull);
    });

    test('contentStamp truncates to whole UTC seconds', () {
      final local = DateTime.utc(2026, 5, 6, 7, 8, 9, 999).toLocal();

      expect(Document.contentStamp(local), DateTime.utc(2026, 5, 6, 7, 8, 9));
      expect(Document.contentStamp(local).isUtc, isTrue);
    });

    test('contentRevisionInstant falls back to createdAt', () {
      expect(
        _document().contentRevisionInstant,
        DateTime.utc(2026, 1, 1, 9, 30, 15),
      );
      expect(
        _document(
          contentModifiedAt: DateTime.utc(2026, 4),
        ).contentRevisionInstant,
        DateTime.utc(2026, 4),
      );
    });
  });
}
