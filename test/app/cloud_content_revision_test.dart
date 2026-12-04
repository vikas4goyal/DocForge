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

    test('leaves an unknown revision unknown when the size is unchanged', () {
      expect(
        cloudContentRevision(
          sampleDocument,
          sizeBytes: sampleDocument.sizeInBytes,
          modifiedAt: DateTime.utc(2030),
          now: now,
        ),
        isNull,
      );
    });
  });
}
