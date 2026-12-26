// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/replica.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:persistence_conformance/persistence_conformance.dart';
import 'package:test/test.dart';

import '../../utils/in_memory_peer_network.dart';
import '../../utils/in_memory_transport.dart';

const _room = 'doc-1';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

CRDTFugueTextHandler _textOf(CRDTDocument document) =>
    document.handler(CRDTFugueTextHandler.spec, 'text');

/// The text of a document that holds every change of [documents].
String _merged(List<CRDTDocument> documents) {
  final reference = CRDTDocument(documentId: _room, peerId: _peerId(999))
    ..importChanges([
      for (final document in documents) ...document.exportChanges(),
    ]);
  final text = _textOf(reference).value;
  reference.dispose();
  return text;
}

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> _settle([int milliseconds = 100]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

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

  @override
  Future<TransportConnection> dial(PeerId peerId) {
    final dial = Completer<TransportConnection>();
    dials.add(dial);
    return dial.future;
  }

  @override
  Stream<IncomingPeerConnection> get incoming => _incoming.stream;

  @override
  Future<void> close() => _incoming.close();
}

/// Throws on the first [failures] checks, then accepts every peer.
class _FlakyAuthenticator implements PeerAuthenticator {
  _FlakyAuthenticator({required this.failures});

  int failures;

  @override
  Future<String?> credentials({
    required String documentId,
    required PeerId peerId,
  }) async =>
      null;

  @override
  Future<bool> accept({
    required String documentId,
    required PeerId peerId,
    required String? credentials,
  }) async {
    if (failures > 0) {
      failures--;
      throw StateError('the key store is not ready');
    }
    return true;
  }
}

/// Sends a hello of more than 8000 bytes, and accepts a peer once [answer]
/// completes.
class _LargeHelloAuthenticator implements PeerAuthenticator {
  final Completer<bool> answer = Completer<bool>();

  @override
  Future<String?> credentials({
    required String documentId,
    required PeerId peerId,
  }) async =>
      'x' * 8000;

  @override
  Future<bool> accept({
    required String documentId,
    required PeerId peerId,
    required String? credentials,
  }) =>
      answer.future;
}

/// A peer: its document, its client and what the client reported.
class _Node {
  _Node(this.client, this.signaling) {
    client.peers.listen(peerUpdates.add);
    client.connectionStatus.listen(statuses.add);
  }

  final TransportPeerClient client;
  final TransportSignalingClient? signaling;
  final List<Set<PeerId>> peerUpdates = [];
  final List<ConnectionStatus> statuses = [];

  CRDTDocument get document => client.document;
  PeerId get id => document.peerId;
  CRDTFugueTextHandler get text => _textOf(document);
}

