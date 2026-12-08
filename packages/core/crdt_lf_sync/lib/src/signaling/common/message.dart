// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';

/// Signaling message types (range `60-79`).
enum SignalingMessageType implements MessageTypeValue {
  /// Join a room, client to host.
  signalingJoin(60),

  /// The join is accepted, with the peers already in the room; host to client.
  signalingJoined(61),

  /// A peer joined the room, host to the other peers.
  signalingPeerJoined(62),

  /// A peer left the room, host to the other peers.
  signalingPeerLeft(63),

  /// An opaque payload for one peer of the room, through the host.
  signalingSignal(64);

  const SignalingMessageType(this.value);

  @override
  final int value;
}

/// Base class for signaling messages.
///
/// [Message.documentId] is the room. The host never reads a payload.
abstract class SignalingMessage extends Message {
  /// A signaling message of [type] about the room [documentId].
  const SignalingMessage(super.type, super.documentId);

  /// Decodes a signaling message from [json].
  ///
  /// Returns `null` for type codes outside the signaling range, so it can be
  /// chained with other decoders (like [Message.fromJson]).
  static Message? fromJson(Map<String, dynamic> json) {
    final type = json['type'] as int;
    final first = SignalingMessageType.signalingJoin.value;
    if (type < first || type > SignalingMessageType.signalingSignal.value) {
      return null;
    }

    switch (SignalingMessageType.values[type - first]) {
      case SignalingMessageType.signalingJoin:
        return SignalingJoinMessage.fromJson(json);
      case SignalingMessageType.signalingJoined:
        return SignalingJoinedMessage.fromJson(json);
      case SignalingMessageType.signalingPeerJoined:
        return SignalingPeerJoinedMessage.fromJson(json);
      case SignalingMessageType.signalingPeerLeft:
        return SignalingPeerLeftMessage.fromJson(json);
      case SignalingMessageType.signalingSignal:
        return SignalingSignalMessage.fromJson(json);
    }
  }
}

/// Join request: [peerId] joins the room [documentId].
class SignalingJoinMessage extends SignalingMessage {
  /// [peerId] joins the room [documentId], with an optional [token].
  const SignalingJoinMessage({
    required String documentId,
    required this.peerId,
    this.token,
    this.protocolVersion = Protocol.protocolVersion,
  }) : super(SignalingMessageType.signalingJoin, documentId);

  /// Decodes a join message from [json].
  factory SignalingJoinMessage.fromJson(Map<String, dynamic> json) {
    return SignalingJoinMessage(
      documentId: json['documentId'] as String,
      peerId: PeerId.parse(json['peerId'] as String),
      token: json['token'] as String?,
      protocolVersion: Protocol.readVersion(json),
    );
  }

  /// The joining peer.
  final PeerId peerId;

  /// The credential the host's authorize callback reads, if any.
  final String? token;

  /// The wire protocol major version the client speaks.
  final int protocolVersion;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'peerId': peerId.toString(),
      if (token != null) 'token': token,
      'protocolVersion': protocolVersion,
    };
  }

  @override
  String toString() {
    return 'SignalingJoinMessage(documentId: $documentId, peerId: $peerId, '
        'token: ${token != null}, protocolVersion: $protocolVersion)';
  }
}

/// Join response: the client is in the room, with [peers].
class SignalingJoinedMessage extends SignalingMessage {
  /// The joiner is in the room [documentId], with [peers].
  const SignalingJoinedMessage({
    required String documentId,
    required this.peers,
    this.protocolVersion = Protocol.protocolVersion,
  }) : super(SignalingMessageType.signalingJoined, documentId);

  /// Decodes a joined message from [json].
  factory SignalingJoinedMessage.fromJson(Map<String, dynamic> json) {
    return SignalingJoinedMessage(
      documentId: json['documentId'] as String,
      peers: (json['peers'] as List<dynamic>)
          .map((peer) => PeerId.parse(peer as String))
          .toList(),
      protocolVersion: Protocol.readVersion(json),
    );
  }

  /// The other peers in the room.
  final List<PeerId> peers;

  /// The wire protocol major version the host speaks.
  final int protocolVersion;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'peers': peers.map((peer) => peer.toString()).toList(),
      'protocolVersion': protocolVersion,
    };
  }

  @override
  String toString() {
    return 'SignalingJoinedMessage(documentId: $documentId, peers: $peers, '
        'protocolVersion: $protocolVersion)';
  }
}

/// [peerId] joined the room.
class SignalingPeerJoinedMessage extends SignalingMessage {
  /// [peerId] joined the room [documentId].
  const SignalingPeerJoinedMessage({
    required String documentId,
    required this.peerId,
  }) : super(SignalingMessageType.signalingPeerJoined, documentId);

  /// Decodes a peer joined message from [json].
  factory SignalingPeerJoinedMessage.fromJson(Map<String, dynamic> json) {
    return SignalingPeerJoinedMessage(
      documentId: json['documentId'] as String,
      peerId: PeerId.parse(json['peerId'] as String),
    );
  }

  /// The peer that joined.
  final PeerId peerId;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'peerId': peerId.toString(),
    };
  }

  @override
  String toString() {
    return 'SignalingPeerJoinedMessage(documentId: $documentId, '
        'peerId: $peerId)';
  }
}

/// [peerId] left the room.
class SignalingPeerLeftMessage extends SignalingMessage {
  /// [peerId] left the room [documentId].
  const SignalingPeerLeftMessage({
    required String documentId,
    required this.peerId,
  }) : super(SignalingMessageType.signalingPeerLeft, documentId);

  /// Decodes a peer left message from [json].
  factory SignalingPeerLeftMessage.fromJson(Map<String, dynamic> json) {
    return SignalingPeerLeftMessage(
      documentId: json['documentId'] as String,
      peerId: PeerId.parse(json['peerId'] as String),
    );
  }

  /// The peer that left.
  final PeerId peerId;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'peerId': peerId.toString(),
    };
  }

  @override
  String toString() {
    return 'SignalingPeerLeftMessage(documentId: $documentId, '
        'peerId: $peerId)';
  }
}

/// An opaque [payload] for the peer [to], sent by [from].
///
/// A client leaves [from] out; the host sets it to the sender's peer id.
class SignalingSignalMessage extends SignalingMessage {
  /// [payload] for [to] in the room [documentId].
  const SignalingSignalMessage({
    required String documentId,
    required this.to,
    required this.payload,
    this.from,
  }) : super(SignalingMessageType.signalingSignal, documentId);

  /// Decodes a signal message from [json].
  factory SignalingSignalMessage.fromJson(Map<String, dynamic> json) {
    final from = json['from'] as String?;
    return SignalingSignalMessage(
      documentId: json['documentId'] as String,
      to: PeerId.parse(json['to'] as String),
      from: from == null ? null : PeerId.parse(from),
      payload: json['payload'] as String,
    );
  }

  /// The target peer.
  final PeerId to;

  /// The sender, set by the host.
  final PeerId? from;

  /// The opaque payload.
  final String payload;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'to': to.toString(),
      if (from != null) 'from': from.toString(),
      'payload': payload,
    };
  }

  @override
  String toString() {
    return 'SignalingSignalMessage(documentId: $documentId, to: $to, '
        'from: $from, payload: ${payload.length} chars)';
  }
}
