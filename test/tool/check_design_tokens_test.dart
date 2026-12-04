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
}
