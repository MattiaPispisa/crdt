// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/fragment.dart';

String _encodeChange(Change change) => base64Encode(change.toBytes());

Change _decodeChange(String value) => Change.fromBytes(base64Decode(value));

/// Peer message types (range `40-59`).
enum PeerMessageType implements MessageTypeValue {
  /// The opening message, sent by both peers of a link.
  peerHello(40),

  /// What the other peer lacks: an optional snapshot and changes.
  peerState(41),

  /// One change written by the sender.
  peerChange(42);

  const PeerMessageType(this.value);

  @override
  final int value;
}

/// Base class for peer messages.
abstract class PeerMessage extends Message {
  /// A peer message of [type] about the document [documentId].
  const PeerMessage(super.type, super.documentId);

  /// Decodes a peer message from [json].
  ///
  /// Returns `null` for type codes outside the peer range, so it can be
  /// chained with other decoders (like [Message.fromJson]).
  static Message? fromJson(Map<String, dynamic> json) {
    final type = json['type'] as int;
    final first = PeerMessageType.peerHello.value;
    if (type < first || type > PeerMessageType.peerChange.value) {
      return null;
    }

    switch (PeerMessageType.values[type - first]) {
      case PeerMessageType.peerHello:
        return PeerHelloMessage.fromJson(json);
      case PeerMessageType.peerState:
        return PeerStateMessage.fromJson(json);
      case PeerMessageType.peerChange:
        return PeerChangeMessage.fromJson(json);
    }
  }
}

/// The opening message of a peer: who it is and what it holds and reads.
class PeerHelloMessage extends PeerMessage implements OpeningMessage {
  /// The hello of [author], which holds [versionVector] of [documentId].
  const PeerHelloMessage({
    required String documentId,
    required this.author,
    required this.versionVector,
    this.protocolVersion = Protocol.protocolVersion,
    this.capabilities,
    this.acceptsFragments = false,
    this.auth,
    this.maxMessageSize,
  }) : super(PeerMessageType.peerHello, documentId);

  /// Decodes a hello from [json]; absent optional fields take their
  /// defaults.
  factory PeerHelloMessage.fromJson(Map<String, dynamic> json) {
    final capabilities = json['capabilities'];

    return PeerHelloMessage(
      documentId: json['documentId'] as String,
      author: PeerId.parse(json['author'] as String),
      versionVector: VersionVector.fromBytes(
        base64Decode(json['versionVector'] as String),
      ),
      protocolVersion: Protocol.readVersion(json),
      capabilities: capabilities != null
          ? SyncCapabilities.fromJson(
              capabilities as Map<String, dynamic>,
              complete: json['capabilitiesComplete'] as bool? ?? false,
            )
          : null,
      acceptsFragments: json['acceptsFragments'] as bool? ?? false,
      auth: json['auth'] as String?,
      maxMessageSize: json['maxMessageSize'] as int?,
    );
  }

  /// The peer id of the sender.
  final PeerId author;

  /// The version vector of the sender's document.
  final VersionVector versionVector;

  /// The wire protocol major version the sender speaks.
  final int protocolVersion;

  /// What the sender can read, or `null` when it declares nothing.
  final SyncCapabilities? capabilities;

  /// Whether the sender joins [FragmentMessage]s; absent on the wire means
  /// `false`.
  @override
  final bool acceptsFragments;

  /// The data of the sender's peer authenticator, if any.
  final String? auth;

  /// The largest message the sender takes in, in bytes; `null` when it does
  /// not say.
  final int? maxMessageSize;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'author': author.toString(),
      'versionVector': base64Encode(versionVector.toBytes()),
      'protocolVersion': protocolVersion,
      if (capabilities != null) ...{
        'capabilities': capabilities!.toJson(),
        if (capabilities!.complete) 'capabilitiesComplete': true,
      },
      if (acceptsFragments) 'acceptsFragments': true,
      if (auth != null) 'auth': auth,
      if (maxMessageSize != null) 'maxMessageSize': maxMessageSize,
    };
  }

  @override
  String toString() {
    return 'PeerHelloMessage(documentId: $documentId, author: $author, '
        'versionVector: $versionVector, protocolVersion: $protocolVersion, '
        'capabilities: $capabilities, acceptsFragments: $acceptsFragments, '
        'auth: ${auth != null}, maxMessageSize: $maxMessageSize)';
  }
}

/// What the receiver lacks: an optional [snapshot] and [changes].
class PeerStateMessage extends PeerMessage {
  /// What the receiver lacks of [documentId].
  const PeerStateMessage({
    required String documentId,
    required this.changes,
    this.snapshot,
  }) : super(PeerMessageType.peerState, documentId);

  /// Decodes a state message from [json].
  factory PeerStateMessage.fromJson(Map<String, dynamic> json) {
    final snapshot = json['snapshot'] as String?;
    return PeerStateMessage(
      documentId: json['documentId'] as String,
      snapshot:
          snapshot != null ? Snapshot.fromBytes(base64Decode(snapshot)) : null,
      changes: [
        for (final change in json['changes'] as List<dynamic>)
          _decodeChange(change as String),
      ],
    );
  }

  /// The sender's snapshot, sent when the receiver lacks changes it pruned.
  final Snapshot? snapshot;

  /// The changes the receiver lacks.
  final List<Change> changes;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      if (snapshot != null) 'snapshot': base64Encode(snapshot!.toBytes()),
      'changes': changes.map(_encodeChange).toList(),
    };
  }

  @override
  String toString() {
    return 'PeerStateMessage(documentId: $documentId, '
        'snapshot: ${snapshot?.id}, changes: ${changes.length})';
  }
}

/// One [change] written by the sender.
class PeerChangeMessage extends PeerMessage {
  /// One [change] of [documentId].
  const PeerChangeMessage({
    required String documentId,
    required this.change,
  }) : super(PeerMessageType.peerChange, documentId);

  /// Decodes a change message from [json].
  factory PeerChangeMessage.fromJson(Map<String, dynamic> json) {
    return PeerChangeMessage(
      documentId: json['documentId'] as String,
      change: _decodeChange(json['change'] as String),
    );
  }

  /// The change.
  final Change change;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'change': _encodeChange(change),
    };
  }

  @override
  String toString() {
    return 'PeerChangeMessage(documentId: $documentId, change: ${change.id})';
  }
}
