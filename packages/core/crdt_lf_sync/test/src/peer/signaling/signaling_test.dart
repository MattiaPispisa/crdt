// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/in_memory_transport.dart';

Future<void> _elapse(Duration duration) => Future<void>.delayed(duration);

/// Lets pass more than a hundred times the longest reconnect delay.
Future<void> _elapsePastReconnects() => _elapse(const Duration(seconds: 5));

/// A signaling client, its connector and what it observed.
class _Peer {
  _Peer(this.client, this.connector, this.peerId) {
    client.peerEvents.listen((event) => _record(events, event));
    client.payloads.listen((payload) => _record(payloads, payload));
    client.errors.listen((error) => _record(errors, error));
  }

  final TransportSignalingClient client;
  final InMemoryConnector connector;
  final PeerId peerId;
  final List<SignalingPeerEvent> events = [];
  final List<SignalingPayload> payloads = [];
  final List<ErrorMessage> errors = [];
  final StreamController<void> _recorded =
      StreamController.broadcast(sync: true);

  void _record<T>(List<T> list, T value) {
    list.add(value);
    _recorded.add(null);
  }

  /// Waits until [done] is true of what was recorded.
  Future<void> until(bool Function() done) => waitFor(_recorded.stream, done);

  /// Waits until [events] holds [event].
  Future<void> sees(SignalingPeerEvent event) =>
      until(() => events.contains(event));

  /// Waits until the client is in [status].
  Future<void> reaches(ConnectionStatus status) => waitFor(
        client.connectionStatus,
        () => client.connectionStatusValue == status,
      );

  /// Waits until a payload arrived.
  Future<void> hears() => until(() => payloads.isNotEmpty);
}

