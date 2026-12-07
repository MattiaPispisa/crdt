// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'package:test/test.dart';

/// The only other test is `@TestOn('browser')`, and `dart test` fails on a
/// run with no tests: this keeps the VM run green until the package has VM
/// tests of its own.
void main() {
  test('no-op', () {
    expect(() {}, returnsNormally);
  });
}
