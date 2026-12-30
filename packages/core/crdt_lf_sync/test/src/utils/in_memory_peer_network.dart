// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/peer.dart';

import 'in_memory_transport.dart';

/// An [InMemoryConnection] that keeps its frames until listened to, as a
/// [PeerConnector] connection must.
class BufferedConnection implements TransportConnection {
  BufferedConnection(this._inner) : _incoming = StreamController<List<int>>() {
    _inner.incoming.listen(
      _incoming.add,
      onError: _incoming.addError,
      onDone: _incoming.close,
    );
  }

  final InMemoryConnection _inner;
  final StreamController<List<int>> _incoming;

  bool get hasListener => _incoming.hasListener;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  bool get isConnected => _inner.isConnected;

  @override
  Future<void> send(List<int> data) => _inner.send(data);

  @override
  Future<void> close() => _inner.close();
}

/// One connection the network opened.
typedef NetworkPipe = ({
  PeerId from,
  PeerId to,
  InMemoryLink link,
  BufferedConnection dialer,
  BufferedConnection acceptor,
});

/// Peers that reach each other in memory, with the pairs that cannot.
class InMemoryPeerNetwork {
  final Map<PeerId, InMemoryPeerConnector> _nodes = {};
  final Set<Set<PeerId>> _blocked = {};
  final Set<Set<PeerId>> _hanging = {};

  /// Every dial that reached a peer, in order.
  final List<NetworkPipe> pipes = [];

  /// Every dial, also the ones that failed or hang, as (from, to).
  final List<(PeerId, PeerId)> attempts = [];

  /// When each of the [attempts] started.
  final List<DateTime> attemptTimes = [];

  /// The connector of [peerId]; replaces an earlier one.
  ///
  /// [onSend] and [onReceive] get each frame that the peer sends, or that
  /// another sends to it. A dial and a frame take the [delay] of both peers.
  InMemoryPeerConnector connectorFor(
    PeerId peerId, {
    void Function(List<int> data)? onSend,
    void Function(List<int> data)? onReceive,
    Duration? delay,
  }) {
    return _nodes[peerId] = InMemoryPeerConnector._(
      this,
      peerId,
      onSend: onSend,
      onReceive: onReceive,
      delay: delay,
    );
  }

  /// [a] and [b] cannot dial each other.
  void block(PeerId a, PeerId b) => _blocked.add({a, b});

  /// [a] and [b] can dial each other again.
  void unblock(PeerId a, PeerId b) =>
      _blocked.removeWhere((pair) => pair.containsAll({a, b}));

  /// Dials between [a] and [b] never complete, until [unhang].
  void hang(PeerId a, PeerId b) => _hanging.add({a, b});

  /// Dials between [a] and [b] complete again.
  void unhang(PeerId a, PeerId b) =>
      _hanging.removeWhere((pair) => pair.containsAll({a, b}));

  /// The dials from [from] to [to].
  int dialsBetween(PeerId from, PeerId to) =>
      pipes.where((pipe) => pipe.from == from && pipe.to == to).length;

  /// The dials from [from] to [to], also the ones that failed or hang.
  int attemptsBetween(PeerId from, PeerId to) =>
      attempts.where((attempt) => attempt == (from, to)).length;

  /// The connections between [a] and [b] still open.
  List<NetworkPipe> openBetween(PeerId a, PeerId b) => pipes
      .where(
        (pipe) =>
            {pipe.from, pipe.to}.containsAll({a, b}) && pipe.dialer.isConnected,
      )
      .toList();

  /// Closes every open connection between [a] and [b].
  Future<void> cut(PeerId a, PeerId b) async {
    for (final pipe in openBetween(a, b)) {
      await pipe.dialer.close();
    }
  }

  Future<TransportConnection> _dial(InMemoryPeerConnector dialing, PeerId to) {
    final from = dialing.peerId;
    attempts.add((from, to));
    attemptTimes.add(clock.now());
    if (_hanging.any((pair) => pair.containsAll({from, to}))) {
      return Completer<TransportConnection>().future;
    }
    final delay = _sum(dialing._delay, _nodes[to]?._delay);
    return delay == null
        ? _open(dialing, to, null)
        : Future.delayed(delay, () => _open(dialing, to, delay));
  }

  static Duration? _sum(Duration? a, Duration? b) =>
      a == null || b == null ? a ?? b : a + b;

  Future<TransportConnection> _open(
    InMemoryPeerConnector dialing,
    PeerId to,
    Duration? delay,
  ) {
    final from = dialing.peerId;
    final target = _nodes[to];
    if (target == null ||
        target._closed ||
        _blocked.any((pair) => pair.containsAll({from, to}))) {
      return Future.error(StateError('$to is unreachable from $from'));
    }

    final link = InMemoryLink(
      onLocalSend: (data) {
        dialing._onSend?.call(data);
        target._onReceive?.call(data);
      },
      onRemoteSend: (data) {
        target._onSend?.call(data);
        dialing._onReceive?.call(data);
      },
      sendDelay: delay,
    );
    final dialer = BufferedConnection(link.local);
    final acceptor = BufferedConnection(link.remote);
    pipes.add(
      (from: from, to: to, link: link, dialer: dialer, acceptor: acceptor),
    );
    target
      .._accepted.add(acceptor)
      .._incoming
          .add(IncomingPeerConnection(peerId: from, connection: acceptor));
    return Future.value(dialer);
  }
}

/// The [PeerConnector] of one peer of an [InMemoryPeerNetwork].
class InMemoryPeerConnector implements PeerConnector {
  InMemoryPeerConnector._(
    this._network,
    this.peerId, {
    void Function(List<int> data)? onSend,
    void Function(List<int> data)? onReceive,
    Duration? delay,
  })  : _onSend = onSend,
        _onReceive = onReceive,
        _delay = delay,
        _accepted = [],
        _incoming = StreamController<IncomingPeerConnection>();

  final InMemoryPeerNetwork _network;
  final void Function(List<int> data)? _onSend;
  final void Function(List<int> data)? _onReceive;
  final Duration? _delay;
  final List<BufferedConnection> _accepted;
  final StreamController<IncomingPeerConnection> _incoming;
  bool _closed = false;

  /// The peer this connector dials from.
  final PeerId peerId;

  bool get isClosed => _closed;

  @override
  Stream<IncomingPeerConnection> get incoming => _incoming.stream;

  @override
  Stream<SyncFault> get faults => const Stream.empty();

  @override
  Future<TransportConnection> dial(PeerId peerId) {
    if (_closed) {
      return Future.error(StateError('closed'));
    }
    return _network._dial(this, peerId);
  }

  @override
  Future<void> close() async {
    _closed = true;
    // Not awaited: it completes only once a listener takes the done event.
    unawaited(_incoming.close());
    // The client got the others, and closes them.
    for (final connection in _accepted) {
      if (!connection.hasListener) {
        unawaited(connection.close());
      }
    }
  }
}
