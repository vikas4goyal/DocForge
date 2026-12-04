import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/features/document_library/domain/folder_move_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isAtOrBelow', () {
    test('matches itself and descendants by whole segment', () {
      expect(FolderMoveRules.isAtOrBelow(['Tax'], ['Tax']), isTrue);
      expect(FolderMoveRules.isAtOrBelow(['Tax', '2026'], ['Tax']), isTrue);
      expect(FolderMoveRules.isAtOrBelow(['Taxes'], ['Tax']), isFalse);
      expect(FolderMoveRules.isAtOrBelow(['Tax'], ['Tax', '2026']), isFalse);
      expect(FolderMoveRules.isAtOrBelow(['Other'], const []), isTrue);
    });
  });

  group('isCurrentParent', () {
    test('only the immediate parent', () {
      expect(FolderMoveRules.isCurrentParent(['A', 'B'], ['A']), isTrue);
      expect(FolderMoveRules.isCurrentParent(['A'], const []), isTrue);
      expect(FolderMoveRules.isCurrentParent(['A', 'B'], const []), isFalse);
      expect(FolderMoveRules.isCurrentParent(['A', 'B'], ['C']), isFalse);
      expect(FolderMoveRules.isCurrentParent(const [], const []), isFalse);
    });
  });

  group('collides', () {
    test('ignores case', () {
      expect(FolderMoveRules.collides('Tax', ['tax', 'Other']), isTrue);
      expect(FolderMoveRules.collides('Tax', ['Taxes']), isFalse);
      expect(FolderMoveRules.collides('Tax', const []), isFalse);
    });
  });

  group('check', () {
    test('refuses the root', () {
      expect(FolderMoveRules.check(const [], ['A']), FolderMoveRefusal.root);
    });

    test('refuses itself and its descendants', () {
      expect(
        FolderMoveRules.check(['Tax'], ['Tax']),
        FolderMoveRefusal.intoItself,
      );
      expect(
        FolderMoveRules.check(['Tax'], ['Tax', '2026', 'Q1']),
        FolderMoveRefusal.intoItself,
      );
    });

    test('refuses the current parent', () {
      expect(
        FolderMoveRules.check(['Archive', 'Tax'], ['Archive']),
        FolderMoveRefusal.alreadyThere,
      );
    });

    test('refuses a name taken at the destination', () {
      expect(
        FolderMoveRules.check(
          ['Tax'],
          ['Archive'],
          destinationFolderNames: ['TAX'],
        ),
        FolderMoveRefusal.nameTaken,
      );
    });

    test('allows a sibling, a root move and a prefix-sharing folder', () {
      expect(FolderMoveRules.check(['Tax'], ['Archive']), isNull);
      expect(FolderMoveRules.check(['Archive', 'Tax'], const []), isNull);
      expect(
        FolderMoveRules.check(
          ['Tax'],
          ['Taxes'],
          destinationFolderNames: ['Other'],
        ),
        isNull,
      );
    });

    test('maps each refusal to a typed validation issue', () {
      expect(FolderMoveRefusal.root.issue, ValidationIssue.illegalName);
      expect(
        FolderMoveRefusal.intoItself.issue,
        ValidationIssue.folderMoveIntoItself,
      );
      expect(
        FolderMoveRefusal.alreadyThere.issue,
        ValidationIssue.alreadyAtDestination,
      );
      expect(
        FolderMoveRefusal.nameTaken.issue,
        ValidationIssue.duplicateFolderName,
      );
    });
  });
}
