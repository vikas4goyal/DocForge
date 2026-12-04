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

// Whitespace, including line breaks, is allowed wherever a formatter may put
// it, so a call split across lines (`Color(\n  0xFF112233,\n)`) still matches.
final _rules = <String, RegExp>{
  'colour literal': RegExp(
    r'\bColor\s*(\(\s*0x|\.\s*fromARGB\s*\(|\.\s*fromRGBO\s*\()',
  ),
  'Colors constant': RegExp(r'\bColors\s*\.\s*(?!transparent\b)[a-zA-Z]'),
  'font size': RegExp(r'\bfontSize\s*:'),
  'numeric radius': RegExp(
    r'BorderRadius\s*\.\s*circular\s*\(\s*[0-9.]+\s*,?\s*\)',
  ),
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
/// Comments (line, doc and block) are blanked out first, so documentation may
/// name a literal. Blanking keeps every other character, line break included,
/// in place, so a match is reported at the line where it starts.
List<TokenViolation> checkSource(String path, String content) {
  if (isExempt(path)) return const [];
  final code = stripComments(content);
  final lines = content.split('\n');
  final violations = <TokenViolation>[];
  final seen = <String>{};
  for (final MapEntry(key: rule, value: pattern) in _rules.entries) {
    for (final match in pattern.allMatches(code)) {
      final line = '\n'.allMatches(code.substring(0, match.start)).length + 1;
      if (!seen.add('$line|$rule')) continue;
      violations.add(
        TokenViolation(
          file: path,
          line: line,
          rule: rule,
          source: lines[line - 1].trim(),
        ),
      );
    }
  }
  violations.sort((a, b) => a.line.compareTo(b.line));
  return violations;
}

/// [source] with every comment replaced by spaces, line breaks kept.
///
/// String literals are skipped over (plain, raw and triple-quoted), so a `//`
/// or `/*` inside a string is not mistaken for a comment. Block comments nest,
/// as they do in Dart.
String stripComments(String source) {
  final out = StringBuffer();
  var index = 0;
  void blank(int end) {
    for (; index < end && index < source.length; index++) {
      out.write(source[index] == '\n' ? '\n' : ' ');
    }
  }

  while (index < source.length) {
    final rest = source.substring(
      index,
      index + 2 > source.length ? source.length : index + 2,
    );
    if (rest == '//') {
      final end = source.indexOf('\n', index);
      blank(end == -1 ? source.length : end);
    } else if (rest == '/*') {
      var depth = 0;
      var end = index;
      while (end < source.length) {
        if (source.startsWith('/*', end)) {
          depth++;
          end += 2;
        } else if (source.startsWith('*/', end)) {
          depth--;
          end += 2;
          if (depth == 0) break;
        } else {
          end++;
        }
      }
      blank(end);
    } else if (source[index] == "'" || source[index] == '"') {
      final raw = index > 0 && source[index - 1] == 'r';
      final quote = source.startsWith(source[index] * 3, index)
          ? source[index] * 3
          : source[index];
      var end = index + quote.length;
      while (end < source.length && !source.startsWith(quote, end)) {
        // A single-quoted string ends at the line; never run past it.
        if (quote.length == 1 && source[end] == '\n') break;
        end += !raw && source[end] == r'\' ? 2 : 1;
      }
      end = end + quote.length > source.length
          ? source.length
          : end + quote.length;
      out.write(source.substring(index, end));
      index = end;
    } else {
      out.write(source[index]);
      index++;
    }
  }
  return out.toString();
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
