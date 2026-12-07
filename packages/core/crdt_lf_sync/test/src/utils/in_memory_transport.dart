// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/client.dart';

class InMemoryConnection implements TransportConnection {
  InMemoryConnection._({this.onSend, this.sendDelay})
      : _incoming = StreamController<List<int>>.broadcast();

  final void Function(List<int> data)? onSend;

  /// How long each send takes, like a slow network.
  final Duration? sendDelay;
  final StreamController<List<int>> _incoming;
  late final InMemoryConnection _peer;
  bool _isConnected = true;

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
    _peer.receive(data);
  }

  void receive(List<int> data) {
    if (_incoming.isClosed) {
      return;
    }
    _incoming.add(data);
  }

  void receiveError(Object error) {
    if (_incoming.isClosed) {
      return;
    }
    _incoming.addError(error);
  }

  @override
  Future<void> close() async {
    _end();
    _peer._end();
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
  }) {
    final local =
        InMemoryConnection._(onSend: onLocalSend, sendDelay: sendDelay);
    final remote =
        InMemoryConnection._(onSend: onRemoteSend, sendDelay: sendDelay);
    local._peer = remote;
    remote._peer = local;
    return InMemoryLink._(local, remote);
  }

  InMemoryLink._(this.local, this.remote);

  final InMemoryConnection local;
  final InMemoryConnection remote;

  void breakLink([Object? error]) {
    local.receiveError(error ?? StateError('The in-memory link broke.'));
  }

  Future<void> drop() => local.close();
}

class InMemoryConnector implements TransportConnector {
  InMemoryConnector({
    required void Function(TransportConnection connection) accept,
    this.onLocalSend,
    this.onRemoteSend,
    this.sendDelay,
  })  : _accept = accept,
        links = [],
        reachable = true;

  final void Function(TransportConnection connection) _accept;
  final void Function(List<int> data)? onLocalSend;
  final void Function(List<int> data)? onRemoteSend;
  final Duration? sendDelay;
  final List<InMemoryLink> links;
  bool reachable;

  InMemoryLink get lastLink => links.last;

  Future<void> goOffline() {
    reachable = false;
    return lastLink.drop();
  }

  @override
  Future<TransportConnection> connect() async {
    if (!reachable) {
      throw StateError('The in-memory peer is unreachable.');
    }
    final link = InMemoryLink(
      onLocalSend: onLocalSend,
      onRemoteSend: onRemoteSend,
      sendDelay: sendDelay,
    );
    links.add(link);
    _accept(link.remote);
    return link.local;
  }
}
