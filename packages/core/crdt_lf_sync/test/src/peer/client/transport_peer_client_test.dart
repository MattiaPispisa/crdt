// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/replica.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:persistence_conformance/persistence_conformance.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/in_memory_peer_network.dart';
import '../../utils/in_memory_transport.dart';
import '../../utils/peer_ids.dart';
import '../../utils/recording_plugin.dart';

const _room = 'doc-1';

CRDTFugueTextHandler _textOf(CRDTDocument document) =>
    document.handler(CRDTFugueTextHandler.spec, 'text');

/// The text of a document that holds every change of [documents].
String _merged(List<CRDTDocument> documents) {
  final reference = CRDTDocument(documentId: _room, peerId: testPeerId(999))
    ..importChanges([
      for (final document in documents) ...document.exportChanges(),
    ]);
  final text = _textOf(reference).value;
  reference.dispose();
  return text;
}

/// Lets [duration] of fake time pass; by default, enough for what needs no
/// long timer.
Future<void> _elapse([Duration duration = const Duration(milliseconds: 20)]) =>
    Future<void>.delayed(duration);

/// Lets pass more than ten times the longest redial delay.
Future<void> _elapsePastRedials() => _elapse(const Duration(seconds: 5));

/// A [SignalingChannel] driven by the test.
class _FakeSignaling implements SignalingChannel {
  _FakeSignaling({required this.log, this.joinStatus});

  final List<String> log;
  final ConnectionStatus? joinStatus;

  /// When set, [leave] waits for it.
  Completer<void>? leaveGate;
  bool leaving = false;
  final StreamController<ConnectionStatus> _status =
      StreamController.broadcast();
  final StreamController<SignalingPeerEvent> _peerEvents =
      StreamController.broadcast();
  final StreamController<SyncFault> _faults = StreamController.broadcast();
  final Set<PeerId> _peers = {};

  @override
  ConnectionStatus connectionStatusValue = ConnectionStatus.disconnected;

  @override
  ErrorMessage? refusal;

  @override
  String? room;

  @override
  PeerId? peerId;

  void _set(ConnectionStatus status) {
    connectionStatusValue = status;
    _status.add(status);
  }

  void addPeer(PeerId peer) {
    _peers.add(peer);
    _peerEvents.add(SignalingPeerEvent.joined(peer));
  }

  void removePeer(PeerId peer) {
    _peers.remove(peer);
    _peerEvents.add(SignalingPeerEvent.left(peer));
  }

  void fault() => _faults.add(
        const SyncFault(
          reason: 'signaling',
          error: 'down',
          kind: SyncFaultKind.connection,
        ),
      );

  @override
  Stream<ConnectionStatus> get connectionStatus => _status.stream;

  @override
  Set<PeerId> get peers => Set.unmodifiable(_peers);

  @override
  Stream<SignalingPeerEvent> get peerEvents => _peerEvents.stream;

  @override
  Stream<SignalingPayload> get payloads => const Stream.empty();

  @override
  Stream<ErrorMessage> get errors => const Stream.empty();

  @override
  Stream<SyncFault> get faults => _faults.stream;

  @override
  Future<bool> join({required String room, required PeerId peerId}) async {
    this.room = room;
    this.peerId = peerId;
    final status = joinStatus ?? ConnectionStatus.connected;
    if (status.isUnsupported) {
      refusal = ErrorMessage(
        documentId: room,
        code: Protocol.errorUnsupportedProtocolVersion,
        message: 'old host',
      );
    }
    _set(status);
    return status.isConnected;
  }

  @override
  Future<void> send(PeerId to, String payload) async {}

  @override
  Future<void> leave() async {
    leaving = true;
    await leaveGate?.future;
    leaving = false;
    _set(ConnectionStatus.disconnected);
  }

  @override
  Future<void> close() async {
    log.add('signaling');
    await _status.close();
    await _peerEvents.close();
    await _faults.close();
  }
}

/// Logs [close], with the links still open at that time.
class _LoggingConnector implements PeerConnector {
  _LoggingConnector(this._inner, this.log, this.openLinks);

  final PeerConnector _inner;
  final List<String> log;
  final int Function() openLinks;

  @override
  Future<TransportConnection> dial(PeerId peerId) => _inner.dial(peerId);

  @override
  Stream<IncomingPeerConnection> get incoming => _inner.incoming;

  @override
  Stream<SyncFault> get faults => _inner.faults;

  @override
  Future<void> close() {
    log.add('connector (open links: ${openLinks()})');
    return _inner.close();
  }
}

/// A [PeerConnector] whose dials complete when the test completes them.
class _HeldConnector implements PeerConnector {
  final List<Completer<TransportConnection>> dials = [];
  final StreamController<IncomingPeerConnection> _incoming =
      StreamController.broadcast();
  final StreamController<SyncFault> _faults = StreamController.broadcast();

  void fault() => _faults.add(
        const SyncFault(
          reason: 'connector',
          error: 'refused',
          kind: SyncFaultKind.connection,
        ),
      );

  @override
  Future<TransportConnection> dial(PeerId peerId) {
    final dial = Completer<TransportConnection>();
    dials.add(dial);
    return dial.future;
  }

  @override
  Stream<IncomingPeerConnection> get incoming => _incoming.stream;

  @override
  Stream<SyncFault> get faults => _faults.stream;

  @override
  Future<void> close() async {
    await _incoming.close();
    await _faults.close();
  }
}

/// A [TransportConnection] whose close waits for [closeGate].
class _SlowClosingConnection implements TransportConnection {
  _SlowClosingConnection(this._inner);

  final TransportConnection _inner;
  final Completer<void> closeGate = Completer<void>();
  bool closing = false;

  @override
  Stream<List<int>> get incoming => _inner.incoming;

  @override
  bool get isConnected => _inner.isConnected;

  @override
  Future<void> send(List<int> data) => _inner.send(data);

  @override
  Future<void> close() async {
    closing = true;
    await closeGate.future;
    await _inner.close();
  }
}

/// Throws on the first [failures] checks, then accepts every peer.
class _FlakyAuthenticator implements PeerAuthenticator {
  _FlakyAuthenticator({required this.failures});

  int failures;

