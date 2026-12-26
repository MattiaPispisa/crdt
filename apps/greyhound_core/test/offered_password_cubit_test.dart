// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/src/application/application.dart';

void main() {
  test('gives the last password to its room only, and once', () {
    final cubit = OfferedPasswordCubit()
      ..offer('abc123', 'first-word')
      ..offer('abc123', 'secret-word');

    expect(cubit.take('def456'), isNull);
    expect('${cubit.state}', isNot(contains('secret-word')));
    expect(cubit.take('abc123'), 'secret-word');
    expect(cubit.take('abc123'), isNull);
  });
}