void main() {
  group('Signaling over the in-memory transport', () {
    const room = 'room-1';

    late SignalingHost host;
    late List<_Peer> peers;

    /// A test in fake time, with no peers yet.
    void signalingTest(String description, Future<void> Function() body) {
      test(description, () {
        return inFakeTime(() async {
          peers = [];

          await body();

          for (final peer in peers) {
            await peer.client.close();
          }
          await host.dispose();
        });
      });
    }

    void startHost({int? maxPeers, SignalingAuthorize? authorize}) {
      host = SignalingHost(
        maxPeers: maxPeers ?? SignalingProtocol.defaultMaxPeers,
        authorize: authorize,
      );
    }

    _Peer peer({PeerId? peerId, String? token, Duration? sendDelay}) {
      final connector = InMemoryConnector(
        accept: host.acceptConnection,
        sendDelay: sendDelay,
      );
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

    signalingTest('alone in the room is connected, with no peers', () async {
      startHost();
      final a = await joined();

      expect(a.client.connectionStatusValue, ConnectionStatus.connected);
      expect(a.client.room, room);
      expect(a.client.peerId, a.peerId);
      expect(a.client.peers, isEmpty);
      expect(host.peersIn(room), {a.peerId});
      expect(host.rooms, {room});
    });

    signalingTest(
        'presence: joined lists the peers, the others see join and leave',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();

      expect(b.client.peers, {a.peerId});
      expect(b.events, [SignalingPeerEvent.joined(a.peerId)]);
      await a.sees(SignalingPeerEvent.joined(b.peerId));
      expect(a.events, [SignalingPeerEvent.joined(b.peerId)]);

      final c = await joined();
      expect(c.client.peers, {a.peerId, b.peerId});
      await a.sees(SignalingPeerEvent.joined(c.peerId));

      await b.client.leave();
      expect(b.client.peers, isEmpty);
      expect(b.client.room, isNull);
      expect(b.client.peerId, isNull);
      expect(b.client.connectionStatusValue, ConnectionStatus.disconnected);
      // Its own leave takes the others away.
      await b.sees(SignalingPeerEvent.left(a.peerId));
      await b.sees(SignalingPeerEvent.left(c.peerId));

      await a.sees(SignalingPeerEvent.left(b.peerId));
      await c.sees(SignalingPeerEvent.left(b.peerId));
      expect(a.events.last, SignalingPeerEvent.left(b.peerId));
      expect(c.events.last, SignalingPeerEvent.left(b.peerId));
      expect(host.peersIn(room), {a.peerId, c.peerId});
    });

    signalingTest('another room is another presence', () async {
      startHost();
      final a = await joined();
      final c = await joined();
      await a.sees(SignalingPeerEvent.joined(c.peerId));

      final d = await joined(inRoom: 'room-2');
      expect(d.client.peers, isEmpty);
      expect(a.client.peers, {c.peerId});
    });

    signalingTest(
        'the peer after maxPeers is refused, and joins once one leaves',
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
      await c.reaches(ConnectionStatus.connected);
      expect(host.peersIn(room), contains(c.peerId));
    });

    signalingTest('a join refused by authorize stops the client', () async {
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
      await _elapsePastReconnects();
      expect(bad.connector.links, hasLength(1));
      expect(statuses, [ConnectionStatus.connecting, ConnectionStatus.error]);
      expect(host.peersIn(room), isEmpty);
    });

    signalingTest('a payload reaches only its target, with the sender as from',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();
      final c = await joined();
      await a.sees(SignalingPeerEvent.joined(b.peerId));
      await a.sees(SignalingPeerEvent.joined(c.peerId));

      final received = <List<int>>[];
      c.connector.lastLink.local.incoming.listen(received.add);

      await a.client.send(b.peerId, 'offer');
      await b.hears();
      await pumpEventQueue();

      expect(b.payloads.single.from, a.peerId);
      expect(b.payloads.single.payload, 'offer');
      expect(a.payloads, isEmpty);
      expect(c.payloads, isEmpty);
      expect(received, isEmpty);

      // A peer not in the room: an error, the connection stays up.
      await a.client.send(PeerId.generate(), 'lost');
      await a.until(() => a.errors.isNotEmpty);
      expect(a.errors.single.code, SignalingProtocol.errorPeerNotFound);
      expect(a.client.connectionStatusValue, ConnectionStatus.connected);
      expect(a.client.refusal, isNull);
    });

    signalingTest('the host stop drops every peer; they join again on restart',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();
      await a.sees(SignalingPeerEvent.joined(b.peerId));

      await host.stop();
      expect(host.rooms, isEmpty);
      await a.reaches(ConnectionStatus.reconnecting);
      await b.reaches(ConnectionStatus.reconnecting);
      // The last known peers stay while the client reconnects.
      expect(a.client.peers, {b.peerId});

      expect(await host.start(), isTrue);
      await a.reaches(ConnectionStatus.connected);
      await b.reaches(ConnectionStatus.connected);
      // The first one back learns of the other once that one joins.
      for (final (one, other) in [(a, b), (b, a)]) {
        await waitFor(
          one.client.peerEvents,
          () => one.client.peers.contains(other.peerId),
        );
      }
      expect(host.peersIn(room), {a.peerId, b.peerId});
      expect(a.client.peers, {b.peerId});
      expect(b.client.peers, {a.peerId});
    });

    signalingTest(
        'a client that reconnects joins again; the others see leave and join',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();
      await a.sees(SignalingPeerEvent.joined(b.peerId));
      a.events.clear();

      await a.connector.lastLink.drop();

      await a.reaches(ConnectionStatus.reconnecting);
      await a.reaches(ConnectionStatus.connected);
      await b.until(() => b.events.length >= 3);
      await pumpEventQueue();
      expect(a.connector.links, hasLength(2));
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
      await b.hears();
      expect(b.payloads.single.from, a.peerId);
    });

    signalingTest(
        'a peer that left during a reconnect is reported on the rejoin',
        () async {
      startHost();
      final a = await joined();
      final b = await joined();
      final c = await joined();
      await a.sees(SignalingPeerEvent.joined(b.peerId));
      await a.sees(SignalingPeerEvent.joined(c.peerId));
      a.events.clear();

      await a.connector.goOffline();
      await a.reaches(ConnectionStatus.reconnecting);
      await b.client.leave();
      expect(a.client.peers, {b.peerId, c.peerId});

      a.connector.reachable = true;
      await a.reaches(ConnectionStatus.connected);
      expect(a.client.peers, {c.peerId});
      expect(a.events, [SignalingPeerEvent.left(b.peerId)]);
    });

    signalingTest(
        'the same peer id twice: the newer join wins, the older one stops',
        () async {
      startHost();
      final id = PeerId.generate();
      final other = await joined();
      final first = await joined(peerId: id);
      await other.sees(SignalingPeerEvent.joined(id));
      other.events.clear();

      final second = await joined(peerId: id);
      expect(second.client.peers, {other.peerId});

      await first.reaches(ConnectionStatus.error);
      expect(first.client.refusal?.code, SignalingProtocol.errorPeerReplaced);
      expect(first.client.peers, isEmpty);

      await other.sees(SignalingPeerEvent.joined(id));
      expect(other.events, [
        SignalingPeerEvent.left(id),
        SignalingPeerEvent.joined(id),
      ]);
      expect(host.peersIn(room), {other.peerId, id});

      // The older client does not fight back.
      await _elapsePastReconnects();
      expect(first.connector.links, hasLength(1));
      expect(second.client.connectionStatusValue, ConnectionStatus.connected);

      // A payload for the id reaches the newer connection.
      await other.client.send(id, 'hi');
      await second.hears();
      await pumpEventQueue();
      expect(second.payloads.single.payload, 'hi');
      expect(first.payloads, isEmpty);
    });

    for (final (name, sendDelay, authorizeDelay) in [
      ('arrives', const Duration(milliseconds: 50), Duration.zero),
      ('is authorized', null, const Duration(milliseconds: 50)),
    ]) {
      signalingTest(
          'the same peer id twice: the newer connection stays when the join of '
          'the older one $name later', () async {
        startHost(
          authorize: (room, peerId, token) async {
            if (token == 'older') {
              await _elapse(authorizeDelay);
            }
            return true;
          },
        );
        final id = PeerId.generate();
        final other = await joined();
        final older = peer(peerId: id, token: 'older', sendDelay: sendDelay);
        final olderJoined = older.client.join(room: room, peerId: id);
        await _elapse(const Duration(milliseconds: 10));
        final newer = await joined(peerId: id);

        expect(await olderJoined, isFalse);
        expect(older.client.refusal?.code, SignalingProtocol.errorPeerReplaced);
        await _elapsePastReconnects();
        expect(older.connector.links, hasLength(1));
        expect(newer.client.connectionStatusValue, ConnectionStatus.connected);
        expect(newer.errors, isEmpty);
        expect(other.events, [SignalingPeerEvent.joined(id)]);

        await other.client.send(id, 'hi');
        await newer.hears();
      });
    }

    signalingTest('join again clears the refusal and takes the id back',
        () async {
      startHost();
      final id = PeerId.generate();
      final first = await joined(peerId: id);
      final second = await joined(peerId: id);
      await first.reaches(ConnectionStatus.error);

      expect(await first.client.join(room: room, peerId: id), isTrue);
      expect(first.client.refusal, isNull);
      await second.reaches(ConnectionStatus.error);
      expect(second.client.refusal?.code, SignalingProtocol.errorPeerReplaced);
    });

    signalingTest('pings keep the client connected', () async {
      startHost();
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);

      final connector = InMemoryConnector(accept: host.acceptConnection);
      final client = TransportSignalingClient(
        connector: connector,
        pingInterval: const Duration(milliseconds: 20),
        pingTimeout: const Duration(milliseconds: 200),
      );
      expect(await client.join(room: room, peerId: PeerId.generate()), isTrue);

      // Many times the timeout.
      await _elapse(const Duration(seconds: 5));
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      expect(connector.links, hasLength(1));
      expect(
        events.where((e) => e.type == ServerEventType.clientPingRequest),
        isNotEmpty,
      );
      await client.close();
    });

    signalingTest(
        'a client starts offline and joins once the host is reachable',
        () async {
      startHost();
      final a = peer();
      a.connector.reachable = false;

      expect(await a.client.join(room: room, peerId: a.peerId), isFalse);
      a.connector.reachable = true;
      await a.reaches(ConnectionStatus.connected);
      expect(host.peersIn(room), {a.peerId});
    });

    signalingTest('join, send and close misuse throws', () async {
      startHost();
      final a = peer();

      expect(() => a.client.send(PeerId.generate(), 'x'), throwsStateError);

      expect(await a.client.join(room: room, peerId: a.peerId), isTrue);
      expect(
        await a.client.join(room: room, peerId: a.peerId),
        isTrue,
        reason: 'the same join again is a no-op',
      );
      expect(a.connector.links, hasLength(1));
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
  });
}
