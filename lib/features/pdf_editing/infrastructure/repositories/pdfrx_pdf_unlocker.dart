/// Writes an unprotected copy of a protected PDF, using PDFium.
library;

import 'dart:io';

import 'package:pdfrx/pdfrx.dart';

/// Writes the PDF at a source path to a destination path with its protection
/// taken off.
typedef PdfUnlocker =
    Future<void> Function(
      String sourcePath,
      String destinationPath,
      String password,
    );

/// Unlocks [sourcePath] into [destinationPath] with PDFium, the engine the
/// viewer already uses.
///
/// The editing engine cannot do this itself. Asked to save a document it had
/// opened with a password, it copied each page's data across still encrypted,
/// into a file that no longer said how to decrypt it — so the result opened,
/// had the right number of pages, and showed nothing on any of them. PDFium
/// decrypts properly, and the editing engine is then given a file that was
/// never protected, which it handles correctly.
///
/// Throws when the password is wrong or the file cannot be read.
Future<void> unlockPdfWithPdfium(
  String sourcePath,
  String destinationPath,
  String password,
) async {
  // Offered once. The provider is asked again after every wrong answer, so
  // handing back the same password each time would never end.
  var offered = false;
  final document = await PdfDocument.openFile(
    sourcePath,
    passwordProvider: () async {
      if (offered) return null;
      offered = true;
      return password;
    },
    firstAttemptByEmptyPassword: false,
  );
  try {
    final bytes = await document.encodePdf(removeSecurity: true);
    await File(destinationPath).writeAsBytes(bytes, flush: true);
  } finally {
    await document.dispose();
  }
}