  @override
  Future<Map<String, dynamic>?> credentials(PeerAuthContext context) async =>
      null;

  @override
  Future<bool> accept(
    PeerAuthContext context,
    Map<String, dynamic>? credentials,
  ) async {
    if (failures > 0) {
      failures--;
      throw StateError('the key store is not ready');
    }
    return true;
  }
}

/// Never answers whether it accepts a peer.
class _SilentAuthenticator implements PeerAuthenticator {
  @override
  Future<Map<String, dynamic>?> credentials(PeerAuthContext context) async =>
      null;

  @override
  Future<bool> accept(
    PeerAuthContext context,
    Map<String, dynamic>? credentials,
  ) =>
      Completer<bool>().future;
}

/// Sends a hello of more than 8000 bytes, and accepts a peer once [answer]
/// completes.
class _LargeHelloAuthenticator implements PeerAuthenticator {
  final Completer<bool> answer = Completer<bool>();
  bool asked = false;

  @override
  Future<Map<String, dynamic>?> credentials(PeerAuthContext context) async =>
      {'proof': 'x' * 8000};

  @override
  Future<bool> accept(
    PeerAuthContext context,
    Map<String, dynamic>? credentials,
  ) {
    asked = true;
    return answer.future;
  }
}

/// A peer: its document, its client and what the client reported.
class _Node {
  _Node(this.client, this.signaling) {
    client.peers.listen(peerUpdates.add);
    client.connectionStatus.listen(statuses.add);
    client.faults.listen(faults.add);
  }

  final TransportPeerClient client;
  final TransportSignalingClient? signaling;
  final List<Set<PeerId>> peerUpdates = [];
  final List<ConnectionStatus> statuses = [];
  final List<SyncFault> faults = [];

  CRDTDocument get document => client.document;
  PeerId get id => document.peerId;
  CRDTFugueTextHandler get text => _textOf(document);

  /// Waits until the open links are the ones to [others].
  Future<void> linkedTo(Iterable<_Node> others) async {
    final expected = equals({for (final other in others) other.id});
    if (!expected.matches(client.peersValue, {})) {
      await client.peers.firstWhere((peers) => expected.matches(peers, {}));
    }
  }
}

/// Waits until [a] and [b] are linked to each other, and to no other peer.
Future<void> _linked(_Node a, _Node b) async {
  await a.linkedTo([b]);
  await b.linkedTo([a]);
}

ClientAwarenessPlugin _awareness(String name) => ClientAwarenessPlugin(
      initialMetadata: {'name': name, 'color': 'color of $name'},
      throttleDuration: const Duration(milliseconds: 5),
    );

/// What [plugin] knows of each peer, by peer id.
Map<String, Map<String, dynamic>> _seenBy(ClientAwarenessPlugin plugin) => {
      for (final MapEntry(:key, :value) in plugin.awareness.states.entries)
        key: value.metadata,
    };