void main() {
  group('TransportPeerClient', () {
    late SignalingHost host;
    late InMemoryPeerNetwork network;
    late List<_Node> nodes;
    late List<InMemoryConnector> signalingConnectors;
    late List<CRDTDocument> documents;

    setUp(() {
      host = SignalingHost();
      network = InMemoryPeerNetwork();
      nodes = [];
      signalingConnectors = [];
      documents = [];
    });

    tearDown(() async {
      for (final node in nodes) {
        node.client.dispose();
      }
      await _settle(20);
      await host.dispose();
      for (final document in documents) {
        if (!document.isDisposed) {
          document.dispose();
        }
      }
    });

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
      Duration? dialTimeout,
      Duration? reconnectBaseDelay,
      int? maxFrameSize,
      int? maxMessageSize,
    }) {
      return TransportPeerClient(
        document: document,
        signaling: signaling ?? signalingClient(),
        connector: connector ?? network.connectorFor(document.peerId),
        authenticator: authenticator,
        capabilities: capabilities,
        handshakeTimeout: const Duration(milliseconds: 500),
        pingInterval: const Duration(milliseconds: 30),
        pingTimeout: const Duration(seconds: 1),
        dialTimeout: dialTimeout,
        reconnectBaseDelay:
            reconnectBaseDelay ?? const Duration(milliseconds: 10),
        reconnectMaxDelay: const Duration(milliseconds: 400),
        reconnectJitter: Duration.zero,
        maxFrameSize: maxFrameSize,
        maxMessageSize: maxMessageSize,
      );
    }

    CRDTDocument doc(int n) {
      final document = CRDTDocument(documentId: _room, peerId: _peerId(n));
      documents.add(document);
      return document;
    }

    _Node node(
      int n, {
      CRDTDocument? document,
      PeerAuthenticator? authenticator,
      DocumentCapabilities? capabilities,
      Duration? dialTimeout,
      Duration? reconnectBaseDelay,
      int? maxFrameSize,
      int? maxMessageSize,
    }) {
      final signaling = signalingClient();
      final client = peerClient(
        document ?? doc(n),
        signaling: signaling,
        authenticator: authenticator,
        capabilities: capabilities,
        dialTimeout: dialTimeout,
        reconnectBaseDelay: reconnectBaseDelay,
        maxFrameSize: maxFrameSize,
        maxMessageSize: maxMessageSize,
      );
      final created = _Node(client, signaling);
      nodes.add(created);
      return created;
    }

    Future<_Node> joined(int n, {CRDTDocument? document}) async {
      final created = node(n, document: document);
      expect(await created.client.connect(), isTrue);
      return created;
    }

    Future<void> converged(List<_Node> group) {
      final expected = _merged([for (final node in group) node.document]);
      return _waitUntil(
        () => group.every((node) => node.text.value == expected),
      );
    }

    test('alone in the room is connected, with no peers', () async {
      final a = await joined(1);

      expect(a.client.connectionStatusValue, ConnectionStatus.connected);
      await _settle();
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
      test('$count peers converge, one link per pair, the lower one dials',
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

        await _waitUntil(
          () =>
              group.every((peer) => peer.client.peersValue.length == count - 1),
        );
        await converged(group);
        expect(group.first.text.value, expected);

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
        await _waitUntil(
          () => group.every((peer) => peer.text.value == '!$expected'),
        );
      });
    }

    test('a late joiner gets the state of the room', () async {
      final a = await joined(1);
      final b = await joined(2);
      a.text.insert(0, 'from a');
      await _waitUntil(() => b.text.value == 'from a');
      b.text.insert(6, ', from b');
      await _waitUntil(() => a.text.value == 'from a, from b');

      final c = await joined(3);
      await _waitUntil(() => c.text.value == 'from a, from b');
      expect(c.client.peersValue, {a.id, b.id});
    });

    for (final (leaver, stayer) in [(2, 1), (1, 2)]) {
      test(
          'a peer that leaves and comes back catches up '
          '(${leaver < stayer ? 'it dials' : 'it is dialed'})', () async {
        final stay = await joined(stayer);
        final leave = await joined(leaver);
        await _waitUntil(() => stay.client.peersValue.contains(leave.id));

        await leave.client.disconnect();
        expect(
          leave.client.connectionStatusValue,
          ConnectionStatus.disconnected,
        );
        expect(leave.client.peersValue, isEmpty);
        await _waitUntil(() => stay.client.peersValue.isEmpty);

        stay.text.insert(0, 'while away');
        expect(await leave.client.connect(), isTrue);
        await _waitUntil(() => leave.text.value == 'while away');
        expect(leave.client.peersValue, {stay.id});
      });
    }

    test('edits made offline arrive on reconnect', () async {
      final a = await joined(1);
      final b = await joined(2);
      await _waitUntil(() => a.client.peersValue.contains(b.id));

      await b.client.disconnect();
      await _waitUntil(() => a.client.peersValue.isEmpty);
      b.text.insert(0, 'offline');
      a.text.insert(0, 'online ');
      expect(a.text.value, 'online ');

      await b.client.connect();
      await converged([a, b]);
      expect(a.text.value, _merged([a.document, b.document]));
      expect(a.text.value, contains('offline'));
    });

    test(
        'a missing link (partial mesh) closes by the ping through a third '
        'peer', () async {
      network.block(_peerId(1), _peerId(3));
      final a = await joined(1);
      final b = await joined(2);
      final c = await joined(3);
      await _waitUntil(
        () =>
            b.client.peersValue.length == 2 &&
            a.client.peersValue.contains(b.id) &&
            c.client.peersValue.contains(b.id),
      );

      a.text.insert(0, 'from a');
      await _waitUntil(() => c.text.value == 'from a');
      c.text.insert(6, ', from c');
      await _waitUntil(() => a.text.value == 'from a, from c');

      expect(a.client.peersValue, {b.id});
      expect(c.client.peersValue, {b.id});
      expect(network.openBetween(a.id, c.id), isEmpty);
    });

    test('a dropped link is dialed again by the lower peer', () async {
      final a = await joined(1);
      final b = await joined(2);
      await _waitUntil(() => a.client.peersValue.contains(b.id));

      await network.cut(a.id, b.id);
      await _waitUntil(() => network.dialsBetween(a.id, b.id) == 2);
      await _waitUntil(
        () =>
            a.client.peersValue.contains(b.id) &&
            b.client.peersValue.contains(a.id),
      );
      expect(network.dialsBetween(b.id, a.id), 0);
      expect(a.peerUpdates, [
        {b.id},
        <PeerId>{},
        {b.id},
      ]);

      b.text.insert(0, 'after the cut');
      await _waitUntil(() => a.text.value == 'after the cut');
    });

    test('a peer that left is not dialed again', () async {
      // The leave arrives well before the first redial.
      final a = node(1, reconnectBaseDelay: const Duration(milliseconds: 200));
      await a.client.connect();
      final b = await joined(2);
      await _waitUntil(() => a.client.peersValue.contains(b.id));

      await b.client.disconnect();
      await _waitUntil(() => a.client.peersValue.isEmpty);
      await _waitUntil(() => !host.peersIn(_room).contains(b.id));

      await _settle(300);
      expect(network.dialsBetween(a.id, b.id), 1);
      expect(network.openBetween(a.id, b.id), isEmpty);
    });

    test('a link outlives a signaling outage, and is not dialed again then',
        () async {
      final a = await joined(1);
      final b = await joined(2);
      await _waitUntil(() => a.client.peersValue.contains(b.id));

      await signalingConnectors[1].goOffline();
      await _waitUntil(() => !host.peersIn(_room).contains(b.id));
      await _settle(50);
      expect(a.client.peersValue, {b.id});
      expect(b.client.connectionStatusValue, isNot(ConnectionStatus.connected));
      b.text.insert(0, 'still linked');
      await _waitUntil(() => a.text.value == 'still linked');

      await network.cut(a.id, b.id);
      await _waitUntil(() => a.client.peersValue.isEmpty);
      await _settle();
      expect(network.dialsBetween(a.id, b.id), 1);
    });

    test('a peer that joins again replaces its stale link', () async {
      final a = await joined(1);
      final b = await joined(2);
      await _waitUntil(() => a.client.peersValue.contains(b.id));

      // b's signaling drops and joins again: a sees it leave and come back,
      // while the old link still looks open.
      await signalingConnectors[1].lastLink.drop();
      await _waitUntil(() => network.dialsBetween(a.id, b.id) == 2);
      await _waitUntil(
        () =>
            a.client.peersValue.contains(b.id) &&
            b.client.peersValue.contains(a.id),
      );
      expect(network.openBetween(a.id, b.id), hasLength(1));

      a.text.insert(0, 'on the new link');
      await _waitUntil(() => b.text.value == 'on the new link');
    });

    test('a connect made while disconnect runs stays in the room', () async {
      final a = await joined(1);
      final b = await joined(2);
      await _waitUntil(() => a.client.peersValue.contains(b.id));

      final leaving = a.client.disconnect();
      expect(await a.client.connect(), isTrue);
      await leaving;

      expect(a.client.connectionStatusValue, ConnectionStatus.connected);
      expect(host.peersIn(_room), contains(a.id));
      await _waitUntil(() => a.client.peersValue.contains(b.id));
    });

    test('a connect made while the room is being left joins after the leave',
        () async {
      final signaling = _FakeSignaling(log: [])..leaveGate = Completer<void>();
      final client = peerClient(doc(1), signaling: signaling);
      nodes.add(_Node(client, null));
      await client.connect();

      final leaving = client.disconnect();
      await _waitUntil(() => signaling.leaving);
      final joining = client.connect();
      signaling.leaveGate!.complete();
      await leaving;

      expect(await joining, isTrue);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
    });

    test('a peer whose authenticator throws is dialed again', () async {
      final a = await joined(1);
      final b = node(2, authenticator: _FlakyAuthenticator(failures: 1));
      await b.client.connect();

      await _waitUntil(
        () =>
            a.client.peersValue.contains(b.id) &&
            b.client.peersValue.contains(a.id),
      );
      expect(network.dialsBetween(a.id, b.id), 2);
      expect(b.client.lastFault!.reason, 'authenticate the peer');
    });

    for (final (sender, receiver) in [(1, 2), (2, 1)]) {
      for (final slowAccept in [false, true]) {
        test(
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

          await _waitUntil(() => network.pipes.isNotEmpty);
          // Redials would wait 10 ms, then 20, then 40.
          await _settle(200);
          expect(network.attempts, [(_peerId(1), _peerId(2))]);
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

    test('a stale connection does not close the open link', () async {
      final a = await joined(1);
      final b = await joined(2);
      await _waitUntil(() => b.client.peersValue.contains(a.id));

      // Says it comes from a, and never sends a hello.
      final stale = await network.connectorFor(a.id).dial(b.id);
      await _waitUntil(() => !stale.isConnected);

      expect(b.peerUpdates, [
        {a.id},
      ]);
      expect(a.peerUpdates, [
        {b.id},
      ]);
      a.text.insert(0, 'still linked');
      await _waitUntil(() => b.text.value == 'still linked');
    });

    test('an incoming link that opens replaces the open one', () async {
      final a = await joined(1);
      final b = await joined(2);
      await _waitUntil(() => b.client.peersValue.contains(a.id));
      final old = network.openBetween(a.id, b.id).single;

      // a restarted with the same peer id; b still holds the old link.
      final restarted = CRDTDocument(documentId: _room, peerId: a.id);
      documents.add(restarted);
      final connection = await network.connectorFor(a.id).dial(b.id);
      final link = PeerLink(connection: connection, document: restarted);
      expect(await link.open(), isTrue);

      await _waitUntil(() => !old.dialer.isConnected);
      expect(b.client.peersValue, {a.id});
      await link.close();
    });

    test('a connection from a higher peer is closed: the lower one dials',
        () async {
      final a = await joined(1);
      final intruder = network.connectorFor(_peerId(5));

      final connection = await intruder.dial(a.id);
      // Closed at once, not after the 500 ms hello timeout.
      await _waitUntil(
        () => !connection.isConnected,
        timeout: const Duration(milliseconds: 300),
      );
      expect(a.client.peersValue, isEmpty);
    });

    test(
        'a connection whose hello names another peer is refused before the '
        'state, a fault', () async {
      final a = await joined(2);
      a.text.insert(0, 'private');
      final other = doc(7);
      final connection = await network.connectorFor(_peerId(1)).dial(a.id);
      final link = PeerLink(connection: connection, document: other);

      unawaited(link.open());

      await link.done;
      expect(link.refusal!.code, PeerProtocol.errorPeerRefused);
      expect(_textOf(other).value, isEmpty);
      expect(a.client.lastFault!.reason, 'check the peer of a link');
      expect(a.client.peersValue, isEmpty);
    });

    test('a dial that never completes times out and is tried again', () async {
      network.hang(_peerId(1), _peerId(2));
      final a = node(1, dialTimeout: const Duration(milliseconds: 50));
      await a.client.connect();
      final b = await joined(2);

      // A second dial starts only after the first one timed out.
      await _waitUntil(() => network.attemptsBetween(a.id, b.id) >= 2);
      expect(a.client.peersValue, isEmpty);

      network.unhang(a.id, b.id);
      await _waitUntil(() => a.client.peersValue.contains(b.id));
    });

    test('a dial that completes after its timeout is closed', () async {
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
      // The redial comes after the first dial timed out.
      await _waitUntil(() => connector.dials.length >= 2);

      final late = InMemoryLink().local;
      connector.dials.first.complete(late);
      await _waitUntil(() => !late.isConnected);
      expect(a.client.peersValue, isEmpty);
    });

    test('a dial that completes after disconnect is closed', () async {
      final connector = _HeldConnector();
      final a = _Node(peerClient(doc(1), connector: connector), null);
      nodes.add(a);
      await a.client.connect();
      await joined(2);
      await _waitUntil(() => connector.dials.isNotEmpty);

      await a.client.disconnect();
      final late = InMemoryLink().local;
      connector.dials.single.complete(late);
      await _waitUntil(() => !late.isConnected);
      expect(a.client.peersValue, isEmpty);
    });

    test(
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

      await _waitUntil(() => b.client.incompatibility != null);
      expect(b.client.incompatibility!.isMissingOperationKinds, isTrue);
      expect(b.client.connectionStatusValue, ConnectionStatus.connected);
      expect(a.client.incompatibility, isNull);

      final listC = CRDTListHandler<String>(
        c.document,
        'list',
        handlerType: 'todos',
      );
      await _waitUntil(() => listC.value.join() == 'milk');

      await _settle();
      expect(network.dialsBetween(a.id, b.id), 1);
      expect(a.client.peersValue, {c.id});
    });

    test('a fault of a link reaches the client', () async {
      final a = node(1);
      final b = node(2);
      a.text.insert(0, 'apple');
      a.document.takeSnapshot();
      b.text.insert(0, 'berry');
      b.document.takeSnapshot();
      final faults = <SyncFault>[];
      a.client.faults.listen(faults.add);

      await a.client.connect();
      await b.client.connect();

      await _waitUntil(() => faults.isNotEmpty);
      expect(a.client.lastFault!.error, isA<ConcurrentSnapshotException>());
    });

    test('an unsupported signaling host sets incompatibility', () async {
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

    test('dispose closes the links, the connector, the signaling, the streams',
        () async {
      final log = <String>[];
      final b = await joined(2);
      final signaling = _FakeSignaling(log: log);
      final a = peerClient(
        doc(1),
        signaling: signaling,
        connector: _LoggingConnector(
          network.connectorFor(_peerId(1)),
          log,
          () => network.openBetween(_peerId(1), b.id).length,
        ),
      );
      final done = <String>[];
      a.connectionStatus.listen(null, onDone: () => done.add('status'));
      a.faults.listen(null, onDone: () => done.add('faults'));
      a.peers.listen(null, onDone: () => done.add('peers'));

      await a.connect();
      signaling.addPeer(b.id);
      await _waitUntil(() => a.peersValue.contains(b.id));

      a
        ..dispose()
        ..dispose();
      await _waitUntil(() => done.length == 3);
      expect(log, ['connector (open links: 0)', 'signaling']);
      expect(a.peersValue, isEmpty);
      expect(a.connectionStatusValue, ConnectionStatus.disconnected);
      await _waitUntil(() => b.client.peersValue.isEmpty);
      expect(a.connect, throwsStateError);
    });

    test('a maxFrameSize below the minimum throws', () {
      expect(
        () => peerClient(doc(1), maxFrameSize: 10),
        throwsArgumentError,
      );
    });

    test('works inside CRDTReplica with storage', () async {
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
      await _waitUntil(() => _textOf(replicaB.document).value == 'hello');

      await replicaA.close();
      await _waitUntil(() => !host.peersIn(_room).contains(peerA));
      _textOf(replicaB.document).insert(5, ' world');

      final again = await open(backendA);
      expect(again.document.peerId, peerA);
      expect(_textOf(again.document).value, 'hello');
      await _waitUntil(
        () => _textOf(again.document).value == 'hello world',
      );
      expect(again.client!.connectionStatusValue, ConnectionStatus.connected);

      await again.close();
      await replicaB.close();
    });
  });
}
