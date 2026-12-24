// Guards the native PDF engine's runtime contract.
//
// On iOS the engine binary is produced by relinking upstream's published
// static archive into a dylib — see third_party/pdf_manipulator/LOCAL_PATCH.md.
// A linkable binary is not necessarily a working one, so this asserts the
// engine actually loads and answers, rather than merely building.
//
// The engine cannot load in the host test VM (see PdfManipulatorEditor's
// library comment), so this has to run on an iOS device or simulator:
//
//   flutter test integration_test/pdf_engine_smoke_test.dart -d <device-id>
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:doc_scanly/core/contracts/models/pdf_quality.dart';
import 'package:doc_scanly/core/failures/failure.dart';
import 'package:doc_scanly/core/isolates/cancellation.dart';
import 'package:doc_scanly/core/jobs/pdf_jobs.dart';
import 'package:doc_scanly/core/time/clock.dart';
import 'package:doc_scanly/features/pdf_editing/domain/compression_candidate.dart';
import 'package:doc_scanly/features/pdf_editing/infrastructure/repositories/bounded_compression_candidate_repository.dart';
import 'package:doc_scanly/features/pdf_editing/infrastructure/repositories/pdf_manipulator_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_manipulator/io.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';

/// Builds a valid single-page PDF, computing the xref offsets rather than
/// hard-coding them — a hand-written table would be wrong the moment any
/// object body changed, and we would be testing the parser's error recovery
/// instead of the engine.
Uint8List minimalPdf() {
  const objects = <String>[
    '<</Type/Catalog/Pages 2 0 R>>',
    '<</Type/Pages/Kids[3 0 R]/Count 1>>',
    '<</Type/Page/MediaBox[0 0 612 792]/Parent 2 0 R>>',
  ];

  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(buffer.length);
    buffer.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }

  final xrefStart = buffer.length;
  buffer
    ..write('xref\n0 ${objects.length + 1}\n')
    ..write('0000000000 65535 f \n');
  for (final offset in offsets) {
    buffer.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write(
    'trailer\n<</Size ${objects.length + 1}/Root 1 0 R>>\n'
    'startxref\n$xrefStart\n%%EOF\n',
  );

  return Uint8List.fromList(buffer.toString().codeUnits);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('engine loads and initializes', () async {
    final pdf = Pdf();
    addTearDown(pdf.dispose);

    // Resolves the dylib and starts the engine worker. If the relinked
    // binary were malformed, it would fail here.
    final mode = await pdf.ensureInitialized();
    // ignore: avoid_print
    print('PDF ENGINE IO MODE: $mode');
    expect(mode, isNotNull);
  });

  test('engine parses a real PDF through FFI', () async {
    final pdf = Pdf();
    addTearDown(pdf.dispose);

    final file = File('${Directory.systemTemp.path}/relink_probe.pdf')
      ..writeAsBytesSync(minimalPdf());
    addTearDown(() {
      if (file.existsSync()) file.deleteSync();
    });

    final document = await pdf.open(FileSource(file));
    addTearDown(document.dispose);

    // ignore: avoid_print
    print('PDF PAGE COUNT: ${document.pageCount}');
    expect(document.pageCount, 1);
  });

  test(
    'protected PDF compression and password removal preserve content',
    () async {
      final source = File('${Directory.systemTemp.path}/password_source.pdf');
      final protected = File(
        '${Directory.systemTemp.path}/password_protected.pdf',
      );
      final unprotected = File(
        '${Directory.systemTemp.path}/password_unprotected.pdf',
      );
      final extracted = File(
        '${Directory.systemTemp.path}/password_extracted.pdf',
      );
      final compressed = File(
        '${Directory.systemTemp.path}/password_compressed.pdf',
      );
      final candidateDirectory = Directory.systemTemp.createTempSync(
        'protected_compression',
      );
      addTearDown(() {
        for (final file in <File>[
          source,
          protected,
          unprotected,
          extracted,
          compressed,
        ]) {
          if (file.existsSync()) file.deleteSync();
        }
        if (candidateDirectory.existsSync()) {
          candidateDirectory.deleteSync(recursive: true);
        }
      });

      final generated = pw.Document()
        ..addPage(
          pw.Page(
            pageFormat: pdf.PdfPageFormat.a4,
            build: (_) => pw.Center(
              child: pw.Container(
                width: 240,
                height: 240,
                color: pdf.PdfColors.black,
              ),
            ),
          ),
        )
        ..addPage(
          pw.Page(
            pageFormat: pdf.PdfPageFormat.a4,
            build: (_) => pw.Center(
              child: pw.Container(
                width: 180,
                height: 180,
                color: pdf.PdfColors.grey,
              ),
            ),
          ),
        );
      source.writeAsBytesSync(await generated.save());

      final editor = PdfManipulatorEditor();
      addTearDown(editor.dispose);
      expect(
        (await editor.protect(
          source.path,
          protected.path,
          password: 'hunter2',
        )).isSuccess,
        isTrue,
      );
      expect(
        (await editor.writePages(
          protected.path,
          extracted.path,
          const <int>[0],
          password: 'hunter2',
          preserveProtection: false,
        )).isSuccess,
        isTrue,
      );
      expect(
        (await editor.pageCountOf(extracted.path)).valueOrNull,
        1,
        reason: 'the compression intermediate must not require authentication',
      );
      expect(
        (await editor.compress(
          extracted.path,
          compressed.path,
          imageQuality: 80,
          dimensionScalePercent: 80,
        )).isSuccess,
        isTrue,
        reason: 'a protected source page must compress without an auth failure',
      );
      final candidateRepository = BoundedCompressionCandidateRepository(
        workingDirectory: candidateDirectory,
        ids: SequentialIdGenerator(prefix: 'native-compression'),
        editor: editor,
      );
      final candidateResult = await candidateRepository.buildCandidate(
        CompressionCandidateRequest(
          sourcePath: protected.path,
          pageCount: 2,
          qualityPlan: PageQualityPlan(
            documentQuality: PdfQualityPercent(value: 80),
            pageOverrides: <String, PdfQualityPercent>{
              '1': PdfQualityPercent(value: 100),
            },
          ),
          fingerprint: const PdfCandidateFingerprint(
            sourceIdentity: 'native-protected-source',
            configurationIdentity: 'mixed-quality',
            orderedPageQualities: <int>[80, 100],
            isProtected: true,
          ),
          password: 'hunter2',
        ),
        token: CancellationToken(),
        onProgress: (_) {},
      );
      expect(
        candidateResult.isSuccess,
        isTrue,
        reason:
            'the complete protected compression workflow failed: '
            '${candidateResult.failureOrNull}',
      );
      expect(
        (await editor.pageCountOf(
          candidateResult.valueOrNull!.handle,
          password: 'hunter2',
        )).valueOrNull,
        2,
      );
      expect(
        (await editor.removePassword(
          protected.path,
          unprotected.path,
          currentPassword: 'hunter2',
        )).isSuccess,
        isTrue,
      );

      final engine = Pdf();
      addTearDown(engine.dispose);
      final document = await engine.open(FileSource(unprotected));
      addTearDown(document.dispose);
      final rendered = await document
          .render(
            pages: const PdfPages.single(0),
            size: const PdfRenderSize.thumbnail(512),
          )
          .first;
      final image = img.decodeImage(rendered.data);
      expect(image, isNotNull);
      final pixels = image!.getRange(0, 0, image.width, image.height);
      var hasDarkPixel = false;
      while (pixels.moveNext()) {
        final pixel = pixels.current;
        if (pixel.r < 32 && pixel.g < 32 && pixel.b < 32) {
          hasDarkPixel = true;
          break;
        }
      }
      expect(
        hasDarkPixel,
        isTrue,
        reason: 'the decrypted page must not render as all white',
      );
    },
  );

  // Edits made to a protected document have to keep what was on its pages.
  // A watermarked copy once came out with the password and the watermark but
  // none of the original page, and nothing on a host machine could notice:
  // the engine only runs on a device.
  group('edits to a protected PDF keep its pages', () {
    late Directory directory;
    late File protected;
    late PdfManipulatorEditor editor;
    late Pdf engine;

    setUp(() async {
      directory = Directory.systemTemp.createTempSync('protected_edits');
      final source = File('${directory.path}/source.pdf');
      protected = File('${directory.path}/protected.pdf');
      final generated = pw.Document()
        ..addPage(
          pw.Page(
            pageFormat: pdf.PdfPageFormat.a4,
            build: (_) => pw.Center(
              child: pw.Container(
                width: 240,
                height: 240,
                color: pdf.PdfColors.black,
              ),
            ),
          ),
        );
      source.writeAsBytesSync(await generated.save());
      editor = PdfManipulatorEditor();
      engine = Pdf();
      expect(
        (await editor.protect(
          source.path,
          protected.path,
          password: 'hunter2',
        )).isSuccess,
        isTrue,
      );
    });

    tearDown(() async {
      await editor.dispose();
      await engine.dispose();
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    });

    /// Whether the first page of [file] still shows the black square.
    Future<bool> showsTheSquare(File file, {String? password}) async {
      final document = await engine.open(FileSource(file), password: password);
      try {
        final rendered = await document
            .render(
              pages: const PdfPages.single(0),
              size: const PdfRenderSize.thumbnail(512),
            )
            .first;
        final image = img.decodeImage(rendered.data)!;
        final pixels = image.getRange(0, 0, image.width, image.height);
        while (pixels.moveNext()) {
          final pixel = pixels.current;
          if (pixel.r < 32 && pixel.g < 32 && pixel.b < 32) return true;
        }
        return false;
      } finally {
        await document.dispose();
      }
    }

    test('the protected source shows its page', () async {
      expect(await showsTheSquare(protected, password: 'hunter2'), isTrue);
    });

    test('a watermark keeps the page and the password', () async {
      final watermarked = File('${directory.path}/watermarked.pdf');

      final result = await editor.watermark(
        protected.path,
        watermarked.path,
        text: 'DRAFT',
        password: 'hunter2',
      );

      expect(result.isSuccess, isTrue, reason: '${result.failureOrNull}');
      expect(
        (await editor.pageCountOf(watermarked.path)).isSuccess,
        isFalse,
        reason: 'the copy must still need the password',
      );
      expect(await showsTheSquare(watermarked, password: 'hunter2'), isTrue);
      // Nothing readable is left beside the copy.
      expect(
        directory.listSync().map((entry) => entry.uri.pathSegments.last),
        unorderedEquals(['source.pdf', 'protected.pdf', 'watermarked.pdf']),
      );
    });

    test('a rotation keeps the page and the password', () async {
      final rotated = File('${directory.path}/rotated.pdf');

      final result = await editor.rotatePage(
        protected.path,
        rotated.path,
        page: 0,
        degrees: 90,
        password: 'hunter2',
      );

      expect(result.isSuccess, isTrue, reason: '${result.failureOrNull}');
      expect(await showsTheSquare(rotated, password: 'hunter2'), isTrue);
    });

    test('compressing keeps the page and the password', () async {
      final compressed = File('${directory.path}/compressed.pdf');

      final result = await editor.compress(
        protected.path,
        compressed.path,
        password: 'hunter2',
      );

      expect(result.isSuccess, isTrue, reason: '${result.failureOrNull}');
      expect(
        (await editor.pageCountOf(compressed.path)).isSuccess,
        isFalse,
        reason: 'the compressed file must still need the password',
      );
      expect(await showsTheSquare(compressed, password: 'hunter2'), isTrue);
    });

    test('removing the password keeps the page as it was', () async {
      final unlocked = File('${directory.path}/unlocked.pdf');

      final result = await editor.removePassword(
        protected.path,
        unlocked.path,
        currentPassword: 'hunter2',
      );

      expect(result.isSuccess, isTrue, reason: '${result.failureOrNull}');
      expect((await editor.pageCountOf(unlocked.path)).valueOrNull, 1);
      expect(await showsTheSquare(unlocked), isTrue);
    });

    test(
      'a wrong password is an authentication failure and writes nothing',
      () async {
        final unlocked = File('${directory.path}/unlocked.pdf');

        final result = await editor.removePassword(
          protected.path,
          unlocked.path,
          currentPassword: 'not-the-password',
        );

        expect(result.failureOrNull, isA<AuthFailure>());
        expect(unlocked.existsSync(), isFalse);
      },
    );

    test(
      'an extracted page without protection opens without the password',
      () async {
        final extracted = File('${directory.path}/extracted.pdf');

        final result = await editor.writePages(
          protected.path,
          extracted.path,
          const <int>[0],
          password: 'hunter2',
          preserveProtection: false,
        );

        expect(result.isSuccess, isTrue, reason: '${result.failureOrNull}');
        expect(await showsTheSquare(extracted), isTrue);
      },
    );

    test('keeping some pages keeps what is on them', () async {
      final kept = File('${directory.path}/kept.pdf');

      final result = await editor.writePages(
        protected.path,
        kept.path,
        const <int>[0],
        password: 'hunter2',
      );

      expect(result.isSuccess, isTrue, reason: '${result.failureOrNull}');
      expect(await showsTheSquare(kept, password: 'hunter2'), isTrue);
    });
  });
}
