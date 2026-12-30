// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/client/latched_stream.dart';
import 'package:test/test.dart';

void main() {
  group('LatchedStream', () {
    test('starts with no value', () {
      expect(LatchedStream<int>().value, isNull);
    });

    test('starts at the initial value, without emitting it', () async {
      final latched = LatchedStream(1);
      final emitted = <int>[];
      latched.stream.listen(emitted.add);

      await pumpEventQueue();

      expect(latched.value, 1);
      expect(emitted, isEmpty);
    });

    test('latches a value before emitting it', () async {
      final latched = LatchedStream<int>();
      final seen = <(int, int?)>[];
      latched.stream.listen((event) => seen.add((event, latched.value)));

      latched.add(1);
      expect(latched.value, 1);
      await pumpEventQueue();

      expect(seen, [(1, 1)]);
    });

    test('add emits an equal value again, addIfChanged does not', () async {
      final latched = LatchedStream(0);
      final emitted = <int>[];
      latched.stream.listen(emitted.add);

      latched
        ..addIfChanged(0)
        ..addIfChanged(1)
        ..addIfChanged(1)
        ..add(1);
      await pumpEventQueue();

      expect(emitted, [1, 1]);
    });

    test('is broadcast and replays nothing', () async {
      final latched = LatchedStream<int>()..add(1);
      final first = <int>[];
      final second = <int>[];
      latched.stream.listen(first.add);
      latched.stream.listen(second.add);

      latched.add(2);
      await pumpEventQueue();

      expect(first, [2]);
      expect(second, [2]);
    });

    test('after close it latches and emits nothing', () async {
      final latched = LatchedStream<int>();
      final done = expectLater(latched.stream, emitsDone);

      await latched.close();
      latched
        ..add(1)
        ..addIfChanged(2);
      await latched.close();

      await done;
      expect(latched.value, 2);
    });
  });
}
