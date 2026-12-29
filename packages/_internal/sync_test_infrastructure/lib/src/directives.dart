// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

final _directive = RegExp(
  r'^\s*(?:import|export|part)\b([^;]*);',
  multiLine: true,
);
final _stringLiteral = RegExp('''(?:'([^']*)'|"([^"]*)")''');

/// The URIs of each `import`, `export` and `part` directive of [source].
///
/// Adjacent string literals are joined into one URI. The first URI of a
/// directive is its main one, the others come from its `if (...)`
/// configurations. A directive without a URI (`part of name;`) is skipped.
List<List<String>> directiveUris(String source) {
  return [
    for (final directive in _directive.allMatches(source))
      if (_urisOf(directive.group(1)!) case final uris when uris.isNotEmpty)
        uris,
  ];
}

List<String> _urisOf(String body) {
  final uris = <String>[];
  final buffer = StringBuffer();
  var end = -1;

  for (final literal in _stringLiteral.allMatches(body)) {
    if (end >= 0 && body.substring(end, literal.start).trim().isNotEmpty) {
      uris.add(buffer.toString());
      buffer.clear();
    }
    buffer.write(literal.group(1) ?? literal.group(2));
    end = literal.end;
  }
  if (end >= 0) {
    uris.add(buffer.toString());
  }

  return uris;
}
