import 'dart:io';

import 'package:doc_scanly/core/contracts/models/ids.dart';
import 'package:doc_scanly/features/document_library/infrastructure/datasource/document_file_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('local_document_file_store');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('deleting a document also removes its rendered page images', () async {
    final store = LocalDocumentFileStore(root);
    const id = DocumentId('doc-1');
    const other = DocumentId('doc-2');
    final own = Directory('${root.path}/documents/${id.value}')
      ..createSync(recursive: true);
    File('${own.path}/document.pdf').writeAsStringSync('pdf');
    File('${root.path}/document-pages/${id.value}/1-2/viewing-1.png')
      ..createSync(recursive: true)
      ..writeAsStringSync('page');
    final kept =
        File('${root.path}/document-pages/${other.value}/1-2/viewing-1.png')
          ..createSync(recursive: true)
          ..writeAsStringSync('page');

    final result = await store.deleteDocument(id);

    expect(result.isSuccess, isTrue);
    expect(own.existsSync(), isFalse);
    expect(
      Directory('${root.path}/document-pages/${id.value}').existsSync(),
      isFalse,
    );
    expect(kept.existsSync(), isTrue);
  });

  test('deleting a document with nothing stored succeeds', () async {
    final result = await LocalDocumentFileStore(
      root,
    ).deleteDocument(const DocumentId('absent'));

    expect(result.isSuccess, isTrue);
  });
}
