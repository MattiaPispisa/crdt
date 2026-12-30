// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/common/transporter.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../utils/fake_connection.dart';
import '../utils/in_memory_peer_network.dart';
import '../utils/in_memory_transport.dart';

class _FakeConnector implements TransportConnector {
  final List<FakeTransportConnection> opened = [];

  /// Whether every dial fails.
  bool unreachable = false;

  /// The turns of the microtask queue that each dial takes.
  int turns = 0;

  @override
  Future<TransportConnection> connect() async {
    for (var turn = 0; turn < turns; turn++) {
      await Future<void>.microtask(() {});
    }
    if (unreachable) {
      throw StateError('unreachable');
    }
    final connection = FakeTransportConnection();
    opened.add(connection);
    return connection;
  }
}

/// A [FakeTransportConnection] whose frames and close reach [peer].
class _PipedConnection extends FakeTransportConnection {
  late final _PipedConnection peer;

  @override
  Future<void> send(List<int> data) async {
    await super.send(data);
    peer.receive(data);
  }

  @override
  Future<void> close() async {
    await super.close();
    await peer.peerCloses();
  }
}

/// Listens to the incoming stream of [transport]: its errors go to [errors],
/// and the returned future ends with the stream.
Future<void> _listen(Transport transport, {List<Object>? errors}) {
  final done = Completer<void>();
  transport.incoming.listen(
    (_) {},
    onError: (Object error) => errors?.add(error),
    onDone: done.complete,
  );
  return done.future;
}

void main() {
  runTransportConnectionConformanceTests(
    name: 'FakeTransportConnection',
    connect: () async {
      final a = _PipedConnection();
      final b = _PipedConnection()..peer = a;
      a.peer = b;
      return (a, b);
    },
  );

  runTransportConnectionConformanceTests(
    name: 'InMemoryConnection',
    connect: () async {
      final link = InMemoryLink();
      return (link.local, link.remote);
    },
  );

  runTransportConnectionConformanceTests(
    name: 'BufferedConnection',
    connect: () async {
      final link = InMemoryLink();
      return (BufferedConnection(link.local), BufferedConnection(link.remote));
    },
  );

  group('Transport', () {
    test('a peer that closes is a TransportClosedException', () async {
      final connector = _FakeConnector();
      final transport = Transport.create(connector);
      final errors = <Object>[];
      final done = _listen(transport, errors: errors);

      await transport.send([1]);
      await connector.opened.single.peerCloses();
      await done;

      expect(
        errors.single,
        isA<TransportClosedException>()
            .having((e) => e.code, 'code', isNull)
            .having((e) => e.reason, 'reason', isNull),
      );
    });

    test('keeps the close the connection already explained', () async {
      final connector = _FakeConnector();
      final transport = Transport.create(connector);
      final errors = <Object>[];
      final done = _listen(transport, errors: errors);
      const closed = TransportClosedException(code: 1008, reason: 'policy');

      await transport.send([1]);
      connector.opened.single.receiveError(closed);
      await connector.opened.single.peerCloses();
      await done;

      expect(errors, [same(closed)]);
    });

    test('refuses to send once the peer has closed', () async {
      // Without this a send opens a second socket behind the consumer's back:
      // a connection that never handshakes, on a client that looks healthy.
      final connector = _FakeConnector();
      final transport = Transport.create(connector);
      final done = _listen(transport);

      await transport.send([1]);
      await connector.opened.single.peerCloses();
      await done;

      await expectLater(transport.send([2]), throwsStateError);
      expect(connector.opened, hasLength(1));
    });

    test('refuses to send on a connection that is no longer active', () async {
      // The connection can end before its incoming stream does.
      final connector = _FakeConnector();
      final transport = Transport.create(connector);
      addTearDown(transport.close);

      await transport.send([1]);
      connector.opened.single.isConnected = false;

      await expectLater(
        transport.send([2]),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'The connection of this transport is no longer active.',
          ),
        ),
      );
      expect(connector.opened, hasLength(1));
      expect(connector.opened.single.sent, hasLength(1));
    });

    test('dials again after a first dial that failed', () async {
      final connector = _FakeConnector()..unreachable = true;
      final transport = Transport.create(connector);
      addTearDown(transport.close);
      await expectLater(transport.send([1]), throwsStateError);

      connector.unreachable = false;
      await transport.send([2]);

      expect(connector.opened.single.sent, [
        [2],
      ]);
    });

    test('a close while a dial ends leaves no connection open', () async {
      for (var turns = 0; turns < 6; turns++) {
        final connector = _FakeConnector()..turns = turns;
        final transport = Transport.create(connector);
        final sent = transport.send([1]).then((_) {}, onError: (_) {});

        await transport.close();
        await sent;
        expect(
          connector.opened.single.isClosed,
          isTrue,
          reason: 'after $turns turns',
        );
      }
    });

    test('is connected from the first send until either side closes', () async {
      final connector = _FakeConnector();
      final left = Transport.create(connector);
      expect(left.isConnected, isFalse);
      await left.send([1]);
      expect(left.isConnected, isTrue);
      await left.close();
      expect(left.isConnected, isFalse);

      final dropped = Transport.create(connector);
      final done = _listen(dropped);
      await dropped.send([1]);
      await connector.opened.last.peerCloses();
      expect(dropped.isConnected, isFalse);

      // Also with a connection that ends incoming before it says so.
      await done;
      connector.opened.last.isConnected = true;
      expect(dropped.isConnected, isFalse);
    });

    test('opens one socket for a run of sends', () async {
      final connector = _FakeConnector();
      final transport = Transport.create(connector);
      addTearDown(transport.close);

      await transport.send([1]);
      await transport.send([2]);

      expect(connector.opened, hasLength(1));
      expect(connector.opened.single.sent, hasLength(2));
    });
  });
}
