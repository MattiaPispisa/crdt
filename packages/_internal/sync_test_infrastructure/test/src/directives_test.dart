// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:sync_test_infrastructure/src/directives.dart';
import 'package:test/test.dart';

void main() {
  group('directiveUris', () {
    test('reads imports, exports and parts', () {
      const source = '''
library;

import 'dart:async';
export "src/a.dart" show A;
part 'b.dart';
part of name;
// import 'commented.dart';
''';

      expect(directiveUris(source), [
        ['dart:async'],
        ['src/a.dart'],
        ['b.dart'],
      ]);
    });

    test('reads each configuration and joins adjacent strings', () {
      const source = '''
import 'stub.dart'
    if (dart.library.io) 'io.dart';
export 'package:a/'
    'split.dart';
''';

      expect(directiveUris(source), [
        ['stub.dart', 'io.dart'],
        ['package:a/split.dart'],
      ]);
    });
  });
}