void main() {
  group('TransportPeerClient', () {
    late SignalingHost host;
    late InMemoryPeerNetwork network;
    late List<_Node> nodes;
    late List<InMemoryConnector> signalingConnectors;
    late List<CRDTDocument> documents;

    /// A test in fake time, on an empty [host] and [network].
    void peerTest(String description, FutureOr<void> Function() body) {
      test(description, () {
        return inFakeTime(() async {
          host = SignalingHost();
          network = InMemoryPeerNetwork();
          nodes = [];
          signalingConnectors = [];
          documents = [];

          await body();

          for (final node in nodes) {
            node.client.dispose();
          }
          await _elapse();
          await host.dispose();
          for (final document in documents) {
            document.dispose();
          }
        });
      });
    }

    TransportSignalingClient signalingClient() {
      final connector = InMemoryConnector(accept: host.acceptConnection);
      signalingConnectors.add(connector);
      return TransportSignalingClient(
        connector: connector,
        reconnectBaseDelay: const Duration(milliseconds: 10),
        reconnectMaxDelay: const Duration(milliseconds: 40),
        reconnectJitter: Duration.zero,
      );
    }

    TransportPeerClient peerClient(
      CRDTDocument document, {
      SignalingChannel? signaling,
      PeerConnector? connector,
      PeerAuthenticator? authenticator,
      DocumentCapabilities? capabilities,
      Duration? handshakeTimeout,
      Duration? dialTimeout,
      Duration? reconnectBaseDelay,
      int? maxFrameSize,
      int? maxMessageSize,
      List<ClientSyncPlugin>? plugins,
    }) {
      return TransportPeerClient(
        document: document,
        signaling: signaling ?? signalingClient(),
        connector: connector ?? network.connectorFor(document.peerId),
        authenticator: authenticator,
        capabilities: capabilities,
        handshakeTimeout: handshakeTimeout ?? const Duration(milliseconds: 500),
        pingInterval: const Duration(milliseconds: 30),
        pingTimeout: const Duration(seconds: 1),
        dialTimeout: dialTimeout,
        reconnectBaseDelay:
            reconnectBaseDelay ?? const Duration(milliseconds: 10),
        reconnectMaxDelay: const Duration(milliseconds: 400),
        reconnectJitter: Duration.zero,
        maxFrameSize: maxFrameSize,
        maxMessageSize: maxMessageSize,
        plugins: plugins,
      );
    }

    CRDTDocument doc(int n) {
      final document = CRDTDocument(documentId: _room, peerId: testPeerId(n));
      documents.add(document);
      return document;
    }

    _Node node(
      int n, {
      CRDTDocument? document,
      PeerAuthenticator? authenticator,
      DocumentCapabilities? capabilities,
      Duration? handshakeTimeout,
      Duration? dialTimeout,
      Duration? reconnectBaseDelay,
      int? maxFrameSize,
      int? maxMessageSize,
      List<ClientSyncPlugin>? plugins,
    }) {
      final signaling = signalingClient();
      final client = peerClient(
        document ?? doc(n),
        signaling: signaling,
        authenticator: authenticator,
        capabilities: capabilities,
        handshakeTimeout: handshakeTimeout,
        dialTimeout: dialTimeout,
        reconnectBaseDelay: reconnectBaseDelay,
        maxFrameSize: maxFrameSize,
        maxMessageSize: maxMessageSize,
        plugins: plugins,
      );
      final created = _Node(client, signaling);
      nodes.add(created);
      return created;
    }

    Future<_Node> joined(
      int n, {
      CRDTDocument? document,
      List<ClientSyncPlugin>? plugins,
    }) async {
      final created = node(n, document: document, plugins: plugins);
      expect(await created.client.connect(), isTrue);
      return created;
    }

    peerTest('alone in the room is connected, with no peers', () async {
      final a = await joined(1);

      expect(a.client.connectionStatusValue, ConnectionStatus.connected);
      await _elapsePastRedials();
      expect(a.client.connectionStatusValue, ConnectionStatus.connected);
      expect(
        a.statuses,
        [ConnectionStatus.connecting, ConnectionStatus.connected],
      );
      expect(a.client.peersValue, isEmpty);
      expect(a.client.incompatibility, isNull);
      expect(host.peersIn(_room), {a.id});
    });

    for (final count in [3, 8]) {
      peerTest('$count peers converge, one link per pair, the lower one dials',
          () async {
        final group = <_Node>[];
        // Joined in a shuffled order, so dialers join before and after.
        for (final n in [3, 1, 8, 5, 2, 7, 4, 6].where((n) => n <= count)) {
          final peer = node(n);
          peer.text.insert(0, 'p$n ');
          group.add(peer);
        }
        final expected = _merged([for (final peer in group) peer.document]);
        await Future.wait([for (final peer in group) peer.client.connect()]);

        await Future.wait([
          for (final peer in group)
            peer.linkedTo(group.where((other) => other != peer)),
        ]);
        await _elapse();
        for (final peer in group) {
          expect(peer.text.value, expected);
        }

        for (final a in group) {
          for (final b in group) {
            if (a.id.compareTo(b.id) < 0) {
              expect(network.dialsBetween(b.id, a.id), 0);
              expect(network.openBetween(a.id, b.id), hasLength(1));
            }
          }
        }

        // Live edits reach everyone.
        group.last.text.insert(0, '!');
        await _elapse();
        for (final peer in group) {
          expect(peer.text.value, '!$expected');
        }
      });
    }

    peerTest('a late joiner gets the state of the room', () async {
      final a = await joined(1);
      final b = await joined(2);
      a.text.insert(0, 'from a');
      await _elapse();
      expect(b.text.value, 'from a');
      b.text.insert(6, ', from b');
      await _elapse();
      expect(a.text.value, 'from a, from b');

      final c = await joined(3);
      await _elapse();
      expect(c.text.value, 'from a, from b');
      expect(c.client.peersValue, {a.id, b.id});
    });

    for (final (leaver, stayer) in [(2, 1), (1, 2)]) {
      peerTest(
          'a peer that leaves and comes back catches up '
          '(${leaver < stayer ? 'it dials' : 'it is dialed'})', () async {
        final stay = await joined(stayer);
        final leave = await joined(leaver);
        await _linked(stay, leave);

        await leave.client.disconnect();
        expect(
          leave.client.connectionStatusValue,
          ConnectionStatus.disconnected,
        );
        expect(leave.client.peersValue, isEmpty);
        await stay.linkedTo([]);

        stay.text.insert(0, 'online ');
        leave.text.insert(0, 'offline ');
        final expected = _merged([stay.document, leave.document]);
        expect(await leave.client.connect(), isTrue);
        await _linked(stay, leave);
        await _elapse();
        expect(leave.text.value, expected);
        expect(stay.text.value, expected);
        expect(expected, hasLength(15));
      });
    }

    peerTest(
        'a missing link (partial mesh) closes by the ping through a third '
        'peer', () async {
      network.block(testPeerId(1), testPeerId(3));
      final a = await joined(1);
      final b = await joined(2);
      final c = await joined(3);
      await Future.wait([
        a.linkedTo([b]),
        b.linkedTo([a, c]),
        c.linkedTo([b]),
      ]);

      a.text.insert(0, 'from a');
      // The ping interval is 30 ms.
      await _elapse(const Duration(milliseconds: 50));
      expect(c.text.value, 'from a');
      c.text.insert(6, ', from c');
      await _elapse(const Duration(milliseconds: 50));
      expect(a.text.value, 'from a, from c');

      expect(a.client.peersValue, {b.id});
      expect(c.client.peersValue, {b.id});
      expect(network.openBetween(a.id, c.id), isEmpty);
    });

    peerTest('a dropped link is dialed again by the lower peer', () async {
      final a = await joined(1);
      final b = await joined(2);
      await _linked(a, b);

      await network.cut(a.id, b.id);
      await _elapse();
      await _linked(a, b);
      expect(network.dialsBetween(a.id, b.id), 2);
      expect(network.dialsBetween(b.id, a.id), 0);
      expect(a.peerUpdates, [
        {b.id},
        <PeerId>{},
        {b.id},
      ]);

      b.text.insert(0, 'after the cut');
      await _elapse();
      expect(a.text.value, 'after the cut');
    });

    peerTest('a peer that left is not dialed again', () async {
      // The leave arrives well before the first redial.
      final a = node(1, reconnectBaseDelay: const Duration(milliseconds: 200));
      await a.client.connect();
      final b = await joined(2);
      await _linked(a, b);

      await b.client.disconnect();
      await a.linkedTo([]);
      expect(host.peersIn(_room), {a.id});

      await _elapsePastRedials();
      expect(network.attemptsBetween(a.id, b.id), 1);
      expect(network.openBetween(a.id, b.id), isEmpty);
    });

    peerTest('a redial stops when the peer leaves', () async {
      network.block(testPeerId(1), testPeerId(2));
      final a = await joined(1);
      final b = await joined(2);
      await _elapse();
      expect(network.attemptsBetween(a.id, b.id), greaterThan(1));

      await b.client.disconnect();
      final attempts = network.attemptsBetween(a.id, b.id);
      await _elapsePastRedials();
      expect(network.attemptsBetween(a.id, b.id), attempts);
    });

    peerTest('a link outlives a signaling outage, and is not dialed again then',
        () async {
      final a = await joined(1);
      final b = await joined(2);
      await _linked(a, b);

      await signalingConnectors[1].goOffline();
      await _elapse();
      expect(host.peersIn(_room), {a.id});
      expect(a.client.peersValue, {b.id});
      expect(b.client.connectionStatusValue, isNot(ConnectionStatus.connected));
      b.text.insert(0, 'still linked');
      await _elapse();
      expect(a.text.value, 'still linked');

      await network.cut(a.id, b.id);
      await a.linkedTo([]);
      await _elapsePastRedials();
      expect(network.attemptsBetween(a.id, b.id), 1);
    });

    peerTest('a peer that joins again replaces its stale link', () async {
      final a = await joined(1);
      final b = await joined(2);
      await _linked(a, b);

      // b's signaling drops and joins again: a sees it leave and come back,
      // while the old link still looks open.
      await signalingConnectors[1].lastLink.drop();
      await _elapse();
      await _linked(a, b);
      expect(network.dialsBetween(a.id, b.id), 2);
      expect(network.openBetween(a.id, b.id), hasLength(1));

      a.text.insert(0, 'on the new link');
      await _elapse();
      expect(b.text.value, 'on the new link');
    });

    peerTest('a peer that joins again loses its stale link before the new dial',
        () async {
      final connector = _HeldConnector();
      final signaling = _FakeSignaling(log: []);
      final a = _Node(
        peerClient(doc(1), signaling: signaling, connector: connector),
        null,
      );
      nodes.add(a);
      await a.client.connect();
      signaling.addPeer(testPeerId(2));
      await _elapse();
      final pipe = InMemoryLink();
      final link = PeerLink(connection: pipe.remote, document: doc(2));
      connector.dials.single.complete(pipe.local);
      expect(await link.open(), isTrue);
      await _elapse();
      expect(a.client.peersValue, {testPeerId(2)});

      signaling
        ..removePeer(testPeerId(2))
        ..addPeer(testPeerId(2));
      await _elapse();

      expect(connector.dials, hasLength(2));
      expect(pipe.local.isConnected, isFalse);
      expect(a.client.peersValue, isEmpty);
    });

    peerTest('a connect made while disconnect runs stays in the room',
        () async {
      final a = await joined(1);
      final b = await joined(2);
      await _linked(a, b);

      final leaving = a.client.disconnect();
      expect(await a.client.connect(), isTrue);
      await leaving;

      expect(a.client.connectionStatusValue, ConnectionStatus.connected);
      expect(host.peersIn(_room), contains(a.id));
      await a.linkedTo([b]);
    });

    peerTest(
        'a connect made while the room is being left joins after the leave',
        () async {
      final signaling = _FakeSignaling(log: [])..leaveGate = Completer<void>();
      final client = peerClient(doc(1), signaling: signaling);
      nodes.add(_Node(client, null));
      await client.connect();

      final leaving = client.disconnect();
      await _elapse();
      expect(signaling.leaving, isTrue);
      final joining = client.connect();
      signaling.leaveGate!.complete();
      await leaving;

      expect(await joining, isTrue);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
    });

    peerTest('a peer whose authenticator throws is dialed again', () async {
      final a = await joined(1);
      final b = node(2, authenticator: _FlakyAuthenticator(failures: 1));
      await b.client.connect();

      await _elapse();
      await _linked(a, b);
      expect(network.dialsBetween(a.id, b.id), 2);
      expect(b.client.lastFault!.reason, 'authenticate the peer');
    });

    for (final (sender, receiver) in [(1, 2), (2, 1)]) {
      for (final slowAccept in [false, true]) {
        peerTest(
            'a hello too large from the peer that '
            '${sender < receiver ? 'dials' : 'is dialed'} is not dialed again'
            '${slowAccept ? ', also while its accept runs' : ''}', () async {
          final authenticator = _LargeHelloAuthenticator();
          if (!slowAccept) {
            authenticator.answer.complete(true);
          }
          final large = node(
            sender,
            authenticator: authenticator,
            maxFrameSize: 1024,
          );
          final small = node(receiver, maxMessageSize: 4096);
          await large.client.connect();
          await small.client.connect();

          await _elapsePastRedials();
          expect(network.attempts, [(testPeerId(1), testPeerId(2))]);
          expect(network.openBetween(large.id, small.id), isEmpty);
          for (final client in [large.client, small.client]) {
            expect(client.lastFault?.reason, contains('maxMessageSize'));
            expect(client.peersValue, isEmpty);
            expect(client.connectionStatusValue, ConnectionStatus.connected);
          }
          if (slowAccept) {
            authenticator.answer.complete(true);
          }
        });
      }
    }

    peerTest('a stale connection does not close the open link', () async {
      final a = await joined(1);
      final b = await joined(2);
      await _linked(a, b);

      // Says it comes from a, and never sends a hello.
      final stale = await network.connectorFor(a.id).dial(b.id);
      await _elapse();
      expect(stale.isConnected, isTrue);
      // The hello timeout is 500 ms.
      await _elapse(const Duration(milliseconds: 500));
      expect(stale.isConnected, isFalse);

      expect(b.peerUpdates, [
        {a.id},
      ]);
      expect(a.peerUpdates, [
        {b.id},
      ]);
      a.text.insert(0, 'still linked');
      await _elapse();
      expect(b.text.value, 'still linked');
    });

    peerTest(
        'a second incoming connection closes the first, still without a hello',
        () async {
      final b = await joined(2);
      final connector = network.connectorFor(testPeerId(1));
      final first = await connector.dial(b.id);
      await _elapse();
      expect(first.isConnected, isTrue);

      final second = await connector.dial(b.id);
      await _elapse();
      expect(first.isConnected, isFalse);
      expect(second.isConnected, isTrue);

      final link = PeerLink(connection: second, document: doc(1));
      expect(await link.open(), isTrue);
      await _elapse();
      expect(b.peerUpdates, [
        {testPeerId(1)},
      ]);
      expect(b.faults, isEmpty);
      await link.close();
    });

    peerTest('a connection from a higher peer is closed: the lower one dials',
        () async {
      final a = await joined(1);
      final intruder = network.connectorFor(testPeerId(5));

      final connection = await intruder.dial(a.id);
      // Closed at once, not after the 500 ms hello timeout.
      await _elapse();
      expect(connection.isConnected, isFalse);
      expect(a.client.peersValue, isEmpty);
    });

    peerTest(
        'a connection whose hello names another peer is refused before the '
        'state, a fault', () async {
      final a = await joined(2);
      a.text.insert(0, 'private');
      final other = doc(7);
      final connection = await network.connectorFor(testPeerId(1)).dial(a.id);
      final link = PeerLink(connection: connection, document: other);

      unawaited(link.open());

      await link.done;
      expect(link.refusal!.code, PeerProtocol.errorPeerRefused);
      expect(_textOf(other).value, isEmpty);
      expect(a.client.lastFault!.reason, 'check the peer of a link');
      expect(a.client.peersValue, isEmpty);
    });

    peerTest('a dial that never completes times out and is tried again',
        () async {
      network.hang(testPeerId(1), testPeerId(2));
      final a = node(1, dialTimeout: const Duration(milliseconds: 50));
      await a.client.connect();
      final b = await joined(2);

      await _elapse(const Duration(milliseconds: 40));
      expect(network.attemptsBetween(a.id, b.id), 1);
      // The timeout, then the redial.
      await _elapse(const Duration(milliseconds: 40));
      expect(network.attemptsBetween(a.id, b.id), 2);
      expect(a.client.peersValue, isEmpty);
      final fault = a.faults.first;
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, isA<TimeoutException>());
      expect(fault.reason, contains('${b.id}'));
      expect(fault.stackTrace, isNotNull);

      network.unhang(a.id, b.id);
      await a.linkedTo([b]);
    });

    /// A client whose first dial timed out, and its connector.
    Future<(_Node, _HeldConnector)> timedOutDial() async {
      final connector = _HeldConnector();
      final a = _Node(
        peerClient(
          doc(1),
          connector: connector,
          dialTimeout: const Duration(milliseconds: 50),
        ),
        null,
      );
      nodes.add(a);
      await a.client.connect();
      await joined(2);
      await _elapse(const Duration(milliseconds: 80));
      expect(connector.dials, hasLength(2));
      return (a, connector);
    }

    peerTest('a dial that completes after its timeout is closed', () async {
      final (a, connector) = await timedOutDial();

      final late = InMemoryLink().local;
      connector.dials.first.complete(late);
      await _elapse();
      expect(late.isConnected, isFalse);
      expect(a.client.peersValue, isEmpty);
    });

    peerTest('a dial that fails after its timeout is no second fault',
        () async {
      final (a, connector) = await timedOutDial();

      // An error that nothing handles would fail the test.
      connector.dials.first.completeError(StateError('late'));
      await _elapse();
      expect(a.faults.single.error, isA<TimeoutException>());
    });

    /// The milliseconds between each dial and the next one, from the dial
    /// number [from].
    List<int> waits([int from = 0]) => [
          for (var i = from + 1; i < network.attemptTimes.length; i++)
            network.attemptTimes[i]
                .difference(network.attemptTimes[i - 1])
                .inMilliseconds,
        ];

    peerTest('redials wait longer each time, up to the maximum', () async {
      final a = node(1);
      final b = node(2);
      network.block(a.id, b.id);
      await a.client.connect();
      await b.client.connect();

      await _elapse(const Duration(milliseconds: 1500));
      expect(waits(), [10, 20, 40, 80, 160, 320, 400, 400]);
    });

    for (final (name, openFor, expected) in [
      // The longest wait is 400 ms.
      ('shorter than the longest wait goes on with the', 350, [40, 80, 160]),
      ('as long as the longest wait starts again from the', 400, [10, 20, 40]),
    ]) {
      peerTest('a link $name backoff', () async {
        final a = node(1);
        final b = node(2);
        network.block(a.id, b.id);
        await a.client.connect();
        await b.client.connect();
        await _elapse();
        network.unblock(a.id, b.id);
        await _linked(a, b);
        expect(waits(), [10, 20]);

        await _elapse(Duration(milliseconds: openFor));
        network.block(a.id, b.id);
        final dials = network.attempts.length;
        final cutAt = clock.now();
        await network.cut(a.id, b.id);
        await _elapse(const Duration(milliseconds: 300));

        final firstWait = network.attemptTimes[dials].difference(cutAt);
        expect(
          [firstWait.inMilliseconds, ...waits(dials)].take(3),
          expected,
        );
      });
    }

    for (final (side, n, closeTurn) in [('dials', 1, 0), ('is dialed', 2, 1)]) {
      for (final (name, wait, authenticator) in [
        ('throws on accept', 0, () => _FlakyAuthenticator(failures: 1000000)),
        ('times out the handshake', 100, _SilentAuthenticator.new),
      ]) {
        peerTest('redials wait longer when the peer that $side $name',
            () async {
          _Node peer(int id) => node(
                id,
                authenticator: id == n ? authenticator() : null,
                handshakeTimeout: Duration(milliseconds: id == n ? 100 : 500),
              );
          final a = peer(1);
          final b = peer(2);
          await a.client.connect();
          await b.client.connect();

          await _elapse(const Duration(seconds: 20));
          expect(
            waits().take(8),
            [10, 20, 40, 80, 160, 320, 400, 400]
                .map((ms) => ms + wait + closeTurn),
          );
          expect(network.attempts, hasLength(lessThan(60)));
        });
      }
    }

    peerTest('a dial that completes after disconnect is closed', () async {
      final connector = _HeldConnector();
      final a = _Node(peerClient(doc(1), connector: connector), null);
      nodes.add(a);
      await a.client.connect();
      await joined(2);
      await _elapse();

      await a.client.disconnect();
      final late = InMemoryLink().local;
      connector.dials.single.complete(late);
      await _elapse();
      expect(late.isConnected, isFalse);
      expect(a.client.peersValue, isEmpty);
    });

    peerTest('a disconnect while the room is being joined wins', () async {
      final accepted = Completer<bool>();
      host = SignalingHost(
        authorize: (_, peer, __) async =>
            peer != testPeerId(1) || await accepted.future,
      );
      final b = await joined(2);
      final a = node(1);
      final joining = a.client.connect();
      await _elapse();
      expect(a.client.connectionStatusValue, ConnectionStatus.connecting);

      await a.client.disconnect();
      accepted.complete(true);
      expect(await joining, isFalse);
      await _elapsePastRedials();
      expect(a.client.connectionStatusValue, ConnectionStatus.disconnected);
      expect(host.peersIn(_room), {b.id});
      expect(network.attempts, isEmpty);
      expect(a.faults, isEmpty);

      expect(await a.client.connect(), isTrue);
      await _linked(a, b);
    });

    peerTest(
        'a peer that cannot read the document gets incompatibility, the '
        'others keep syncing, no dial again', () async {
      final a = await joined(1);
      CRDTListHandler<String>(a.document, 'list', handlerType: 'todos')
          .insert(0, 'milk');
      final b = node(
        2,
        capabilities: DocumentCapabilities({
          'notes': const HandlerFormats(operationKinds: {0}),
        }),
      );
      await b.client.connect();
      final c = await joined(3);

      await _elapse();
      expect(b.client.incompatibility!.isMissingOperationKinds, isTrue);
      expect(b.client.connectionStatusValue, ConnectionStatus.connected);
      expect(a.client.incompatibility, isNull);

      final listC = CRDTListHandler<String>(
        c.document,
        'list',
        handlerType: 'todos',
      );
      expect(listC.value, ['milk']);

      await _elapsePastRedials();
      expect(network.attemptsBetween(a.id, b.id), 1);
      expect(a.client.peersValue, {c.id});
    });

    peerTest('a fault of a link reaches the client', () async {
      final a = node(1);
      final b = node(2);
      a.text.insert(0, 'apple');
      a.document.takeSnapshot();
      b.text.insert(0, 'berry');
      b.document.takeSnapshot();

      await a.client.connect();
      await b.client.connect();

      await _elapse();
      final fault = a.faults.single;
      expect(fault.kind, SyncFaultKind.refusal);
      expect(fault.error, isA<ConcurrentSnapshotException>());
      expect(a.client.lastFault, same(fault));
    });

    group('faults', () {
      peerTest('each failed dial is one, and names the peer', () async {
        network.block(testPeerId(1), testPeerId(2));
        final a = await joined(1);
        final b = await joined(2);
        await _elapse(const Duration(milliseconds: 100));
        expect(network.attemptsBetween(a.id, b.id), greaterThan(2));
        await a.client.disconnect();

        expect(a.faults, hasLength(network.attemptsBetween(a.id, b.id)));
        for (final fault in a.faults) {
          expect(fault.kind, SyncFaultKind.connection);
          expect(fault.error, isA<StateError>());
          expect(fault.reason, contains('${b.id}'));
        }
        // Only the lower peer dials.
        expect(b.faults, isEmpty);
      });

      /// A client on a [_FakeSignaling] and a [_HeldConnector].
      ({_Node node, _FakeSignaling signaling, _HeldConnector connector}) held({
        PeerAuthenticator? authenticator,
      }) {
        final signaling = _FakeSignaling(log: []);
        final connector = _HeldConnector();
        final held = _Node(
          peerClient(
            doc(1),
            signaling: signaling,
            connector: connector,
            authenticator: authenticator,
          ),
          null,
        );
        nodes.add(held);
        return (node: held, signaling: signaling, connector: connector);
      }

      peerTest('a dial that fails after the peer left is none', () async {
        final (:node, :signaling, :connector) = held();
        await node.client.connect();
        signaling.addPeer(testPeerId(2));
        await _elapse();

        signaling.removePeer(testPeerId(2));
        await pumpEventQueue();
        connector.dials.single.completeError(StateError('gone'));
        await pumpEventQueue();
        expect(node.faults, isEmpty);
      });

      peerTest(
          'with the signaling down, only its faults arrive, not the redials',
          () async {
        final a = await joined(1);
        final b = await joined(2);
        await _linked(a, b);

        network.block(a.id, b.id);
        await signalingConnectors.first.goOffline();
        await a.client.faults.first;
        final attempts = network.attemptsBetween(a.id, b.id);
        await network.cut(a.id, b.id);
        await _elapse(const Duration(milliseconds: 100));
        expect(
          network.attemptsBetween(a.id, b.id),
          greaterThan(attempts + 2),
        );

        expect(a.faults.length, greaterThan(1));
        for (final fault in a.faults) {
          expect(fault.kind, SyncFaultKind.connection);
          expect(fault.reason, startsWith('The connection'));
        }
      });

      peerTest('a message it cannot encode is one with two peers, links open',
          () async {
        final a = await joined(1);
        final b = await joined(2);
        final c = await joined(3);
        await a.linkedTo([b, c]);

        await expectLater(
          a.client.sendMessage(
            const AwarenessUpdateMessage(
              documentId: _room,
              state: ClientAwareness(
                clientId: 'a',
                metadata: {'token': 'secret'},
              ),
            ),
          ),
          throwsStateError,
        );
        await _elapse();

        expect(a.faults.single.kind, SyncFaultKind.data);
        expect('${a.faults.single}', isNot(contains('secret')));
        expect(a.client.peersValue, {b.id, c.id});
      });

      for (final end in ['disconnect', 'dispose']) {
        void run(TransportPeerClient client) => end == 'disconnect'
            ? unawaited(client.disconnect())
            : client.dispose();

        peerTest(
            'a signaling that falls while $end closes the links gives none',
            () async {
          final (:node, :signaling, :connector) = held();
          await node.client.connect();
          signaling
            ..fault()
            ..addPeer(testPeerId(2));
          await _elapse();
          expect(node.faults, hasLength(1));

          final connection = _SlowClosingConnection(InMemoryLink().local);
          connector.dials.single.complete(connection);
          await pumpEventQueue();
          run(node.client);
          await _elapse();
          expect(connection.closing, isTrue);
          signaling.fault();
          await pumpEventQueue();
          connection.closeGate.complete();
          await _elapse();

          expect(node.faults, hasLength(1));
        });

        peerTest('a fault of the connector arrives, none after $end', () async {
          final (:node, signaling: _, :connector) = held();
          await node.client.connect();
          connector.fault();
          await pumpEventQueue();
          expect(node.faults.single.reason, 'connector');

          run(node.client);
          connector.fault();
          await _elapse();
          expect(node.faults, hasLength(1));
        });

        peerTest('an authenticator that throws after $end gives none',
            () async {
          final authenticator = _LargeHelloAuthenticator();
          final (:node, :signaling, :connector) =
              held(authenticator: authenticator);
          await node.client.connect();
          signaling.addPeer(testPeerId(2));
          await _elapse();

          final pipe = InMemoryLink();
          final other = PeerLink(connection: pipe.remote, document: doc(2));
          connector.dials.single.complete(pipe.local);
          await pumpEventQueue();
          unawaited(other.open());
          await _elapse();
          expect(authenticator.asked, isTrue);
          run(node.client);
          authenticator.answer.completeError(StateError('late'));
          await _elapse();

          expect(node.faults, isEmpty);
          expect(node.client.lastFault, isNull);
        });
      }
    });

    peerTest('an unsupported signaling host sets incompatibility', () async {
      final signaling = _FakeSignaling(
        log: [],
        joinStatus: ConnectionStatus.unsupported,
      );
      final client = peerClient(doc(1), signaling: signaling);
      nodes.add(_Node(client, null));

      expect(await client.connect(), isFalse);
      expect(client.connectionStatusValue, ConnectionStatus.unsupported);
      expect(client.incompatibility!.isProtocolVersionMismatch, isTrue);
    });

    peerTest('a refused join gives the refusal of the signaling channel',
        () async {
      final refusing = SignalingHost(authorize: (_, __, ___) => false);
      addTearDown(refusing.dispose);
      final client = peerClient(
        doc(1),
        signaling: TransportSignalingClient(
          connector: InMemoryConnector(accept: refusing.acceptConnection),
        ),
      );
      nodes.add(_Node(client, null));
      expect(client.signalingRefusal, isNull);

      expect(await client.connect(), isFalse);
      expect(
        client.signalingRefusal?.code,
        SignalingProtocol.errorJoinRefused,
      );
      await _elapse();
      expect(nodes.last.faults.single.kind, SyncFaultKind.refusal);
      expect(nodes.last.faults.single.error, same(client.signalingRefusal));
    });

    peerTest(
        'dispose closes the links, the connector, the signaling, the streams',
        () async {
      final log = <String>[];
      final b = await joined(2);
      final signaling = _FakeSignaling(log: log);
      final a = peerClient(
        doc(1),
        signaling: signaling,
        connector: _LoggingConnector(
          network.connectorFor(testPeerId(1)),
          log,
          () => network.openBetween(testPeerId(1), b.id).length,
        ),
      );
      final done = <String>[];
      a.connectionStatus.listen(null, onDone: () => done.add('status'));
      a.faults.listen(null, onDone: () => done.add('faults'));
      a.peers.listen(null, onDone: () => done.add('peers'));

      await a.connect();
      signaling.addPeer(b.id);
      await _elapse();
      expect(a.peersValue, {b.id});

      a
        ..dispose()
        ..dispose();
      await _elapse();
      expect(done, unorderedEquals(['status', 'faults', 'peers']));
      expect(log, ['connector (open links: 0)', 'signaling']);
      expect(a.peersValue, isEmpty);
      expect(a.connectionStatusValue, ConnectionStatus.disconnected);
      expect(b.client.peersValue, isEmpty);
      expect(a.connect, throwsStateError);
    });

    peerTest('a maxFrameSize below the minimum throws', () {
      expect(
        () => peerClient(doc(1), maxFrameSize: 10),
        throwsArgumentError,
      );
    });

    peerTest('works inside CRDTReplica with storage', () async {
      final backendA = InMemoryStorageBackend();
      final backendB = InMemoryStorageBackend();

      Future<CRDTReplica<TransportPeerClient>> open(
        InMemoryStorageBackend backend,
      ) {
        return CRDTReplica.open(
          documentId: _room,
          storage: () => backend,
          ownsStorage: false,
          sync: peerClient,
        );
      }

      final replicaA = await open(backendA);
      final replicaB = await open(backendB);
      final peerA = replicaA.document.peerId;
      _textOf(replicaA.document).insert(0, 'hello');
      await _elapse();
      expect(_textOf(replicaB.document).value, 'hello');

      await replicaA.close();
      await _elapse();
      expect(host.peersIn(_room), {replicaB.document.peerId});
      _textOf(replicaB.document).insert(5, ' world');

      final again = await open(backendA);
      expect(again.document.peerId, peerA);
      expect(_textOf(again.document).value, 'hello');
      await _elapse();
      expect(_textOf(again.document).value, 'hello world');
      expect(again.client!.connectionStatusValue, ConnectionStatus.connected);

      await again.close();
      await replicaB.close();
    });

    group('plugins', () {
      peerTest('three peers see each other, one that leaves disappears',
          () async {
        final plugins = [_awareness('a'), _awareness('b'), _awareness('c')];
        final group = [
          for (final (i, plugin) in plugins.indexed)
            await joined(i + 1, plugins: [plugin]),
        ];
        for (final (i, plugin) in plugins.indexed) {
          plugin.updateLocalState({'cursor': i});
        }

        Map<String, Map<String, dynamic>> stateOf(Iterable<int> indexes) => {
              for (final i in indexes)
                '${group[i].id}': {
                  'name': 'abc'[i],
                  'color': 'color of ${'abc'[i]}',
                  'cursor': i,
                },
            };
        await _elapse();
        for (final plugin in plugins) {
          expect(_seenBy(plugin), stateOf([0, 1, 2]));
        }
        expect(plugins.first.myState!.metadata['name'], 'a');

        final published = <DocumentAwareness>[];
        plugins.first.awarenessStream.listen(published.add);
        await group.last.client.disconnect();

        await _elapse();
        for (final plugin in plugins.take(2)) {
          expect(_seenBy(plugin), stateOf([0, 1]));
        }
        expect(published.last.states, hasLength(2));
        // The peer that left keeps only itself.
        expect(_seenBy(plugins.last), stateOf([2]));
      });

      peerTest('the state comes back after a cut link opens again', () async {
        final pluginA = _awareness('a');
        final pluginB = _awareness('b');
        final a = await joined(1, plugins: [pluginA]);
        final b = await joined(2, plugins: [pluginB]);
        bool seen() =>
            _seenBy(pluginA)['${b.id}']?['cursor'] == 7 &&
            _seenBy(pluginB)['${a.id}']?['name'] == 'a';
        pluginB.updateLocalState({'cursor': 7});
        await _elapse();
        expect(seen(), isTrue);

        final removed = <bool>[];
        pluginA.awarenessStream.listen(
          (state) => removed.add(!state.states.containsKey('${b.id}')),
        );
        await network.cut(a.id, b.id);
        await _elapse();
        expect(removed, contains(true));
        expect(seen(), isTrue);
        expect(network.dialsBetween(a.id, b.id), 2);
      });

      peerTest('a state sent right behind the hello is not lost', () async {
        final connector = _HeldConnector();
        final signaling = _FakeSignaling(log: []);
        // No metadata of its own, so nothing sets its state before.
        final plugin = ClientAwarenessPlugin();
        final client = peerClient(
          doc(1),
          signaling: signaling,
          connector: connector,
          plugins: [plugin],
        );
        nodes.add(_Node(client, null));
        await client.connect();
        signaling.addPeer(testPeerId(2));
        await _elapse();

        final pipe = InMemoryLink();
        final local = BufferedConnection(pipe.local);
        for (final message in [
          PeerHelloMessage(
            documentId: _room,
            author: testPeerId(2),
            versionVector: VersionVector({}),
          ),
          AwarenessUpdateMessage(
            documentId: _room,
            state: ClientAwareness(
              clientId: '${testPeerId(2)}',
              metadata: const {'name': 'b'},
            ),
          ),
        ]) {
          await pipe.remote.send(utf8.encode(message.serialize()));
        }
        connector.dials.single.complete(local);

        await _elapse();
        expect(client.peersValue, {testPeerId(2)});
        expect(_seenBy(plugin), {
          '${testPeerId(2)}': {'name': 'b'},
        });
      });

      peerTest('a peer with no plugins gets no fault', () async {
        final plugin = _awareness('a');
        final a = await joined(1, plugins: [plugin]);
        final b = await joined(2);
        await _linked(a, b);

        plugin.updateLocalState({'cursor': 1});
        a.text.insert(0, 'behind the cursor');
        await _elapse();
        expect(b.text.value, 'behind the cursor');
        expect(b.client.lastFault, isNull);
        expect(a.client.lastFault, isNull);
      });

      peerTest('the calls follow the room, the peers and dispose', () async {
        final plugin = LinkRecordingPlugin();
        final a = await joined(1, plugins: [plugin]);
        expect(plugin.client, same(a.client));
        expect(plugin.client.sessionId, '${a.id}');
        // With no open link it goes nowhere.
        await plugin.client
            .sendMessage(const AwarenessQueryMessage(documentId: _room));

        await joined(2, plugins: [ClientAwarenessPlugin(initialMetadata: {})]);
        await _elapse();
        expect(plugin.received, hasLength(1));
        await a.client.disconnect();
        await a.client.connect();
        await _elapse();
        a.client.dispose();
        await _elapse();

        expect(plugin.events, [
          'connected',
          '+2',
          'message',
          '-2',
          'disconnected',
          'connected',
          '+2',
          'message',
          '-2',
          'disconnected',
          'dispose',
        ]);
      });

      peerTest('a plugin that does not observe the links hears only the room',
          () async {
        final plugin = RecordingPlugin();
        final a = await joined(1, plugins: [plugin]);
        final b = await joined(2);
        await _linked(a, b);

        await a.client.disconnect();
        expect(plugin.events, ['connected', 'disconnected']);
        expect(a.client.lastFault, isNull);
      });

      peerTest(
          'a link that replaces another is a new connect, not a disconnect',
          () async {
        final plugin = LinkRecordingPlugin();
        final a = await joined(1);
        final b = await joined(2, plugins: [plugin]);
        await _linked(a, b);

        final restarted = CRDTDocument(documentId: _room, peerId: a.id);
        documents.add(restarted);
        final old = network.openBetween(a.id, b.id).single;
        final connection = await network.connectorFor(a.id).dial(b.id);
        // a stays out, or it would dial again.
        await a.signaling!.leave();
        final link = PeerLink(connection: connection, document: restarted);
        expect(await link.open(), isTrue);
        await _elapse();
        expect(old.dialer.isConnected, isFalse);
        expect(b.client.peersValue, {a.id});
        expect(b.peerUpdates, [
          {a.id},
        ]);
        expect(plugin.events, ['connected', '+1', '+1']);

        await link.close();
        await _elapse();
        expect(plugin.events, ['connected', '+1', '+1', '-1']);
      });

      peerTest('an updated state wins over the initial one at each connect',
          () async {
        final pluginA = _awareness('a');
        final pluginB = _awareness('b');
        final a = node(1, plugins: [pluginA]);
        pluginA.updateLocalState({'name': 'renamed'});
        await a.client.connect();
        await joined(2, plugins: [pluginB]);
        bool renamed() => _seenBy(pluginB)['${a.id}']?['name'] == 'renamed';
        await _elapse();
        expect(renamed(), isTrue);

        await signalingConnectors.first.lastLink.drop();
        await _elapse(const Duration(milliseconds: 50));
        expect(a.statuses.where((status) => status.isConnected), hasLength(2));
        expect(a.client.connectionStatusValue, ConnectionStatus.connected);

        expect(pluginA.myState!.metadata['name'], 'renamed');
        expect(renamed(), isTrue);
      });

      peerTest('a plugin that throws is a fault, the peers keep syncing',
          () async {
        final plugin = LinkRecordingPlugin()
          ..error = StateError('broken plugin');
        final a = await joined(1, plugins: [plugin]);
        final b = await joined(2);
        a.text.insert(0, 'hi');
        await _elapse();
        expect(b.text.value, 'hi');
        expect(a.client.lastFault!.error, same(plugin.error));

        await network.cut(a.id, b.id);
        await _elapse();
        expect(network.dialsBetween(a.id, b.id), 2);
      });
    });
  });
}
