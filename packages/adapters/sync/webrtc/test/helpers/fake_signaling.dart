// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/peer.dart';

/// The zone value a [SentSignal] records.
const zoneProbe = #zoneProbe;

/// A payload that went through a [FakeSignalingHub], with the [zoneProbe]
/// value of the zone that sent it.
typedef SentSignal = ({PeerId from, PeerId to, String payload, Object? zone});

/// One in-memory room that holds [FakeSignalingChannel]s.
class FakeSignalingHub {
  FakeSignalingHub()
      : _members = {},
        sent = [];

  final Map<PeerId, FakeSignalingChannel> _members;

  /// Every payload sent, in order.
  final List<SentSignal> sent;

  /// A payload it answers `true` for fails to send.
  bool Function(String payload)? refuses;
}

/// A [SignalingChannel] on a [FakeSignalingHub].
class FakeSignalingChannel implements SignalingChannel {
  /// A channel on [_hub], not joined yet.
  FakeSignalingChannel(this._hub)
      : _status = StreamController<ConnectionStatus>.broadcast(),
        _peerEvents = StreamController<SignalingPeerEvent>.broadcast(),
        _payloads = StreamController<SignalingPayload>.broadcast(),
        _faults = StreamController<SyncFault>.broadcast(),
        _peers = {};

  final FakeSignalingHub _hub;
  final StreamController<ConnectionStatus> _status;
  final StreamController<SignalingPeerEvent> _peerEvents;
  final StreamController<SignalingPayload> _payloads;
  final StreamController<SyncFault> _faults;
  final Set<PeerId> _peers;

  @override
  String? room;

  @override
  PeerId? peerId;

  @override
  ConnectionStatus connectionStatusValue = ConnectionStatus.disconnected;

  @override
  Stream<ConnectionStatus> get connectionStatus => _status.stream;

  @override
  Set<PeerId> get peers => Set.unmodifiable(_peers);

  @override
  Stream<SignalingPeerEvent> get peerEvents => _peerEvents.stream;

  @override
  Stream<SignalingPayload> get payloads => _payloads.stream;

  @override
  Stream<ErrorMessage> get errors => const Stream.empty();

  @override
  Stream<SyncFault> get faults => _faults.stream;

  @override
  ErrorMessage? get refusal => null;

  /// Whether someone listens to [payloads].
  bool get hasPayloadListener => _payloads.hasListener;

  /// Loses the connection to the host, and reports [fault].
  void goDown(SyncFault fault) {
    _setStatus(ConnectionStatus.reconnecting);
    _faults.add(fault);
  }

  /// Delivers [payload] as if [from] sent it.
  void inject(PeerId from, String payload) =>
      _payloads.add(SignalingPayload(from: from, payload: payload));

  @override
  Future<bool> join({required String room, required PeerId peerId}) async {
    this.room = room;
    this.peerId = peerId;
    for (final MapEntry(key: other, value: channel) in _hub._members.entries) {
      _peers.add(other);
      channel
        .._peers.add(peerId)
        .._peerEvents.add(SignalingPeerEvent.joined(peerId));
    }
    _hub._members[peerId] = this;
    _setStatus(ConnectionStatus.connected);
    return true;
  }

  @override
  Future<void> send(PeerId to, String payload) {
    final from = peerId;
    if (from == null || !connectionStatusValue.isConnected) {
      throw StateError('[FakeSignalingChannel] join a room before sending.');
    }
    if (_hub.refuses?.call(payload) ?? false) {
      return Future.error(StateError('[FakeSignalingChannel] not sent.'));
    }
    _hub.sent.add(
      (from: from, to: to, payload: payload, zone: Zone.current[zoneProbe]),
    );
    final target = _hub._members[to];
    if (target != null) {
      Timer.run(() {
        if (!target._payloads.isClosed) {
          target.inject(from, payload);
        }
      });
    }
    return Future.value();
  }

  @override
  Future<void> leave() async {
    final self = peerId;
    if (self != null && identical(_hub._members[self], this)) {
      _hub._members.remove(self);
      for (final channel in _hub._members.values) {
        channel
          .._peers.remove(self)
          .._peerEvents.add(SignalingPeerEvent.left(self));
      }
    }
    room = null;
    peerId = null;
    _setStatus(ConnectionStatus.disconnected);
    final gone = [..._peers];
    _peers.clear();
    gone.map(SignalingPeerEvent.left).forEach(_peerEvents.add);
  }

  @override
  Future<void> close() async {
    await leave();
    await Future.wait([
      _status.close(),
      _peerEvents.close(),
      _payloads.close(),
      _faults.close(),
    ]);
  }

  void _setStatus(ConnectionStatus status) {
    connectionStatusValue = status;
    if (!_status.isClosed) {
      _status.add(status);
    }
  }
}
