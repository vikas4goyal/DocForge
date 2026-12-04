import 'package:doc_scanly/app/cloud_library_reconciler.dart';
import 'package:doc_scanly/core/previews/fixtures/fixtures.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final recorded = DateTime.utc(2026, 6, 1, 12);
  final now = DateTime.utc(2026, 7);
  final existing = sampleDocument.copyWith(contentModifiedAt: recorded);

  group('cloudContentRevision', () {
    test('advances when the size changed', () {
      expect(
        cloudContentRevision(
          existing,
          sizeBytes: existing.sizeInBytes + 1,
          modifiedAt: DateTime.utc(2026, 6, 2),
          now: now,
        ),
        DateTime.utc(2026, 6, 2),
      );
    });

    test('keeps the revision for an mtime within tolerance of an app save', () {
      expect(
        cloudContentRevision(
          existing,
          sizeBytes: existing.sizeInBytes,
          modifiedAt: recorded.add(const Duration(milliseconds: 1500)),
          now: now,
        ),
        recorded,
      );
      expect(
        cloudContentRevision(
          existing,
          sizeBytes: existing.sizeInBytes,
          modifiedAt: recorded.subtract(const Duration(seconds: 1)),
          now: now,
        ),
        recorded,
      );
    });

    test('advances for a same-size edit clearly after the revision', () {
      expect(
        cloudContentRevision(
          existing,
          sizeBytes: existing.sizeInBytes,
          modifiedAt: recorded.add(const Duration(minutes: 5)),
          now: now,
        ),
        recorded.add(const Duration(minutes: 5)),
      );
    });

    test('leaves an unknown revision unknown while the mtime matches '
        'its first scan', () {
      expect(
        cloudContentRevision(
          sampleDocument,
          sizeBytes: sampleDocument.sizeInBytes,
          modifiedAt: sampleDocument.createdAt.add(const Duration(seconds: 1)),
          now: now,
        ),
        isNull,
      );
    });

    test('advances an unknown revision for a same-size edit clearly after '
        'creation', () {
      final edited = DateTime.utc(2030);
      final revision = cloudContentRevision(
        sampleDocument,
        sizeBytes: sampleDocument.sizeInBytes,
        modifiedAt: edited,
        now: now,
      );

      expect(revision, edited);
      expect(
        sampleDocument
            .copyWith(contentModifiedAt: revision)
            .contentRevisionInstant,
        isNot(sampleDocument.contentRevisionInstant),
      );
    });
  });

  group('revisedContentStamp', () {
    final revision = DateTime.utc(2026, 7, 26, 10, 30, 5);
    final document = sampleDocument.copyWith(contentModifiedAt: revision);

    test('stamps the clock when it is past the current revision', () {
      expect(
        document.revisedContentStamp(revision.add(const Duration(minutes: 1))),
        revision.add(const Duration(minutes: 1)),
      );
    });

    test('moves a same-second edit to the next second', () {
      final sameSecond = revision.add(const Duration(milliseconds: 700));

      expect(
        document.revisedContentStamp(sameSecond),
        revision.add(const Duration(seconds: 1)),
      );
    });

    test('never goes backwards when the clock is behind the revision', () {
      expect(
        document.revisedContentStamp(
          revision.subtract(const Duration(hours: 1)),
        ),
        revision.add(const Duration(seconds: 1)),
      );
    });
  });
}
