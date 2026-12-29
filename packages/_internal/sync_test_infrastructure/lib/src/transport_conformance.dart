// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import 'package:crdt_lf_sync/transport.dart';
import 'package:test/test.dart';

/// The largest message every transport carries.
const _largest = 256 * 1024;

/// Checks a [TransportConnection] against the contract of the interface.
///
/// [connect] opens a connection and returns its two ends: first the one
/// under test, then its peer.
///
/// [reportedCloseCode] is the code of the [TransportClosedException] that
/// `incoming` ends with when the peer closes; `null` when `incoming` ends
/// without an error.
///
/// A send after a close fails with a [StateError]. Where the transport drops
/// it instead, set [sendAfterOwnCloseFails] or [sendAfterPeerCloseFails] to
/// `false`.
///
/// Set [earlyCloseLosesMessages] where the platform loses the messages of a
/// connection that closes as soon as it opens: the clauses on the last
/// messages first exchange one message each way.
void runTransportConnectionConformanceTests({
  required String name,
  required Future<(TransportConnection, TransportConnection)> Function()
      connect,
  int? reportedCloseCode,
  bool sendAfterOwnCloseFails = true,
  bool sendAfterPeerCloseFails = true,
  bool earlyCloseLosesMessages = false,
  Duration limit = const Duration(seconds: 10),
}) {
  group('$name conformance', () {
    late TransportConnection connection;
    late TransportConnection peer;
    late _Inbox received;
    late _Inbox receivedByPeer;

    setUp(() async {
      (connection, peer) = await connect();
      received = _Inbox(connection, limit);
      receivedByPeer = _Inbox(peer, limit);
    });

    tearDown(() async {
      for (final end in [connection, peer]) {
        await end.close().timeout(limit).then((_) {}, onError: (Object _) {});
      }
    });

    Future<void> sendAll(
      TransportConnection sender,
      List<List<int>> messages,
    ) async {
      for (final message in messages) {
        await sender.send(message);
      }
    }

    final last = [
      if (earlyCloseLosesMessages) _first,
      ..._last,
    ];

    Future<void> settle() async {
      if (earlyCloseLosesMessages) {
        await connection.send(_first);
        await peer.send(_first);
        await received.expectMessages([_first]);
        await receivedByPeer.expectMessages([_first]);
      }
    }

    Future<void> closeFromPeer() async {
      unawaited(peer.close());
      await received.done;
    }

    test('is connected once open', () {
      expect(connection.isConnected, isTrue);
    });

    test('a sent message arrives whole', () async {
      await sendAll(connection, _messages);
      await receivedByPeer.expectMessages(_messages);
    });

    test('a received message arrives whole', () async {
      await sendAll(peer, _messages);
      await received.expectMessages(_messages);
    });

    test('each send is one event, in order', () async {
      await Future.wait(_burst.map(connection.send));
      await receivedByPeer.expectMessages(_burst);
    });

    test('each send of the peer is one event, in order', () async {
      await Future.wait(_burst.map(peer.send));
      await received.expectMessages(_burst);
    });

    test('its close reaches the peer, after the messages sent', () async {
      await settle();
      await sendAll(connection, _last);
      await connection.close().timeout(limit);
      await receivedByPeer.done;

      receivedByPeer.expectExactly(last);
      expect(peer.isConnected, isFalse);
    });

    test('is not connected after its close', () async {
      await connection.close().timeout(limit);
      expect(connection.isConnected, isFalse);
    });

    test('its close ends incoming', () async {
      await connection.close().timeout(limit);
      await received.done;

      expect(
        received.errors,
        reportedCloseCode == null ? isEmpty : [isA<TransportClosedException>()],
      );
    });

    test('the close of the peer ends incoming, after its messages', () async {
      await settle();
      await sendAll(peer, _last);
      await closeFromPeer();

      received.expectExactly(last);
      expect(
        received.errors,
        reportedCloseCode == null
            ? isEmpty
            : [
                isA<TransportClosedException>()
                    .having((e) => e.code, 'code', reportedCloseCode),
              ],
      );
    });

    test('is not connected after the close of the peer', () async {
      await closeFromPeer();
      expect(connection.isConnected, isFalse);
    });

    test('closes more than once', () async {
      await Future.wait([connection.close(), connection.close()])
          .timeout(limit);
      await connection.close().timeout(limit);
    });

    test('closes after the peer did', () async {
      await closeFromPeer();
      await connection.close().timeout(limit);
    });

    String outcome({required bool fails}) => fails ? 'fails' : 'is dropped';

    test('a send after its close ${outcome(fails: sendAfterOwnCloseFails)}',
        () async {
      await connection.close().timeout(limit);
      await expectLater(
        connection.send([1]).timeout(limit),
        sendAfterOwnCloseFails ? throwsStateError : completes,
      );
      await receivedByPeer.done;
      receivedByPeer.expectExactly([]);
    });

    test(
        'a send after the close of the peer '
        '${outcome(fails: sendAfterPeerCloseFails)}', () async {
      await closeFromPeer();
      await expectLater(
        connection.send([1]).timeout(limit),
        sendAfterPeerCloseFails ? throwsStateError : completes,
      );
    });
  });
}

final _messages = [
  Uint8List(0),
  Uint8List.fromList([for (var byte = 0; byte < 256; byte++) byte]),
  _pattern(_largest, 7),
];

final _burst = [
  [1],
  _pattern(64 * 1024, 1),
  [2],
  [2],
  _pattern(16 * 1024, 2),
  [3],
];

const _first = [9];

const _last = [
  [1],
  [2],
  [3],
];

Uint8List _pattern(int size, int seed) {
  final bytes = Uint8List(size);
  for (var i = 0; i < size; i++) {
    bytes[i] = (i * 31 + seed) & 0x7f;
  }
  return bytes;
}

class _Inbox {
  _Inbox(TransportConnection connection, this._limit)
      : messages = [],
        errors = [],
        _changes = StreamController<void>.broadcast(sync: true),
        _done = Completer<void>() {
    connection.incoming.listen(
      (message) {
        messages.add(message);
        _changes.add(null);
      },
      onError: errors.add,
      onDone: _done.complete,
    );
  }

  final Duration _limit;
  final List<List<int>> messages;
  final List<Object> errors;
  final StreamController<void> _changes;
  final Completer<void> _done;

  Future<void> get done => expectLater(
        _done.future.timeout(_limit),
        completes,
        reason: 'incoming ends within $_limit',
      );

  Future<void> expectMessages(List<List<int>> expected) async {
    if (messages.length < expected.length) {
      await _changes.stream
          .firstWhere((_) => messages.length >= expected.length)
          .timeout(_limit, onTimeout: () {});
    }
    expectExactly(expected);
  }

  void expectExactly(List<List<int>> expected) {
    expect(
      [for (final message in messages) message.length],
      [for (final message in expected) message.length],
      reason: 'the sizes of the messages that arrived',
    );
    for (final (index, message) in messages.indexed) {
      expect(
        _firstDifference(message, expected[index]),
        -1,
        reason: 'the first byte that differs in message $index',
      );
    }
  }
}

int _firstDifference(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return i;
    }
  }
  return -1;
}
