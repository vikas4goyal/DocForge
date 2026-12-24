/// Tests for the plain-Dart parts of the engine adapter.
///
/// The engine itself does not load in the host test VM, but what surrounds it
/// does: the mapping from what it throws to the failure the user is shown, and
/// the re-encoding of a rendered page. The mapping is pinned because a wrong
/// answer is costly in one direction: "that password did not work" sends the
/// user to retype a password for a file that never needed one.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/features/pdf_editing/infrastructure/repositories/pdf_manipulator_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf_manipulator/pdf_manipulator.dart';

void main() {
  group('jpegFromPageRender', () {
    test('turns a rendered page into a JPEG of the same size', () async {
      final render = img.encodePng(img.Image(width: 40, height: 60));

      final jpeg = await jpegFromPageRender(render, quality: 80);

      final decoded = img.decodeJpg(jpeg)!;
      expect(decoded.width, 40);
      expect(decoded.height, 60);
    });

    test('refuses bytes that are not an image', () async {
      await expectLater(
        jpegFromPageRender(Uint8List(64), quality: 80),
        throwsFormatException,
      );
    });
  });

  group('typed engine errors', () {
    test('a missing or wrong password is an authentication failure', () {
      expect(
        failureForPdfEngineError(const PdfPasswordRequired()),
        isA<AuthFailure>(),
      );
      expect(
        failureForPdfEngineError(const PdfWrongPassword()),
        isA<AuthFailure>(),
      );
    });

    test('a corrupted file is reported as corrupt', () {
      expect(
        failureForPdfEngineError(const PdfCorrupted('bad xref table')),
        isA<CorruptFileFailure>(),
      );
    });
  });

  group('file errors', () {
    test('a full disk is reported as storage full', () {
      const error = FileSystemException(
        'write failed',
        '/work/out.pdf',
        OSError('No space left on device', 28),
      );

      expect(failureForPdfEngineError(error), isA<StorageFullFailure>());
    });

    test('a full disk reported through the engine is storage full too', () {
      const error = PdfIoError(
        'could not write',
        cause: FileSystemException(
          'write failed',
          '/work/out.pdf',
          OSError('No space left on device', 28),
        ),
      );

      expect(failureForPdfEngineError(error), isA<StorageFullFailure>());
    });

    test('is never read as a password problem because of its path', () {
      // The path is most of a file error's text, and a document may be called
      // anything.
      const error = FileSystemException(
        'Cannot open file',
        '/library/Password list (encrypted).pdf',
        OSError('Permission denied', 13),
      );

      expect(failureForPdfEngineError(error), isA<PdfFailure>());
    });

    test('a full disk wins over a path that mentions a password', () {
      const error = FileSystemException(
        'write failed',
        '/library/Passwords.pdf',
        OSError('No space left on device', 28),
      );

      expect(failureForPdfEngineError(error), isA<StorageFullFailure>());
    });
  });

  group('engine messages', () {
    test('a message about the password is an authentication failure', () {
      expect(
        failureForPdfEngineError(
          const PdfEngineError('PDF is password-protected'),
        ),
        isA<AuthFailure>(),
      );
      expect(
        failureForPdfEngineError(const PdfEngineError('Incorrect Password')),
        isA<AuthFailure>(),
      );
    });

    test('a message about parsing is a corrupt file', () {
      expect(
        failureForPdfEngineError(
          const PdfEngineError('failed to parse object 12'),
        ),
        isA<CorruptFileFailure>(),
      );
    });

    test('a file name in the message does not decide the failure', () {
      const path = '/cache/materialised/Encrypted passwords.pdf';

      final failure = failureForPdfEngineError(
        const PdfEngineError('render failed for $path: out of memory'),
        paths: const [path],
      );

      expect(failure, isA<PdfFailure>());
    });

    test('a file name alone, without its folder, is ignored as well', () {
      final failure = failureForPdfEngineError(
        const PdfEngineError('cannot read "Corrupt scans.pdf": timed out'),
        paths: const ['/library/Corrupt scans.pdf'],
      );

      expect(failure, isA<PdfFailure>());
    });

    test('the real cause still counts when the path is named too', () {
      const path = '/library/Holiday.pdf';

      final failure = failureForPdfEngineError(
        const PdfEngineError('$path: incorrect password'),
        paths: const [path],
      );

      expect(failure, isA<AuthFailure>());
    });

    test('anything else is a general PDF failure', () {
      expect(
        failureForPdfEngineError(const PdfEngineError('page tree too deep')),
        isA<PdfFailure>(),
      );
      expect(
        failureForPdfEngineError(StateError('disposed')),
        isA<PdfFailure>(),
      );
    });
  });
}
