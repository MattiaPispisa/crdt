// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'src/utils/directives.dart';

void main() {
  group('transport-free barrels', () {
    final barrels = [
      for (final entity in Directory('lib').listSync())
        if (entity is File && p.extension(entity.path) == '.dart')
          p.posix.joinAll(p.split(entity.path)),
    ]..sort();

    test('the libraries are found', () => expect(barrels, isNotEmpty));

    for (final barrel in barrels) {
      test('$barrel reaches no platform library', () {
        final offenders = _filesImportingPlatform(barrel, libRoot: 'lib');

        expect(
          offenders,
          isEmpty,
          reason: '$barrel transitively imports a platform library '
              'in:\n${offenders.join('\n')}',
        );
      });
    }

    test('an entry that reaches them is caught, so the check can fail', () {
      final root = Directory.systemTemp.createTempSync('portability_');
      addTearDown(() => root.deleteSync(recursive: true));

      void write(String path, String content) {
        File(p.join(root.path, path))
          ..createSync(recursive: true)
          ..writeAsStringSync(content);
      }

      const platform = {
        'io': 'dart:io',
        'html': 'dart:html',
        'ui': 'dart:ui',
        'flutter': 'package:flutter/widgets.dart',
        'web': 'package:web/web.dart',
        'channel': 'package:web_socket_channel/web_socket_channel.dart',
      };
      final lib = p.join(root.path, 'lib');
      write('lib/entry.dart', "export 'src/relative.dart';\n");
      write(
        'lib/src/relative.dart',
        "import 'package:crdt_lf_sync/src/io.dart';\n"
            "import 'html.dart';\n"
            "import 'ui.dart';\n"
            "import 'flutter.dart';\n"
            "import 'stub.dart' if (dart.library.js_interop) 'web.dart';\n"
            "import 'package:crdt_lf_sync/src/channel.dart';\n"
            "export 'package:crdt_lf_sync/src/'\n"
            "    'split.dart';\n",
      );
      write('lib/src/split.dart', "import 'dart:io';\n");
      platform.forEach(
        (name, uri) => write('lib/src/$name.dart', "import '$uri';\n"),
      );

      expect(
        _filesImportingPlatform(p.join(lib, 'entry.dart'), libRoot: lib),
        unorderedEquals([
          for (final name in platform.keys) p.join(lib, 'src', '$name.dart'),
          p.join(lib, 'src', 'split.dart'),
        ]),
      );
    });
  });
}

bool _isPlatform(String uri) {
  const libraries = {'dart:io', 'dart:html', 'dart:ui'};
  const packages = {
    'package:flutter/',
    'package:web/',
    'package:web_socket_channel/',
  };
  return libraries.contains(uri) || packages.any(uri.startsWith);
}

List<String> _filesImportingPlatform(
  String entry, {
  required String libRoot,
}) {
  final offenders = <String>[];
  final seen = <String>{};
  final queue = <String>[p.normalize(entry)];

  while (queue.isNotEmpty) {
    final path = queue.removeLast();
    if (!seen.add(path)) {
      continue;
    }

    final file = File(path);
    if (!file.existsSync()) {
      continue;
    }

    for (final uri in directiveUris(file.readAsStringSync()).expand((u) => u)) {
      if (_isPlatform(uri)) {
        offenders.add(path);
        continue;
      }

      final resolved = _resolve(uri, from: path, libRoot: libRoot);
      if (resolved != null) {
        queue.add(resolved);
      }
    }
  }

  return offenders;
}

String? _resolve(
  String uri, {
  required String from,
  required String libRoot,
}) {
  const selfPrefix = 'package:crdt_lf_sync/';

  if (uri.startsWith(selfPrefix)) {
    return p.normalize(p.join(libRoot, uri.substring(selfPrefix.length)));
  }

  if (uri.startsWith('dart:') || uri.startsWith('package:')) {
    return null;
  }

  return p.normalize(p.join(p.dirname(from), uri));
}
