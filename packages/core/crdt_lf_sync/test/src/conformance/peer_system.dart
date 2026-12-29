// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:test/test.dart';

import '../utils/in_memory_peer_network.dart';
import '../utils/in_memory_transport.dart';
import 'sync_conformance.dart';

/// The peer-to-peer mode, on an in-memory network and signaling host.
class PeerSystem extends SyncSystem {
  PeerSystem({
    this.dialTimeout = const Duration(seconds: 3),
    this.pingTimeout = const Duration(seconds: 3),
  })  : network = InMemoryPeerNetwork(),
        nodes = {},
        _offline = {},
        _apart = {},
        _hanging = {},
        _crashesNext = false;

  static const _reconnectMaxDelay = Duration(seconds: 2);
  static const _pingInterval = Duration(seconds: 1);
  static const _noServer = 'the peers have no server';
  static const _noPruning = 'a document synced peer to peer must not be pruned';

  final Duration dialTimeout;
  final Duration pingTimeout;
  final InMemoryPeerNetwork network;

  /// The signaling connector of each client still open.
  final Map<SystemClient, InMemoryConnector> nodes;

  /// The peers that nobody can dial, and that can dial nobody.
  final Set<PeerId> _offline;

  /// The pairs that cannot dial each other, and the ones whose dials hang.
  final Set<(PeerId, PeerId)> _apart;
  final Set<(PeerId, PeerId)> _hanging;

  /// Whether the next client that closes ends without a word to the others.
  bool _crashesNext;
  late SignalingHost host;

  /// What a client dials with: a broken system changes it.
  PeerConnector wire(CRDTDocument document, PeerConnector connector) =>
      connector;

