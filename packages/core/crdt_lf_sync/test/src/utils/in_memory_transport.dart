// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/central_client.dart';

class InMemoryConnection implements TransportConnection {
  InMemoryConnection._({this.onSend, this.sendDelay, this.bandwidth})
      : _incoming = StreamController<List<int>>.broadcast(),
        _delivered = Future<void>.value();

  final void Function(List<int> data)? onSend;

  /// How long each send takes, like a slow network.
  final Duration? sendDelay;

  /// Bytes per second the peer receives, in order, while each send completes
  /// at once, like a socket that buffers.
  final int? bandwidth;
  final StreamController<List<int>> _incoming;
  Future<void> _delivered;
  late final InMemoryConnection _peer;
  bool _isConnected = true;
  bool _isFrozen = false;
  Future<void>? _closing;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  bool get isConnected => _isConnected;

  @override
  Future<void> send(List<int> data) async {
    final delay = sendDelay;
    if (delay != null) {
      await Future<void>.delayed(delay);
    }
    if (!_isConnected) {
      throw StateError('The in-memory connection is closed.');
    }
    onSend?.call(data);
    if (_isFrozen) {
      return;
    }

    final rate = bandwidth;
    if (rate == null) {
      _peer.receive(data);
      return;
    }
    final upload = Duration(microseconds: data.length * 1000000 ~/ rate);
    _delivered = _delivered
        .then((_) => Future<void>.delayed(upload))
        .then((_) => _isConnected ? _peer.receive(data) : null);
  }

  void receive(List<int> data) {
    if (_incoming.isClosed) {
      return;
    }
    _incoming.add(data);
  }

  void receiveError(Object error, [StackTrace? stackTrace]) {
    if (_incoming.isClosed) {
      return;
    }
    _incoming.addError(error, stackTrace);
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    if (_incoming.isClosed) {
      return;
    }
    _isConnected = false;
    await Future<void>.delayed(Duration.zero);
    if (!_isFrozen) {
      _peer._end();
    }
    _end();
  }

  void _end() {
    _isConnected = false;
    if (!_incoming.isClosed) {
      unawaited(_incoming.close());
    }
  }
}

class InMemoryLink {
  factory InMemoryLink({
    void Function(List<int> data)? onLocalSend,
    void Function(List<int> data)? onRemoteSend,
    Duration? sendDelay,
    int? uploadBandwidth,
  }) {
    final local = InMemoryConnection._(
      onSend: onLocalSend,
      sendDelay: sendDelay,
      bandwidth: uploadBandwidth,
    );
    final remote =
        InMemoryConnection._(onSend: onRemoteSend, sendDelay: sendDelay);
    local._peer = remote;
    remote._peer = local;
    return InMemoryLink._(local, remote);
  }

  InMemoryLink._(this.local, this.remote);

  final InMemoryConnection local;
  final InMemoryConnection remote;

  void breakLink([Object? error, StackTrace? stackTrace]) {
    local.receiveError(
      error ?? StateError('The in-memory link broke.'),
      stackTrace,
    );
  }

  Future<void> drop() => local.close();

  /// Loses every frame from now on, and tells neither side: a close ends only
  /// the side that makes it.
  void freeze() => local._isFrozen = remote._isFrozen = true;

  bool get isFrozen => local._isFrozen;
}

class InMemoryConnector implements TransportConnector {
  InMemoryConnector({
    required void Function(TransportConnection connection) accept,
    this.onLocalSend,
    this.onRemoteSend,
    this.sendDelay,
    this.uploadBandwidth,
  })  : _accept = accept,
        links = [],
        dials = 0,
        reachable = true;

  final void Function(TransportConnection connection) _accept;
  void Function(List<int> data)? onLocalSend;
  final void Function(List<int> data)? onRemoteSend;
  final Duration? sendDelay;

  /// Bytes per second from the client to the host; see
  /// [InMemoryConnection.bandwidth].
  final int? uploadBandwidth;
  final List<InMemoryLink> links;

  /// The calls to [connect], also the ones that failed.
  int dials;
  bool reachable;

  InMemoryLink get lastLink => links.last;

  Future<void> goOffline() {
    reachable = false;
    return lastLink.drop();
  }

  @override
  Future<TransportConnection> connect() async {
    dials++;
    if (!reachable) {
      throw StateError('The in-memory peer is unreachable.');
    }
    final link = InMemoryLink(
      onLocalSend: onLocalSend,
      onRemoteSend: onRemoteSend,
      sendDelay: sendDelay,
      uploadBandwidth: uploadBandwidth,
    );
    links.add(link);
    _accept(link.remote);
    return link.local;
  }
}
