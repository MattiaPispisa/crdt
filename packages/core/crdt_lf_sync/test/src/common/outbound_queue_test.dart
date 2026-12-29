// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/common/outbound_queue.dart';
import 'package:test/test.dart';

/// An `onSend` that holds every frame until the test lets it go.
class _HeldSends {
  final List<Completer<void>> gates = [];

  /// The first byte of every frame sent.
  final List<int> sent = [];

  final StreamController<void> _frames = StreamController<void>.broadcast();

  Future<void> call(List<int> data) {
    sent.add(data.first);
    final gate = Completer<void>();
    gates.add(gate);
    _frames.add(null);
    return gate.future;
  }

  /// Ends when the next frame is sent.
  Future<void> get next => _frames.stream.first;

  /// Lets the last frame go, and waits for the next one.
  Future<void> release() {
    final sending = next;
    gates.last.complete();
    return sending;
  }
}

void main() {
  group('OutboundQueue', () {
    test('tracks pendingBytes and drains back to zero', () async {
      final sends = _HeldSends();
      final queue = OutboundQueue(onSend: sends.call, maxBufferSize: 1000);
      final sending = sends.next;

      final future = queue.add([1, 2, 3, 4]);
      expect(queue.pendingBytes, 4);

      // Counted once, also while it is in flight.
      await sending;
      expect(queue.pendingBytes, 4);

      sends.gates.single.complete();
      await future;
      expect(queue.pendingBytes, 0);
    });

    test('rejects and closes when the byte bound would be exceeded', () {
      // onSend never completes, so bytes accumulate in the queue.
      final queue = OutboundQueue(
        onSend: (_) => Completer<void>().future,
        maxBufferSize: 5,
      );

      // 3 bytes: fits (pending = 3).
      final first = queue.add([1, 2, 3]);
      expect(queue.pendingBytes, 3);

      // 3 more bytes: projected 6 > 5 -> overflow.
      expect(
        () => queue.add([4, 5, 6]),
        throwsA(isA<OutboundBufferOverflow>()),
      );
      expect(queue.isClosed, isTrue);

      // Once closed, further adds are rejected.
      expect(() => queue.add([7]), throwsStateError);

      // Silence the first (dropped) send's future.
      first.ignore();
    });

    test('a message exactly at the bound is accepted', () async {
      final sent = <List<int>>[];
      final queue = OutboundQueue(
        onSend: (data) async => sent.add(data),
        maxBufferSize: 3,
      );

      await queue.add([1, 2, 3]);
      expect(sent, [
        [1, 2, 3],
      ]);
      expect(queue.pendingBytes, 0);
    });

    test('a failing send does not stall subsequent sends', () async {
      final sent = <int>[];
      var first = true;
      final queue = OutboundQueue(
        onSend: (data) async {
          if (first) {
            first = false;
            throw Exception('boom');
          }
          sent.add(data.first);
        },
        maxBufferSize: 1000,
      );

      await expectLater(queue.add([1]), throwsException);
      expect(queue.pendingBytes, 0);
      await queue.add([2]);

      expect(sent, [2]);
    });

    test('close() drops queued messages and blocks new ones', () async {
      final gate = Completer<void>();
      final sent = <int>[];
      final queue = OutboundQueue(
        onSend: (data) async {
          sent.add(data.first);
          await gate.future;
        },
        maxBufferSize: 1000,
      );

      final first = queue.offer([1]);
      final second = queue.offer([2]);
      // Nothing else goes while the first one is in flight.
      await pumpEventQueue();
      expect(sent, [1]);

      queue.close();
      // The dropped message ends at once, the one in flight when it is sent.
      expect(await second, isFalse);
      gate.complete();
      expect(await first, isTrue);
      await pumpEventQueue();

      expect(sent, [1]);
      expect(queue.pendingBytes, 0);
      expect(() => queue.add([3]), throwsStateError);
      expect(
        () => queue.addAll(
          [
            [3],
          ],
          size: 1,
        ),
        throwsStateError,
      );
    });

    test('addAll counts one frame at a time, so the whole may exceed the bound',
        () async {
      final sent = <List<int>>[];
      final pendingAtSend = <int>[];
      late OutboundQueue queue;
      queue = OutboundQueue(
        onSend: (data) async {
          pendingAtSend.add(queue.pendingBytes);
          sent.add(data);
        },
        maxBufferSize: 4,
      );

      final frames = [
        [1, 2, 3],
        [4, 5, 6],
        [7, 8, 9],
      ];
      await queue.addAll(frames, size: 9);

      expect(sent, frames);
      expect(pendingAtSend, [3, 3, 3]);
      expect(queue.pendingBytes, 0);
    });

    test('an urgent message goes between two frames, an ordered one after all',
        () async {
      final sends = _HeldSends();
      final queue = OutboundQueue(onSend: sends.call, maxBufferSize: 1000);
      final sending = sends.next;

      final all = queue.addAll(
        [
          [1],
          [2],
        ],
        size: 2,
      );
      final ordered = queue.add([10]);
      await sending;

      final urgent = queue.add([20], urgent: true);
      for (var i = 0; i < 3; i++) {
        await sends.release();
      }
      sends.gates.last.complete();

      await Future.wait([all, ordered, urgent]);
      expect(sends.sent, [1, 20, 2, 10]);
    });

    test('a frame that fails ends its message, the next ones still go',
        () async {
      final sent = <int>[];
      final queue = OutboundQueue(
        onSend: (data) async {
          if (data.first == 2) {
            throw Exception('boom');
          }
          sent.add(data.first);
        },
        maxBufferSize: 1000,
      );

      final all = queue.addAll(
        [
          [1],
          [2],
          [3],
        ],
        size: 3,
      );
      final next = queue.add([4]);

      await expectLater(all, throwsException);
      await next;
      expect(sent, [1, 4]);
    });

    test('frames that throw end their message, the next ones still go',
        () async {
      final sent = <int>[];
      final queue = OutboundQueue(
        onSend: (data) async => sent.add(data.first),
        maxBufferSize: 1000,
      );
      // It would give the third frame, if it were read again.
      // A list would map lazily by index, and give the second frame again.
      final frames = [1, 2, 3].where((_) => true).map((frame) {
        if (frame == 2) {
          throw const FormatException('broken');
        }
        return [frame];
      });

      final all = queue.addAll(frames, size: 3);
      final next = queue.add([4]);

      await expectLater(all, throwsFormatException);
      await next;
      expect(sent, [1, 4]);
    });

    test('close() drops the rest of a message in flight', () async {
      final gate = Completer<void>();
      final sent = <int>[];
      final queue = OutboundQueue(
        onSend: (data) async {
          sent.add(data.first);
          await gate.future;
        },
        maxBufferSize: 1000,
      );

      final all = queue.offerAll(
        [
          [1],
          [2],
        ],
        size: 2,
      );
      final waiting = queue.offerAll(
        [
          [3],
        ],
        size: 1,
      );
      await pumpEventQueue();

      queue.close();
      gate.complete();
      expect(await Future.wait([all, waiting]), [false, false]);

      expect(sent, [1]);
      expect(queue.pendingBytes, 0);
    });

    test('waiting multi-frame messages count, so a stuck consumer overflows',
        () {
      final queue = OutboundQueue(
        // A consumer that never takes the first frame.
        onSend: (_) => Completer<void>().future,
        maxBufferSize: 100,
      );
      final frames = [
        [1, 2, 3],
      ];

      // In flight, then next in line: both pass, whatever their size.
      queue
        ..addAll(frames, size: 1000).ignore()
        ..addAll(frames, size: 1000).ignore();
      expect(queue.pendingBytes, 0);

      queue.addAll(frames, size: 60).ignore();
      expect(queue.pendingBytes, 60);
      expect(
        () => queue.addAll(frames, size: 60),
        throwsA(isA<OutboundBufferOverflow>()),
      );
      expect(queue.isClosed, isTrue);
    });

    test('a small message queues behind a large one that waits', () async {
      final gate = Completer<void>();
      final sent = <int>[];
      final queue = OutboundQueue(
        onSend: (data) async {
          await gate.future;
          sent.add(data.first);
        },
        maxBufferSize: 10,
      );

      final first = queue.addAll(
        [
          [1],
        ],
        size: 100,
      );
      final second = queue.addAll(
        [
          [2],
        ],
        size: 100,
      );
      final small = queue.add([3]);
      await pumpEventQueue();
      expect(queue.pendingBytes, 2);

      gate.complete();
      await Future.wait([first, second, small]);
      expect(sent, [1, 2, 3]);
      expect(queue.pendingBytes, 0);
    });

    test('a waiting multi-frame message stops counting once it is next',
        () async {
      final sends = _HeldSends();
      final queue = OutboundQueue(onSend: sends.call, maxBufferSize: 100);
      final frames = [
        [1],
      ];
      final sending = sends.next;

      final all = [
        queue.addAll(frames, size: 1000),
        queue.addAll(frames, size: 1000),
        queue.addAll(frames, size: 60),
      ];
      await sending;
      expect(queue.pendingBytes, 1 + 60);

      await sends.release();
      expect(queue.pendingBytes, 1);
      // The one behind the next one counts.
      all.add(queue.addAll(frames, size: 30));
      expect(queue.pendingBytes, 1 + 30);

      for (var i = 0; i < 2; i++) {
        await sends.release();
      }
      sends.gates.last.complete();
      await Future.wait(all);
      expect(queue.pendingBytes, 0);

      // Once drained, the next large one counts nothing again.
      queue.addAll(frames, size: 1000).ignore();
      expect(queue.pendingBytes, 0);
      queue.close();
    });

    test('a frame that fails after a close leaves nothing pending', () async {
      final sends = _HeldSends();
      final queue = OutboundQueue(onSend: sends.call, maxBufferSize: 100);
      final frames = [
        [1],
      ];
      final sending = sends.next;

      final first = queue.addAll(frames, size: 1000);
      queue
        ..addAll(frames, size: 1000).ignore()
        ..addAll(frames, size: 60).ignore();
      await sending;

      queue.close();
      sends.gates.single.completeError(Exception('boom'));

      await expectLater(first, throwsException);
      expect(queue.pendingBytes, 0);
    });
  });
}