  @override
  Future<void> open() => (host = SignalingHost()).start();

  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) {
    final sent = FrameLog();
    final received = FrameLog();
    final signaling = InMemoryConnector(
      accept: (connection) => host.acceptConnection(connection),
      sendDelay: setup.sendDelay,
    );
    final connector = network.connectorFor(
      document.peerId,
      onSend: sent.add,
      onReceive: received.add,
      delay: setup.sendDelay,
    );
    final awareness = ClientAwarenessPlugin();
    final client = SystemClient(
      TransportPeerClient(
        document: document,
        signaling: TransportSignalingClient(
          connector: signaling,
          pingInterval: _pingInterval,
          pingTimeout: pingTimeout,
          reconnectMaxDelay: _reconnectMaxDelay,
          reconnectJitter: Duration.zero,
        ),
        connector: _OnlineConnector(
          wire(document, connector),
          document.peerId,
          _offline,
        ),
        pingInterval: setup.pingInterval ?? _pingInterval,
        pingTimeout: pingTimeout,
        dialTimeout: dialTimeout,
        reconnectMaxDelay: _reconnectMaxDelay,
        reconnectJitter: Duration.zero,
        maxFrameSize: setup.maxFrameSize,
        maxMessageSize: setup.maxMessageSize,
        plugins: [awareness],
      ),
      awareness: awareness,
      sent: sent,
      received: received,
    );
    _offline.remove(document.peerId);
    nodes[client] = signaling;
    return client;
  }

  static PeerId _idOf(SystemClient client) => client.client.document.peerId;

  /// The connections of [client] with the other peers, open on either side.
  Iterable<NetworkPipe> _pipesOf(SystemClient client) {
    final id = _idOf(client);
    return _openPipes.where((pipe) => pipe.from == id || pipe.to == id);
  }

  Iterable<NetworkPipe> get _openPipes => network.pipes.where(
        (pipe) => pipe.dialer.isConnected || pipe.acceptor.isConnected,
      );

  @override
  Future<void> goOffline(SystemClient client) {
    _loseSignaling(client);
    return _cutPeers(client);
  }

  @override
  void goOnline(SystemClient client) {
    nodes[client]!.reachable = true;
    _offline.remove(_idOf(client));
  }

  @override
  Future<void> cut(SystemClient client) {
    unawaited(nodes[client]!.links.lastOrNull?.drop());
    return _cutPeers(client);
  }

  /// No signaling, so no new links. The open links stay.
  void _loseSignaling(SystemClient client) {
    _offline.add(_idOf(client));
    final signaling = nodes[client]!..reachable = false;
    unawaited(signaling.links.lastOrNull?.drop());
  }

  Future<void> _cutPeers(SystemClient client) => Future.wait([
        for (final pipe in _pipesOf(client).toList()) pipe.link.drop(),
      ]);

  @override
  void close(SystemClient client) {
    final signaling = nodes.remove(client)!;
    if (!client.client.connectionStatusValue.isConnected) {
      // A join on its way could reach the host after the one of the client
      // that takes its place, and the host keeps the last to arrive.
      signaling.reachable = false;
      unawaited(signaling.links.lastOrNull?.drop());
    }
    if (_crashesNext) {
      _crashesNext = false;
      signaling.links.lastOrNull?.freeze();
      for (final pipe in _pipesOf(client)) {
        pipe.link.freeze();
      }
    }
    client.client.dispose();
  }

  @override
  Future<void> settle() => Future.delayed(_reconnectMaxDelay * 1.5);

  @override
  SyncPart<SyncServer> get server => const Unsupported(_noServer);

  @override
  SyncPart<void Function(SystemClient client)> get compactClient =>
      const Unsupported(_noPruning);

  @override
  Map<String, Future<void> Function()> get extras => {
        'the signaling host restarts': restartSignaling,
        'a link dies and nobody notices': () async {
          _openPipes.first.link.freeze();
        },
        'a dial hangs': () async {
          final (:from, :to, :link, dialer: _, acceptor: _) = _openPipes.first;
          network.hang(from, to);
          await link.drop();
          await Future<void>.delayed(const Duration(seconds: 1));
          expect(network.attemptsBetween(from, to), 2);
          network.unhang(from, to);
        },
      };

  Future<void> restartSignaling() async {
    await host.dispose();
    await open();
  }

  @override
  Map<String, void Function()> get extraChecks => {
        'each pair of peers has one connection, which works': () {
          final ids = nodes.keys.map(_idOf).toList();
          expect(
            [
              for (final (:from, :to, :link, dialer: _, acceptor: _)
                  in _openPipes)
                {'$from', '$to', if (link.isFrozen) 'dead'},
            ],
            unorderedEquals([
              for (final (i, one) in ids.indexed)
                for (final other in ids.skip(i + 1)) equals({'$one', '$other'}),
            ]),
          );
        },
        'each peer has a link with every other': () {
          final ids = nodes.keys.map(_idOf).toSet();
          for (final client in nodes.keys) {
            expect(
              (client.client as TransportPeerClient).peersValue,
              ids.difference({_idOf(client)}),
              reason: '${_idOf(client)}',
            );
          }
        },
      };

  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) {
    SystemClient anyone() => nodes.keys.elementAt(random.nextInt(nodes.length));

    RandomAction onOne(String name, void Function(SystemClient client) act) =>
        RandomAction(name, () {
          final client = anyone();
          act(client);
          return '${_idOf(client)}';
        });

    RandomAction onPair(
      String name,
      String? Function(PeerId one, PeerId other) act,
    ) =>
        RandomAction(name, () {
          final one = anyone();
          final other = anyone();
          if (identical(one, other)) {
            return null;
          }
          final ids = [_idOf(one), _idOf(other)]..sort();
          final detail = act(ids.first, ids.last);
          return '${ids.first} ${ids.last}'
              '${detail == null ? '' : ' $detail'}';
        });

    return [
      onPair('part or join two peers', (one, other) {
        if (_apart.remove((one, other))) {
          network.unblock(one, other);
          return 'joined';
        }
        _apart.add((one, other));
        network.block(one, other);
        unawaited(network.cut(one, other));
        return 'parted';
      }),
      onPair('cut two peers', (one, other) {
        unawaited(network.cut(one, other));
        return null;
      }),
      onOne('lose the signaling', _loseSignaling),
      onOne('leave and come back', (client) {
        unawaited(client.client.disconnect());
        unawaited(client.client.connect());
      }),
      if (profile == RandomProfile.hostile) ...[
        onPair('dials hang or end', (one, other) {
          if (_hanging.remove((one, other))) {
            network.unhang(one, other);
            return 'end';
          }
          _hanging.add((one, other));
          network.hang(one, other);
          return 'hang';
        }),
        onPair('a link dies and nobody notices', (one, other) {
          final open = network.openBetween(one, other);
          for (final pipe in open) {
            pipe.link.freeze();
          }
          return '${open.length}';
        }),
        // It joins again before the host knows that it left.
        onOne('the signaling dies and nobody notices', (client) {
          nodes[client]!.links.lastOrNull?.freeze();
        }),
        RandomAction('the next client that closes crashes', weight: 2, () {
          _crashesNext = true;
          return null;
        }),
        RandomAction('the signaling host restarts', () async {
          await restartSignaling();
          return null;
        }),
      ],
    ];
  }

  @override
  String? whyNoSnapshotOf(SystemClient client) => _noPruning;

  @override
  Snapshot? finalSnapshotFor(SystemClient client) => null;

  @override
  Future<void> recover() async {
    _crashesNext = false;
    for (final (one, other) in _apart) {
      network.unblock(one, other);
    }
    for (final (one, other) in _hanging) {
      network.unhang(one, other);
    }
    // The dead links and the hanging dials time out.
    await Future<void>.delayed(const Duration(seconds: 10));
  }

  @override
  Future<void> dispose() => host.dispose();

  @override
  String toString() => 'peers';
}

/// Fails the dials of a peer that is offline, and the ones to it.
class _OnlineConnector implements PeerConnector {
  _OnlineConnector(this._inner, this._peerId, this._offline);

  final PeerConnector _inner;
  final PeerId _peerId;
  final Set<PeerId> _offline;

  @override
  Future<TransportConnection> dial(PeerId peerId) =>
      _offline.contains(peerId) || _offline.contains(_peerId)
          ? Future.error(StateError('no signaling'))
          : _inner.dial(peerId);

  @override
  Stream<IncomingPeerConnection> get incoming => _inner.incoming;

  @override
  Stream<SyncFault> get faults => _inner.faults;

  @override
  Future<void> close() => _inner.close();
}
