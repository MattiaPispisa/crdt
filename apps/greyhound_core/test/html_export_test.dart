// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/services/export/html_export.dart';

import 'helpers/test_config.dart';

void main() {
  group('markdownToHtmlDocument', () {
    test('wraps the rendered markdown in a standalone page', () {
      final html = markdownToHtmlDocument(
        '# Hi',
        config: testConfig,
        title: 'Notes',
      );

      expect(html, startsWith('<!DOCTYPE html>'));
      expect(html, contains('<meta charset="utf-8">'));
      // English unless the caller says otherwise.
      expect(html, contains('<html lang="en">'));
      expect(html, contains('<title>Notes</title>'));
      // The style sheet is inline, so the file opens with no network.
      expect(html, contains('<style>'));
      expect(html, isNot(contains('<link')));
      expect(html, isNot(contains('<script')));
    });

    test('renders the GitHub constructs the preview shows', () {
      final html = markdownToHtmlDocument(
        '''
# Title

Some **bold**, *italic* and ~~struck~~ text.

- one
- two

| a | b |
| - | - |
| 1 | 2 |

```dart
void main() {}
```
''',
        config: testConfig,
        title: 'Doc',
      );

      expect(html, contains('<h1>Title</h1>'));
      expect(html, contains('<strong>bold</strong>'));
      expect(html, contains('<del>struck</del>'));
      expect(html, contains('<li>one</li>'));
      expect(html, contains('<table>'));
      expect(html, contains('<code class="language-dart">'));
    });

    test('declares the language it was exported in', () {
      final html = markdownToHtmlDocument(
        '# Ciao',
        config: testConfig,
        title: 'Note',
        languageCode: 'it',
      );

      expect(html, contains('<html lang="it">'));
    });

    test('names the app that made the page', () {
      expect(
        markdownToHtmlDocument('# Hi', config: otherConfig, title: 'Notes'),
        contains('<meta name="generator" content="Other App">'),
      );
    });

    test('colors the links as the app says', () {
      final html = markdownToHtmlDocument(
        '# Hi',
        config: otherConfig,
        title: 'Notes',
      );

      expect(html, contains('a { color: #010203; }'));
      expect(
        html,
        contains('(prefers-color-scheme: dark) { a { color: #0a0b0c; } }'),
      );
    });

    test('escapes markup coming from the document and from the title', () {
      final html = markdownToHtmlDocument(
        'a < b & c',
        config: testConfig,
        title: '<script>x</script>',
      );

      expect(html, contains('a &lt; b &amp; c'));
      expect(html, contains('<title>&lt;script&gt;x&lt;/script&gt;</title>'));
    });
  });
}
