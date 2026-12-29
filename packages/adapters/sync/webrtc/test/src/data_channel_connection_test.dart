// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';
import 'package:webrtc_interface/webrtc_interface.dart';

import '../helpers/elapse.dart';
import '../helpers/fake_channel_pair.dart';
import '../helpers/fake_webrtc.dart';

const _closeTimeout = Duration(milliseconds: 100);
const _open = RTCDataChannelState.RTCDataChannelOpen;
const _closed = RTCDataChannelState.RTCDataChannelClosed;

Future<void> _tick() => Future<void>.delayed(Duration.zero);

final _failsAsClosed = throwsA(
  isA<StateError>().having(
    (e) => e.message,
    'message',
    '[DataChannelConnection] the channel is closed.',
  ),
);

void main() {
  late FakeDataChannel channel;

  setUp(() {
    channel = FakeDataChannel(state: _open);
  });

  DataChannelConnection connect({
    int high = 100,
    int low = 40,
    Duration closeTimeout = _closeTimeout,
  }) =>
      DataChannelConnection(
        channel,
        maxBufferedAmount: high,
        bufferedAmountLowThreshold: low,
        closeTimeout: closeTimeout,
      )..start();

  runTransportConnectionConformanceTests(
    name: 'DataChannelConnection over a fake channel',
    connect: () async {
      final (a, b) = fakeChannelPair();
      return (
        DataChannelConnection(a)..start(),
        DataChannelConnection(b)..start(),
      );
    },
  );

  group('incoming', () {
    test('keeps the messages that arrive before it is listened to', () async {
      final connection = connect();
      channel
        ..receive([1, 2])
        ..receiveText('hi');

      expect(
        await connection.incoming.take(2).toList(),
        [
          [1, 2],
          utf8.encode('hi'),
        ],
      );
    });

    test('forwards the errors of the channel', () async {
      final connection = connect();
      channel.receiveError(StateError('boom'));

      await expectLater(connection.incoming.first, throwsStateError);
    });

    test('ends when the other side closes the channel', () async {
      final connection = connect();
      final events = connection.incoming.toList();
      channel
        ..receive([1])
        ..setState(RTCDataChannelState.RTCDataChannelClosing);
      expect(connection.isConnected, isTrue);
      channel.setState(_closed);

      expect(await events, [
        [1],
      ]);
      expect(connection.isConnected, isFalse);
      await connection.done;
    });
  });

  group('send', () {
    test('tells the channel its low threshold', () {
      connect();
      expect(channel.bufferedAmountLowThreshold, 40);
    });

    test('waits while the buffer is full, until the low event', () {
      return inFakeTime(() async {
        channel.buffers = true;
        final connection = connect();
        await connection.send(List.filled(60, 0));

        var sent = false;
        final second = connection.send(List.filled(60, 1)).then((_) {
          sent = true;
        });
        await _tick();
        expect(sent, isFalse);
        expect(channel.sent, hasLength(1));

        final drained = clock.now();
        channel.drain(30);
        await second;
        // The event, not the next look at the buffer.
        expect(clock.now(), drained);
        expect(channel.sent, hasLength(2));
      });
    });

    test('a frame larger than the high mark goes once the buffer is low',
        () async {
      channel
        ..buffers = true
        ..bufferedAmount = 60;
      final connection = connect();
      final send = connection.send(List.filled(150, 0));
      await _tick();
      expect(channel.sent, isEmpty);

      channel.drain(40);
      await send;
      expect(channel.sent, hasLength(1));
    });

    test('a missed low event delays the send, never blocks it', () {
      return inFakeTime(() async {
        channel
          ..buffers = true
          ..bufferedAmount = 90;
        final connection = connect();
        final send = connection.send(List.filled(20, 0));
        await _tick();
        expect(channel.sent, isEmpty);

        channel.drain(10, fire: false);
        await send;
        expect(channel.sent, hasLength(1));
      });
    });

    test('waits on the live buffered amount, not a stale getter', () {
      return inFakeTime(() async {
        channel
          ..bufferedAmount = 0
          ..liveBufferedAmount = 90;
        final connection = connect();
        final send = connection.send(List.filled(20, 0));
        // Long enough to read the amount again.
        await elapse(const Duration(seconds: 1));
        expect(channel.sent, isEmpty);

        channel.liveBufferedAmount = 10;
        await send;
        expect(channel.sent, hasLength(1));
      });
    });

    test('waits for the channel to open', () async {
      channel = FakeDataChannel();
      final connection = connect();
      expect(connection.isConnected, isFalse);
      final send = connection.send([1]);
      await _tick();
      expect(channel.sent, isEmpty);

      channel.setState(_open);
      await send;
      await connection.opened;
      expect(channel.sent, hasLength(1));
    });

    test('fails when the channel closes before it opens', () async {
      channel = FakeDataChannel();
      final connection = connect();
      final send = connection.send([1]);
      channel.setState(_closed);

      await expectLater(send, throwsStateError);
      await expectLater(connection.opened, throwsStateError);
    });

    test('a refused message fails with its cause; later sends go', () {
      return inFakeTime(() async {
        final connection = connect();
        channel.sendError = 'JS object';

        Object? thrown;
        StackTrace? stack;
        try {
          await connection.send([1]);
        } catch (error, stackTrace) {
          thrown = error;
          stack = stackTrace;
        }
        expect(
          thrown,
          isA<DataChannelSendException>()
              .having((e) => e.cause, 'cause', 'JS object')
              .having(
                (e) => e.message,
                'message',
                '[DataChannelConnection] send failed: JS object',
              ),
        );
        expect('$stack', contains('platform stack'));
        expect(connection.isConnected, isTrue);

        channel.sendError = null;
        await connection.send([2]);
        expect(channel.sent, [
          [2],
        ]);
      });
    });

    test('a send waiting for room fails on close', () async {
      channel
        ..buffers = true
        ..bufferedAmount = 90;
      final connection = connect();
      final send = connection.send(List.filled(20, 0));
      await _tick();

      await connection.close();
      await expectLater(send, throwsStateError);
      expect(channel.sent, isEmpty);
    });

    test('a send waiting for the open fails at once on close', () {
      return inFakeTime(() async {
        channel = FakeDataChannel()..closesSilently = true;
        final connection = connect(closeTimeout: const Duration(seconds: 30));
        final send = connection.send([1]);
        await _tick();

        final start = clock.now();
        final closing = connection.close();
        await expectLater(send, throwsStateError);
        expect(clock.now(), start);
        expect(channel.sent, isEmpty);
        channel.setState(_closed);
        await closing;
      });
    });

    test('a send before start fails', () async {
      final unstarted = DataChannelConnection(channel);
      await expectLater(unstarted.send([1]), throwsStateError);
      expect(channel.sent, isEmpty);
    });

    test('a send fails at once while the connection closes', () async {
      final connection = connect();
      final closing = connection.close();

      await expectLater(connection.send([1]), _failsAsClosed);
      expect(channel.sent, isEmpty);
      await closing;
    });

    test('a send after the peer closed never reaches the channel', () async {
      final connection = connect();
      channel.setState(_closed);

      await expectLater(connection.send([1]), _failsAsClosed);
    });
  });

  group('close', () {
    test('closes the channel once and waits until it is closed', () async {
      final connection = connect();
      final events = connection.incoming.toList();

      final closing = connection.close();
      // `state` still reads open: the connection already says closed.
      expect(channel.state, _open);
      expect(connection.isConnected, isFalse);
      await Future.wait([closing, connection.close()]);

      expect(channel.state, _closed);
      expect(channel.closeCalls, 1);
      expect(await events, isEmpty);
      await connection.done;
    });

    test('gives up waiting after closeTimeout', () {
      return inFakeTime(() async {
        channel.closesSilently = true;
        final connection = connect();
        final start = clock.now();

        await connection.close();
        expect(clock.now().difference(start), _closeTimeout);
        await connection.done;
      });
    });

    test('gives up after closeTimeout when the platform close never ends', () {
      return inFakeTime(() async {
        channel
          ..closesSilently = true
          ..closeGate = Completer<void>().future;
        final connection = connect();
        final start = clock.now();

        await connection.close();
        expect(clock.now().difference(start), _closeTimeout);
        await connection.done;
      });
    });

    test('a slow platform close counts in closeTimeout', () {
      return inFakeTime(() async {
        channel
          ..closesSilently = true
          ..closeGate = elapse(_closeTimeout ~/ 2);
        final connection = connect();
        final start = clock.now();

        await connection.close();
        expect(clock.now().difference(start), _closeTimeout);
      });
    });

    test('a platform that reports the close inside close() closes at once', () {
      return inFakeTime(() async {
        channel.closesInline = true;
        final connection = connect();
        final events = connection.incoming.toList();
        final start = clock.now();

        await connection.close();

        expect(clock.now(), start);
        expect(await events, isEmpty);
        await connection.done;
      });
    });

    test('of a channel already closed returns at once', () async {
      final connection = connect();
      channel.setState(_closed);

      await connection.close();
      expect(channel.closeCalls, 0);
    });

    test('of a connection never started does not wait', () {
      return inFakeTime(() async {
        channel.closesSilently = true;
        final connection = DataChannelConnection(
          channel,
          closeTimeout: const Duration(seconds: 30),
        );
        final start = clock.now();

        await connection.close();
        expect(clock.now(), start);
        expect(channel.closeCalls, 1);
      });
    });

    test('a channel that throws on close still ends', () async {
      final throwing = _ThrowingClose(state: _open);
      final connection = DataChannelConnection(throwing)..start();

      await connection.close();
      await connection.done;
    });
  });

  test('checks the thresholds and runs start once', () {
    expect(
      () => DataChannelConnection(
        channel,
        maxBufferedAmount: 10,
        bufferedAmountLowThreshold: 10,
      ),
      throwsArgumentError,
    );
    expect(
      () => DataChannelConnection(channel, bufferedAmountLowThreshold: -1),
      throwsArgumentError,
    );
    expect(() => connect().start(), throwsStateError);
  });
}

class _ThrowingClose extends FakeDataChannel {
  _ThrowingClose({super.state});

  @override
  Future<void> close() {
    // Closed anyway, as a failing platform close may still close.
    Timer.run(() => setState(_closed));
    throw StateError('close failed');
  }
}
