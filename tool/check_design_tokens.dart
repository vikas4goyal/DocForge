/// Fails the build if a screen hard-codes a colour, a font size or a radius.
///
/// The UI is built on one token system (`lib/core/theme/`): colours come from
/// the palette through the theme, type from `AppTypography`, and radii from
/// `AppTokens.radii`. A literal anywhere else is a value that will not switch
/// with dark mode or high contrast and will drift from every other screen, so
/// it is rejected here rather than left to review.
///
/// Flagged, outside the exempt paths:
///
/// - `Color(0x…)`, `Color.fromARGB(…)`, `Color.fromRGBO(…)`;
/// - `Colors.<name>`, except `Colors.transparent`, which is the absence of a
///   colour rather than a choice of one;
/// - `fontSize:` (sizes belong to the text theme);
/// - `BorderRadius.circular(<number>)` (radii belong to `AppTokens.radii`).
///
/// Exempt: `lib/core/theme/**` (where the values are defined), preview files
/// (`*_previews.dart`, `lib/core/previews/**`, whose fixtures paint fake
/// documents) and generated files. Camera scrims and the white page face are
/// tokens (`AppTokens.cameraScrim`, `AppTokens.pageWhite`), not exemptions.
///
/// Run with `dart run tool/check_design_tokens.dart`. Exits 0 when clean, 1
/// with a `file:line` list on any violation.
library;

import 'dart:io';

/// One hard-coded value found in a file.
class TokenViolation {
  /// Creates a violation at [file]:[line].
  const TokenViolation({
    required this.file,
    required this.line,
    required this.rule,
    required this.source,
  });

  /// The file, relative to the repository root.
  final String file;

  /// The 1-based line number.
  final int line;

  /// Which rule matched.
  final String rule;

  /// The offending line, trimmed.
  final String source;

  @override
  String toString() => '$file:$line  $rule  $source';
}

final _rules = <String, RegExp>{
  'colour literal': RegExp(r'\bColor(\(0x|\.fromARGB\(|\.fromRGBO\()'),
  'Colors constant': RegExp(r'\bColors\.(?!transparent\b)[a-zA-Z]'),
  'font size': RegExp(r'\bfontSize\s*:'),
  'numeric radius': RegExp(r'BorderRadius\.circular\(\s*[0-9.]+\s*\)'),
};

/// Whether [path] (relative, `/`-separated) is exempt from the check.
bool isExempt(String path) =>
    path.startsWith('lib/core/theme/') ||
    path.startsWith('lib/core/previews/') ||
    path.endsWith('_previews.dart') ||
    path.endsWith('.g.dart') ||
    path.endsWith('.freezed.dart');

/// Returns every violation in [content], reported against [path].
///
/// Comment lines are skipped, so documentation may name a literal.
List<TokenViolation> checkSource(String path, String content) {
  if (isExempt(path)) return const [];
  final violations = <TokenViolation>[];
  final lines = content.split('\n');
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('//')) continue;
    for (final MapEntry(key: rule, value: pattern) in _rules.entries) {
      if (pattern.hasMatch(line)) {
        violations.add(
          TokenViolation(
            file: path,
            line: index + 1,
            rule: rule,
            source: trimmed,
          ),
        );
      }
    }
  }
  return violations;
}

/// Checks every Dart file under [root]`/lib`.
List<TokenViolation> checkTree(Directory root) {
  final lib = Directory('${root.path}/lib');
  if (!lib.existsSync()) return const [];
  final violations = <TokenViolation>[];
  final files =
      lib
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final relative = file.path
        .substring(root.path.length + 1)
        .replaceAll(r'\', '/');
    violations.addAll(checkSource(relative, file.readAsStringSync()));
  }
  return violations;
}

void main() {
  final violations = checkTree(Directory.current);
  if (violations.isEmpty) {
    stdout.writeln('Design tokens: no hard-coded colours, sizes or radii.');
    return;
  }
  violations.forEach(stderr.writeln);
  stderr.writeln(
    '\n${violations.length} hard-coded value(s). Use the theme, '
    'AppTypography or context.tokens instead.',
  );
  exitCode = 1;
}
