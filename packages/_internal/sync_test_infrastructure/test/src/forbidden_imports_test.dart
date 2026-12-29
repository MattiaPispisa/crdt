// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sync_test_infrastructure/imports.dart';
import 'package:test/test.dart';

void main() {
  group('forbiddenImports', () {
    late Directory root;
    late String lib;

    setUp(() {
      root = Directory.systemTemp.createTempSync('imports_');
      lib = p.join(root.path, 'lib');
    });
    tearDown(() => root.deleteSync(recursive: true));

    void write(String path, String content) {
      File(p.join(lib, path))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
    }

    List<String> check(String entry) => forbiddenImports(
          p.join(lib, entry),
          package: 'pkg',
          forbidden: {'dart:io', 'package:flutter/'},
          libRoot: lib,
        );

    test('follows the files of the package and reports the forbidden ones', () {
      write(
        'entry.dart',
        "import 'package:pkg/src/a.dart';\n"
            "export 'src/b.dart';\n"
            "import 'package:other/other.dart';\n"
            "import 'dart:async';\n",
      );
      write('src/a.dart', "import 'dart:io';\nimport '../entry.dart';\n");
      write('src/b.dart', "import 'package:flutter/widgets.dart';\n");

      expect(
        check('entry.dart'),
        unorderedEquals([
          p.join(lib, 'src', 'a.dart'),
          p.join(lib, 'src', 'b.dart'),
        ]),
      );
    });

    test('is empty when nothing forbidden is reached', () {
      write('entry.dart', "import 'dart:io_like';\n");
      write('unreached.dart', "import 'dart:io';\n");

      expect(check('entry.dart'), isEmpty);
    });

    test('fails when the entry does not exist', () {
      expect(() => check('missing.dart'), throwsA(isA<TestFailure>()));
    });

    test('fails when a file it reaches does not exist', () {
      write('entry.dart', "export 'src/missing.dart';\n");

      expect(() => check('entry.dart'), throwsA(isA<TestFailure>()));
    });
  });
}
