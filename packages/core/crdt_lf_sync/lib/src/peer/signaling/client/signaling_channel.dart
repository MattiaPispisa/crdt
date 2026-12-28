// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/status.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';

/// Whether a [SignalingPeerEvent] is a join or a leave.
enum SignalingPeerEventType {
  /// The peer is now in the room.
  joined,

  /// The peer is no longer in the room.
  left,
}

/// A peer that joined or left the room.
class SignalingPeerEvent {
  /// [peerId] joined the room.
  const SignalingPeerEvent.joined(this.peerId)
      : type = SignalingPeerEventType.joined;

  /// [peerId] left the room.
  const SignalingPeerEvent.left(this.peerId)
      : type = SignalingPeerEventType.left;

  /// Whether the peer joined or left.
  final SignalingPeerEventType type;

  /// The peer.
  final PeerId peerId;

  @override
  bool operator ==(Object other) =>
      other is SignalingPeerEvent &&
      other.type == type &&
      other.peerId == peerId;

  @override
  int get hashCode => Object.hash(type, peerId);

  @override
  String toString() => 'SignalingPeerEvent(${type.name}: $peerId)';
}

/// An opaque [payload] that the peer [from] sent to this peer.
class SignalingPayload {
  /// [payload] from [from].
  const SignalingPayload({required this.from, required this.payload});

  /// The sender.
  final PeerId from;

  /// The opaque payload.
  final String payload;

  @override
  String toString() =>
      'SignalingPayload(from: $from, payload: ${payload.length} chars)';
}

/// A room where peers find each other and exchange opaque payloads.
abstract interface class SignalingChannel {
  /// The room joined (or being joined), `null` before [join] and after
  /// [leave].
  String? get room;

  /// The peer id of this channel in [room].
  PeerId? get peerId;

  /// The current status: [ConnectionStatus.connected] once in the room.
  ConnectionStatus get connectionStatusValue;

  /// The status changes.
  Stream<ConnectionStatus> get connectionStatus;

  /// The other peers in the room, as last known.
  Set<PeerId> get peers;

  /// The peers that join and leave the room.
  Stream<SignalingPeerEvent> get peerEvents;

  /// The payloads other peers send to this one.
  Stream<SignalingPayload> get payloads;

  /// The errors the host sends.
  Stream<ErrorMessage> get errors;

  /// The failures of this channel: of the connection to the host, and what
  /// the host refuses or reports. Broadcast, and nothing is replayed.
  Stream<SyncFault> get faults;

  /// The error that refused the last join or ended the membership, `null`
  /// while none.
  ErrorMessage? get refusal;

  /// Joins [room] as [peerId]; `true` once in the room.
  ///
  /// The channel joins again after each reconnect, until [leave] or [close].
  Future<bool> join({required String room, required PeerId peerId});

  /// Sends [payload] to the peer [to] of the room.
  Future<void> send(PeerId to, String payload);

  /// Leaves the room. [join] can run again.
  Future<void> leave();

  /// Leaves the room and ends the streams.
  Future<void> close();
}
