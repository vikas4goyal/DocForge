import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_design_tokens.dart';

void main() {
  const screen = 'lib/features/x/presentation/screens/x_screen.dart';

  group('flags', () {
    for (final (rule, source) in [
      ('colour literal', 'final c = Color(0xFF112233);'),
      ('colour literal', 'Color.fromARGB(255, 1, 2, 3)'),
      ('colour literal', 'Color.fromRGBO(1, 2, 3, 1)'),
      ('Colors constant', 'color: Colors.black54,'),
      ('font size', 'TextStyle(fontSize: 12)'),
      ('numeric radius', 'BorderRadius.circular(12)'),
      ('numeric radius', 'BorderRadius.circular( 6.5 )'),
    ]) {
      test('$rule in "$source"', () {
        final found = checkSource(screen, source);
        expect(found.map((v) => v.rule), [rule]);
        expect(found.single.line, 1);
      });
    }
  });

  group('allows', () {
    for (final source in [
      'color: Colors.transparent,',
      'color: theme.colorScheme.primary,',
      'borderRadius: context.tokens.radii.containerRadius,',
      'BorderRadius.circular(radii.page)',
      '// Avoid Color(0xFF000000) here.',
      '  /// fontSize: comes from the theme.',
    ]) {
      test('"$source"', () => expect(checkSource(screen, source), isEmpty));
    }

    for (final path in [
      'lib/core/theme/app_palette.dart',
      'lib/core/previews/fixtures/fixtures.dart',
      'lib/features/x/presentation/x_previews.dart',
      'lib/features/x/domain/x.freezed.dart',
    ]) {
      test('everything in $path', () {
        expect(checkSource(path, 'Color(0xFF000000) fontSize: 3'), isEmpty);
      });
    }
  });

  test('reports the line of each violation in a file', () {
    final found = checkSource(screen, 'ok\nColors.red\nok\nfontSize: 9');
    expect(found.map((v) => v.line), [2, 4]);
    expect(found.first.toString(), contains('$screen:2'));
  });

  test('walks a tree and reports relative paths', () {
    final root = Directory.systemTemp.createTempSync('tokens_');
    addTearDown(() => root.deleteSync(recursive: true));
    File('${root.path}/lib/a/b.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('const x = Color(0xFF000000);');
    File('${root.path}/lib/core/theme/t.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('const x = Color(0xFF000000);');

    final found = checkTree(root);

    expect(found.single.file, 'lib/a/b.dart');
  });

  group('multiline calls', () {
    test('a colour split across lines is reported where it starts', () {
      const source = 'const a = 1;\nfinal color = Color(\n  0xFF112233,\n);\n';

      final found = checkSource(screen, source);

      expect(found.map((v) => (v.line, v.rule)), [(2, 'colour literal')]);
    });

    test('a radius split across lines with a trailing comma', () {
      const source = 'final r = BorderRadius.circular(\n  8,\n);\n';

      expect(checkSource(screen, source).map((v) => (v.line, v.rule)), [
        (1, 'numeric radius'),
      ]);
    });

    test('a token radius split across lines is allowed', () {
      const source =
          'final r = BorderRadius.circular(\n  tokens.radii.page,\n);\n';

      expect(checkSource(screen, source), isEmpty);
    });
  });

  group('comments', () {
    test('a block comment naming a colour on its own line is ignored', () {
      const source = '/*\n Colors.red\n Color(0xFF000000)\n*/\nconst a = 1;\n';

      expect(checkSource(screen, source), isEmpty);
    });

    test('a trailing comment is ignored but code before it is not', () {
      const source = 'final c = Colors.red; // was Colors.blue\n';

      expect(checkSource(screen, source).single.line, 1);
    });

    test('a violation after a block comment keeps its line', () {
      const source = '/* one\n two */\nfinal c = Colors.red;\n';

      expect(checkSource(screen, source).single.line, 3);
    });

    test('comment markers inside strings do not hide code', () {
      const source = "final u = 'https://x'; final c = Colors.red;\n";

      expect(checkSource(screen, source).single.rule, 'Colors constant');
    });
  });

  group('strings', () {
    test('text that names a colour is not a colour', () {
      const source =
          "final t = Text('Colors.red');\nfinal u = \"Color(0xFF000000)\";\n";

      expect(checkSource(screen, source), isEmpty);
    });

    test('a comment marker in a string nested in an interpolation', () {
      const source =
          'final label = "\${enabled ? "/*" : ""}";\nfinal color = Colors.red;\n';

      expect(checkSource(screen, source).map((v) => v.line), [2]);
    });

    test('code inside an interpolation is still checked', () {
      const source = "final s = 'tint \${Colors.red}';\n";

      expect(checkSource(screen, source).single.rule, 'Colors constant');
    });

    test('raw and triple-quoted strings are masked', () {
      const source =
          "final a = r'Colors.red \${x}';\nfinal b = '''\nColors.red\n''';\nfinal c = Colors.blue;\n";

      expect(checkSource(screen, source).map((v) => v.line), [5]);
    });
  });
}
