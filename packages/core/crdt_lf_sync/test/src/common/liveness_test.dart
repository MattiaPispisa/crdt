// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/liveness.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

void main() {
  group('Liveness', () {
    const timeout = Duration(seconds: 10);
    const moment = Duration(milliseconds: 1);
    // The bytes that take one second to upload.
    const oneSecond = Liveness.minUploadRate;

    /// Expects [liveness] to expire right after [after], not before.
    void expectExpiresAfter(
      FakeAsync async,
      Liveness liveness,
      Duration after,
    ) {
      async.elapse(after);
      expect(liveness.isExpired, isFalse);
      async.elapse(moment);
      expect(liveness.isExpired, isTrue);
    }

    test('expires once silent for longer than the timeout', () {
      fakeAsync((async) {
        final liveness = Liveness(timeout: timeout);

        expectExpiresAfter(async, liveness, timeout);
      });
    });

    test('touch renews it', () {
      fakeAsync((async) {
        final liveness = Liveness(timeout: timeout);
        final start = liveness.lastActivity;

        async.elapse(timeout);
        liveness.touch();

        expect(liveness.lastActivity, start.add(timeout));
        expectExpiresAfter(async, liveness, timeout);
      });
    });

    test('the uploads noted one after the other add up', () {
      fakeAsync((async) {
        final liveness = Liveness(timeout: timeout)
          ..noteUpload(oneSecond * 5)
          ..noteUpload(oneSecond * 5);

        expectExpiresAfter(async, liveness, timeout * 2);
      });
    });

    test('an upload that is over adds nothing to the next one', () {
      fakeAsync((async) {
        final liveness = Liveness(timeout: timeout)..noteUpload(oneSecond);

        async.elapse(const Duration(seconds: 3));
        liveness
          ..touch()
          ..noteUpload(oneSecond * 5);

        expectExpiresAfter(async, liveness, const Duration(seconds: 15));
      });
    });

    test('a silent link is given at most maxTimeouts timeouts', () {
      fakeAsync((async) {
        final liveness = Liveness(timeout: timeout)
          ..noteUpload(oneSecond * 1000);

        expectExpiresAfter(async, liveness, timeout * Liveness.maxTimeouts);
      });
    });
  });
}
