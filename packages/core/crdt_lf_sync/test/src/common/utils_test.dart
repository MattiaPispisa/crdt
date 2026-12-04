// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:test/test.dart';

void main() {
  group('tryCatchIgnore', () {
    test('runs the function on the happy path', () async {
      var ran = false;
      await tryCatchIgnore(() {
        ran = true;
      });
      expect(ran, isTrue);
    });

    test('swallows synchronous and asynchronous errors', () async {
      await expectLater(
        tryCatchIgnore(() => throw Exception('sync')),
        completes,
      );
      await expectLater(
        tryCatchIgnore(() => Future<void>.error(Exception('async'))),
        completes,
      );
    });
  });
}
