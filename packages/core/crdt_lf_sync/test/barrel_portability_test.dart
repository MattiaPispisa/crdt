// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sync_test_infrastructure/imports.dart';
import 'package:test/test.dart';

const _platformLibraries = {
  'dart:ffi',
  'dart:html',
  'dart:io',
  'dart:isolate',
  'dart:ui',
  'package:flutter/',
  'package:web/',
  'package:web_socket_channel/',
};

void main() {
  List<String> filesImportingPlatform(String entry, {String libRoot = 'lib'}) =>
      forbiddenImports(
        entry,
        package: 'crdt_lf_sync',
        forbidden: _platformLibraries,
        libRoot: libRoot,
      );

  group('transport-free barrels', () {
    final barrels = [
      for (final entity in Directory('lib').listSync())
        if (entity is File && p.extension(entity.path) == '.dart')
          p.posix.joinAll(p.split(entity.path)),
    ]..sort();

    test('the libraries are found', () => expect(barrels, isNotEmpty));

    for (final barrel in barrels) {
      test('$barrel reaches no platform library', () {
        final offenders = filesImportingPlatform(barrel);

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
        'ffi': 'dart:ffi',
        'io': 'dart:io',
        'isolate': 'dart:isolate',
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
            "import 'ffi.dart';\n"
            "import 'html.dart';\n"
            "import 'isolate.dart';\n"
            "import 'ui.dart';\n"
            "import 'flutter.dart';\n"
            "import 'stub.dart' if (dart.library.js_interop) 'web.dart';\n"
            "import 'package:crdt_lf_sync/src/channel.dart';\n"
            "export 'package:crdt_lf_sync/src/'\n"
            "    'split.dart';\n",
      );
      write('lib/src/split.dart', "import 'dart:io';\n");
      write('lib/src/stub.dart', '');
      platform.forEach(
        (name, uri) => write('lib/src/$name.dart', "import '$uri';\n"),
      );

      expect(
        filesImportingPlatform(p.join(lib, 'entry.dart'), libRoot: lib),
        unorderedEquals([
          for (final name in platform.keys) p.join(lib, 'src', '$name.dart'),
          p.join(lib, 'src', 'split.dart'),
        ]),
      );
    });
  });
}
