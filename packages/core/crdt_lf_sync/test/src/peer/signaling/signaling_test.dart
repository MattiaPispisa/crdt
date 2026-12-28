// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:test/test.dart';

import '../../utils/in_memory_transport.dart';
import '../../utils/wait_until.dart';

/// A signaling client, its connector and what it observed.
class _Peer {
  _Peer(this.client, this.connector, this.peerId) {
    client.peerEvents.listen(events.add);
    client.payloads.listen(payloads.add);
    client.errors.listen(errors.add);
  }

  final TransportSignalingClient client;
  final InMemoryConnector connector;
  final PeerId peerId;
  final List<SignalingPeerEvent> events = [];
  final List<SignalingPayload> payloads = [];
  final List<ErrorMessage> errors = [];
}

void main() {
  group('Signaling over the in-memory transport', () {
    const room = 'room-1';

    late SignalingHost host;
    late List<_Peer> peers;

    setUp(() {
      peers = [];
    });

    tearDown(() async {
      for (final peer in peers) {
        await peer.client.close();
      }
      await host.dispose();
    });

    void startHost({int? maxPeers, SignalingAuthorize? authorize}) {
      host = SignalingHost(
        maxPeers: maxPeers ?? SignalingProtocol.defaultMaxPeers,
        authorize: authorize,
      );
    }

    _Peer peer({PeerId? peerId, String? token}) {
      final connector = InMemoryConnector(accept: host.acceptConnection);
      final client = TransportSignalingClient(
        connector: connector,
        token: token,
        reconnectBaseDelay: const Duration(milliseconds: 10),
        reconnectMaxDelay: const Duration(milliseconds: 40),
        reconnectJitter: Duration.zero,
      );
      final peer = _Peer(client, connector, peerId ?? PeerId.generate());
      peers.add(peer);
      return peer;
    }

    Future<_Peer> joined({PeerId? peerId, String inRoom = room}) async {
      final p = peer(peerId: peerId);
      expect(await p.client.join(room: inRoom, peerId: p.peerId), isTrue);
      return p;
    }

    /// Polls [condition], which waits for a timer, in real time.
    Future<void> waitInRealTime(
      bool Function() condition, {
      Duration timeout = const Duration(seconds: 2),
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('condition not met within $timeout');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('alone in the room is connected, with no peers', () async {
      startHost();
      final a = await joined();

      expect(a.client.connectionStatusValue, ConnectionStatus.connected);
      expect(a.client.room, room);
      expect(a.client.peerId, a.peerId);
      expect(a.client.peers, isEmpty);
      expect(host.peersIn(room), {a.peerId});
      expect(host.rooms, {room});
    });

    test('presence: joined lists the peers, the others see join and leave',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();

      expect(b.client.peers, {a.peerId});
      expect(b.events, [SignalingPeerEvent.joined(a.peerId)]);
      await waitUntil(
        () => a.client.peers.contains(b.peerId),
        reason: 'a sees b join',
      );
      expect(a.events, [SignalingPeerEvent.joined(b.peerId)]);

      final c = await joined();
      expect(c.client.peers, {a.peerId, b.peerId});
      await waitUntil(
        () => a.client.peers.length == 2,
        reason: 'a sees c join',
      );

      await b.client.leave();
      expect(b.client.peers, isEmpty);
      expect(b.client.room, isNull);
      expect(b.client.connectionStatusValue, ConnectionStatus.disconnected);
      await waitUntil(
        () => b.events.last.type == SignalingPeerEventType.left,
        reason: 'b sees its own leave as events',
      );

      await waitUntil(
        () =>
            !a.client.peers.contains(b.peerId) &&
            !c.client.peers.contains(b.peerId),
        reason: 'a and c see b leave',
      );
      expect(a.events.last, SignalingPeerEvent.left(b.peerId));
      expect(c.events.last, SignalingPeerEvent.left(b.peerId));
      expect(host.peersIn(room), {a.peerId, c.peerId});

      // Another room is another presence.
      final d = await joined(inRoom: 'room-2');
      expect(d.client.peers, isEmpty);
      expect(a.client.peers, {c.peerId});
    });

    test('the peer after maxPeers is refused, and joins once one leaves',
        () async {
      startHost(maxPeers: 2);
      final a = await joined();
      await joined();

      final c = peer();
      expect(await c.client.join(room: room, peerId: c.peerId), isFalse);
      expect(c.client.refusal?.code, SignalingProtocol.errorRoomFull);
      expect(c.errors.single.code, SignalingProtocol.errorRoomFull);
      expect(host.peersIn(room), hasLength(2));

      // Room full is not terminal: the reconnect loop tries again.
      await a.client.leave();
      await waitInRealTime(() => c.client.connectionStatusValue.isConnected);
      expect(host.peersIn(room), contains(c.peerId));
    });

    test('a join refused by authorize stops the client', () async {
      final calls = <(String, PeerId, String?)>[];
      startHost(
        authorize: (room, peerId, token) {
          calls.add((room, peerId, token));
          return token == 'good';
        },
      );

      final ok = peer(token: 'good');
      expect(await ok.client.join(room: room, peerId: ok.peerId), isTrue);
      await ok.client.leave();

      final bad = peer(token: 'bad');
      final statuses = <ConnectionStatus>[];
      bad.client.connectionStatus.listen(statuses.add);
      expect(await bad.client.join(room: room, peerId: bad.peerId), isFalse);
      expect(bad.client.refusal?.code, SignalingProtocol.errorJoinRefused);
      expect(bad.client.connectionStatusValue, ConnectionStatus.error);
      expect(calls.last, (room, bad.peerId, 'bad'));
      expect(calls.first.$3, 'good');

      // Terminal: no reconnect opens another connection.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(bad.connector.links, hasLength(1));
      expect(statuses, [ConnectionStatus.connecting, ConnectionStatus.error]);
      expect(host.peersIn(room), isEmpty);
    });

    test('an authorize that throws refuses the join', () async {
      startHost(authorize: (_, __, ___) => throw StateError('db down'));
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);

      final a = peer();
      expect(await a.client.join(room: room, peerId: a.peerId), isFalse);
      expect(a.client.refusal?.code, SignalingProtocol.errorJoinRefused);
      expect(
        events.map((e) => e.message),
        contains(contains('authorize failed')),
      );
    });

    test('a payload reaches only its target, with the sender as from',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();
      final c = await joined();
      await waitUntil(
        () => a.client.peers.length == 2,
        reason: 'a sees both peers',
      );

      final received = <List<int>>[];
      c.connector.lastLink.local.incoming.listen(received.add);

      await a.client.send(b.peerId, 'offer');
      await waitUntil(
        () => b.payloads.isNotEmpty,
        reason: 'b gets the payload',
      );

      expect(b.payloads.single.from, a.peerId);
      expect(b.payloads.single.payload, 'offer');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(a.payloads, isEmpty);
      expect(c.payloads, isEmpty);
      expect(received, isEmpty);

      // A peer not in the room: an error, the connection stays up.
      await a.client.send(PeerId.generate(), 'lost');
      await waitUntil(
        () => a.errors.isNotEmpty,
        reason: 'a hears that the peer is missing',
      );
      expect(a.errors.single.code, SignalingProtocol.errorPeerNotFound);
      expect(a.client.connectionStatusValue, ConnectionStatus.connected);
      expect(a.client.refusal, isNull);
    });

    test('the host stop drops every peer; they join again on restart',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();
      await waitUntil(
        () => a.client.peers.isNotEmpty,
        reason: 'a sees b join',
      );

      await host.stop();
      expect(host.rooms, isEmpty);
      await waitUntil(
        () =>
            !a.client.connectionStatusValue.isConnected &&
            !b.client.connectionStatusValue.isConnected,
        reason: 'both clients see the host stop',
      );
      // The last known peers stay while the client reconnects.
      expect(a.client.peers, {b.peerId});

      expect(await host.start(), isTrue);
      await waitInRealTime(
        () =>
            a.client.connectionStatusValue.isConnected &&
            b.client.connectionStatusValue.isConnected,
      );
      expect(host.peersIn(room), {a.peerId, b.peerId});
      expect(a.client.peers, {b.peerId});
      expect(b.client.peers, {a.peerId});
    });

    test('a client that reconnects joins again; the others see leave and join',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();
      await waitUntil(
        () => a.client.peers.isNotEmpty,
        reason: 'a sees b join',
      );
      a.events.clear();

      await a.connector.lastLink.drop();

      await waitInRealTime(() => a.connector.links.length == 2);
      await waitInRealTime(() => a.client.connectionStatusValue.isConnected);
      await waitInRealTime(() => b.events.length == 3);
      expect(b.events, [
        SignalingPeerEvent.joined(a.peerId),
        SignalingPeerEvent.left(a.peerId),
        SignalingPeerEvent.joined(a.peerId),
      ]);
      expect(b.client.peers, {a.peerId});
      // B never left: no news for A.
      expect(a.events, isEmpty);
      expect(a.client.peers, {b.peerId});

      await a.client.send(b.peerId, 'after reconnect');
      await waitUntil(
        () => b.payloads.isNotEmpty,
        reason: 'b gets the payload',
      );
      expect(b.payloads.single.from, a.peerId);
    });

    test('a peer that left during a reconnect is reported on the rejoin',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();
      final c = await joined();
      await waitUntil(
        () => a.client.peers.length == 2,
        reason: 'a sees both peers',
      );
      a.events.clear();

      await a.connector.goOffline();
      await waitUntil(
        () => !a.client.connectionStatusValue.isConnected,
        reason: 'a sees its connection drop',
      );
      await b.client.leave();
      expect(a.client.peers, {b.peerId, c.peerId});

      a.connector.reachable = true;
      await waitInRealTime(() => a.client.connectionStatusValue.isConnected);
      expect(a.client.peers, {c.peerId});
      expect(a.events, [SignalingPeerEvent.left(b.peerId)]);
    });

    test('the same peer id twice: the newer join wins, the older one stops',
        () async {
      startHost();
      final id = PeerId.generate();
      final other = await joined();
      final first = await joined(peerId: id);
      await waitUntil(
        () => other.client.peers.contains(id),
        reason: 'the other peer sees the first join',
      );
      other.events.clear();

      final second = await joined(peerId: id);
      expect(second.client.peers, {other.peerId});

      await waitUntil(
        () => first.client.refusal != null,
        reason: 'the first client is replaced',
      );
      expect(first.client.refusal?.code, SignalingProtocol.errorPeerReplaced);
      expect(first.client.connectionStatusValue, ConnectionStatus.error);
      expect(first.client.peers, isEmpty);

      await waitUntil(
        () => other.events.length == 2,
        reason: 'the other peer sees a leave and a join',
      );
      expect(other.events, [
        SignalingPeerEvent.left(id),
        SignalingPeerEvent.joined(id),
      ]);
      expect(host.peersIn(room), {other.peerId, id});

      // The older client does not fight back.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(first.connector.links, hasLength(1));
      expect(second.client.connectionStatusValue, ConnectionStatus.connected);

      // A payload for the id reaches the newer connection.
      await other.client.send(id, 'hi');
      await waitUntil(
        () => second.payloads.isNotEmpty,
        reason: 'the second client gets the payload',
      );
      expect(first.payloads, isEmpty);

      // join again clears the refusal and takes the id back.
      expect(await first.client.join(room: room, peerId: id), isTrue);
      expect(first.client.refusal, isNull);
      await waitUntil(
        () => second.client.refusal != null,
        reason: 'the second client is replaced',
      );
    });

    test('pings keep the client connected', () async {
      startHost();
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);

      final connector = InMemoryConnector(accept: host.acceptConnection);
      final client = TransportSignalingClient(
        connector: connector,
        pingInterval: const Duration(milliseconds: 20),
        pingTimeout: const Duration(milliseconds: 200),
      );
      addTearDown(client.close);
      expect(await client.join(room: room, peerId: PeerId.generate()), isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      expect(connector.links, hasLength(1));
      expect(
        events.where((e) => e.type == ServerEventType.clientPingRequest),
        isNotEmpty,
      );
    });

    test('a client starts offline and joins once the host is reachable',
        () async {
      startHost();
      final a = peer();
      a.connector.reachable = false;

      expect(await a.client.join(room: room, peerId: a.peerId), isFalse);
      a.connector.reachable = true;
      await waitInRealTime(() => a.client.connectionStatusValue.isConnected);
      expect(host.peersIn(room), {a.peerId});
    });

    test('join, send and close misuse throws', () async {
      startHost();
      final a = peer();

      expect(() => a.client.send(PeerId.generate(), 'x'), throwsStateError);

      expect(await a.client.join(room: room, peerId: a.peerId), isTrue);
      expect(
        await a.client.join(room: room, peerId: a.peerId),
        isTrue,
        reason: 'the same join again is a no-op',
      );
      expect(
        () => a.client.join(room: 'room-2', peerId: a.peerId),
        throwsStateError,
      );

      final done = Completer<void>();
      a.client.peerEvents.listen(null, onDone: done.complete);
      await a.client.close();
      await a.client.close();
      await done.future;
      expect(
        () => a.client.join(room: room, peerId: a.peerId),
        throwsStateError,
      );
    });

    test('maxPeers below 1 throws', () {
      startHost();
      expect(() => SignalingHost(maxPeers: 0), throwsArgumentError);
    });
  });
}
