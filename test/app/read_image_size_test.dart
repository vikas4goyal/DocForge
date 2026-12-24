/// Tier 1 — reading an original's dimensions for the geometry.
///
/// The size has to be the one the render sees. The decoder turns an image
/// upright according to its EXIF orientation, so the dimensions reported here
/// must be the upright ones too: a crop composed against the stored, sideways
/// size would be composed against the wrong rectangle.
library;

import 'dart:io';

import 'package:doc_scanly/app/page_render_job.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('docscanly_size_');
  });

  tearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  String write(String name, List<int> bytes) =>
      (File('${directory.path}/$name')..writeAsBytesSync(bytes)).path;

  test('reports the pixel dimensions of an image', () async {
    final path = write(
      'plain.jpg',
      img.encodeJpg(img.Image(width: 40, height: 20)),
    );

    final size = (await readImageSize(path)).valueOrNull;

    expect(size, (width: 40, height: 20));
  });

  test('reports the upright dimensions of an image stored sideways', () async {
    // Orientation 6: stored landscape, shown portrait. This is what a phone
    // held upright writes.
    final sideways = img.Image(width: 40, height: 20)
      ..exif.imageIfd.orientation = 6;
    final path = write('sideways.jpg', img.encodeJpg(sideways));

    final size = (await readImageSize(path)).valueOrNull;

    // Exactly what the render's own decode produces, which is the point.
    final decoded = img.decodeImage(File(path).readAsBytesSync())!;
    expect(size, (width: decoded.width, height: decoded.height));
    expect(size, (width: 20, height: 40));
  });

  test('bytes that are not an image are a corrupt file', () async {
    final path = write(
      'broken.jpg',
      'not an image, only text that happens to have its extension'.codeUnits,
    );

    final result = await readImageSize(path);

    expect(result.failureOrNull, isA<CorruptFileFailure>());
  });

  test('a missing file is a storage failure, not a crash', () async {
    final result = await readImageSize('${directory.path}/absent.jpg');

    expect(result.failureOrNull, isA<StorageFailure>());
  });

  test('the isolate body agrees with the public reader', () {
    final path = write(
      'plain.jpg',
      img.encodeJpg(img.Image(width: 12, height: 34)),
    );

    expect(decodeImageSize(path), (width: 12, height: 34));
  });
}
