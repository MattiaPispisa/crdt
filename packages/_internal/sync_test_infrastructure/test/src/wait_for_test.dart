// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

void main() {
  group('waitFor', () {
    test('returns at once when done, without listening', () async {
      final events = StreamController<void>();

      await waitFor(events.stream, () => true);

      expect(events.hasListener, isFalse);
    });

    test('returns at the event after which it is done', () {
      return inFakeTime(() async {
        final events = StreamController<int>();
        var last = 0;
        var returned = false;
        final waiting = waitFor(events.stream, () => last == 2)
            .then((_) => returned = true);

        events.add(last = 1);
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(returned, isFalse);

        events.add(last = 2);
        await waiting;
        expect(returned, isTrue);
      });
    });

    for (final (name, limit, seconds) in [
      ('by default', null, 20),
      ('when given', const Duration(seconds: 2), 2),
    ]) {
      test('fails at the limit, $name', () {
        return fakeTime((time) async {
          final events = time.run(() => StreamController<void>().stream);

          await expectLater(
            time.complete(
              () => limit == null
                  ? waitFor(events, () => false)
                  : waitFor(events, () => false, limit: limit),
            ),
            throwsA(isA<TestFailure>()),
          );
          expect(time.async.elapsed, Duration(seconds: seconds));
        });
      });
    }
  });
}
