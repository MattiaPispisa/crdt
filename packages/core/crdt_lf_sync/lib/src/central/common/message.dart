// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart'
    show OpeningMessage;

/// Base64-encodes the binary representation of [change].
String _encodeChange(Change change) => base64Encode(change.toBytes());

/// Decodes a base64-encoded [Change].
Change _decodeChange(String value) => Change.fromBytes(base64Decode(value));

/// Base64-encodes the binary representation of [vector].
String _encodeVersionVector(VersionVector vector) =>
    base64Encode(vector.toBytes());

/// Decodes a base64-encoded [VersionVector].
VersionVector _decodeVersionVector(String value) =>
    VersionVector.fromBytes(base64Decode(value));

/// Base64-encodes the binary representation of [snapshot].
String _encodeSnapshot(Snapshot snapshot) => base64Encode(snapshot.toBytes());

/// Decodes a base64-encoded [Snapshot].
Snapshot _decodeSnapshot(String value) =>
    Snapshot.fromBytes(base64Decode(value));

/// The message types of the server-client mode.
///
/// They use the codes `0-19` that [MessageType] leaves free.
enum CentralMessageType implements MessageTypeValue {
  /// Handshake request message sent from client to server
  handshakeRequest(0),

  /// Handshake response message sent from server to client
  handshakeResponse(1),

  /// Message containing a CRDT change
  change(2),

  /// Message containing a full snapshot
  documentStatus(3),

  /// Document status request message sent from client to server
  documentStatusRequest(4),

  /// Message containing a set of changes
  changes(8);

  const CentralMessageType(this.value);

  @override
  final int value;
}

/// Base class for the CRDT-aware sync protocol messages (server-client mode).
///
/// These messages carry decoded CRDT payloads (`Change`, `Snapshot`,
/// `VersionVector`) and use the codes of [CentralMessageType].
abstract class CentralMessage extends Message {
  /// Constructor
  const CentralMessage(super.type, super.documentId);

  /// Create a change message
  factory CentralMessage.change({
    required String documentId,
    required Change change,
  }) {
    return ChangeMessage(
      documentId: documentId,
      change: change,
    );
  }

  /// Create a changes message
  factory CentralMessage.changes({
    required String documentId,
    required List<Change> changes,
  }) {
    return ChangesMessage(documentId: documentId, changes: changes);
  }

  /// Create a document status message
  factory CentralMessage.documentStatus({
    required String documentId,
    required Snapshot? snapshot,
    required List<Change>? changes,
    required VersionVector versionVector,
  }) {
    return DocumentStatusMessage(
      documentId: documentId,
      snapshot: snapshot,
      changes: changes,
      versionVector: versionVector,
    );
  }

  /// Create a document status request message
  factory CentralMessage.documentStatusRequest({
    required String documentId,
    required VersionVector? versionVector,
  }) {
    return DocumentStatusRequestMessage(
      documentId: documentId,
      versionVector: versionVector,
    );
  }

  /// Decodes a sync message from [json].
  ///
  /// Returns `null` for type codes outside the sync protocol, so it can be
  /// chained with other decoders (like [Message.fromJson]).
  static Message? fromJson(Map<String, dynamic> json) {
    final type = json['type'] as int;
    if (type == CentralMessageType.handshakeRequest.value) {
      return HandshakeRequestMessage.fromJson(json);
    }
    if (type == CentralMessageType.handshakeResponse.value) {
      return HandshakeResponseMessage.fromJson(json);
    }
    if (type == CentralMessageType.change.value) {
      return ChangeMessage.fromJson(json);
    }
    if (type == CentralMessageType.changes.value) {
      return ChangesMessage.fromJson(json);
    }
    if (type == CentralMessageType.documentStatus.value) {
      return DocumentStatusMessage.fromJson(json);
    }
    if (type == CentralMessageType.documentStatusRequest.value) {
      return DocumentStatusRequestMessage.fromJson(json);
    }
    return null;
  }
}

/// Handshake request message sent from client to server.
class HandshakeRequestMessage extends CentralMessage implements OpeningMessage {
  /// Constructor
  const HandshakeRequestMessage({
    required this.versionVector,
    required String documentId,
    required this.author,
    this.protocolVersion = Protocol.protocolVersion,
    this.capabilities,
    this.acceptsFragments = false,
  }) : super(CentralMessageType.handshakeRequest, documentId);

  /// Create a handshake message from a JSON map
  factory HandshakeRequestMessage.fromJson(Map<String, dynamic> json) {
    final capabilities = json['capabilities'];

    return HandshakeRequestMessage(
      versionVector: _decodeVersionVector(json['versionVector'] as String),
      documentId: json['documentId'] as String,
      author: PeerId.parse(json['author'] as String),
      protocolVersion: Protocol.readVersion(json),
      capabilities: capabilities != null
          ? SyncCapabilities.fromJson(
              capabilities as Map<String, dynamic>,
              complete: json['capabilitiesComplete'] as bool? ?? false,
            )
          : null,
      acceptsFragments: json['acceptsFragments'] as bool? ?? false,
    );
  }

  /// The client version vector
  final VersionVector versionVector;

  /// The author of the message
  final PeerId author;

  /// The wire protocol major version the client speaks.
  ///
  /// The server refuses a value different from its own
  /// [Protocol.protocolVersion], with the error code
  /// [Protocol.errorUnsupportedProtocolVersion].
  final int protocolVersion;

  /// The operation kinds the client can decode, or `null` when it declares
  /// none.
  ///
  /// `null` means the client is from a build that predates the field, so the
  /// server has nothing to compare and lets it through.
  final SyncCapabilities? capabilities;

  /// Whether the client joins fragments; absent on the wire means
  /// `false`.
  @override
  final bool acceptsFragments;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'author': author.toString(),
      'versionVector': _encodeVersionVector(versionVector),
      'protocolVersion': protocolVersion,
      if (capabilities != null) ...{
        'capabilities': capabilities!.toJson(),
        // Absent means "not complete", which is what a peer that predates the
        // field meant too.
        if (capabilities!.complete) 'capabilitiesComplete': true,
      },
      if (acceptsFragments) 'acceptsFragments': true,
    };
  }

  @override
  String toString() {
    return 'HandshakeRequestMessage(versionVector: $versionVector, '
        'documentId: $documentId, author: $author, '
        'protocolVersion: $protocolVersion, capabilities: $capabilities, '
        'acceptsFragments: $acceptsFragments)';
  }
}

/// Handshake response message sent from server to client.
class HandshakeResponseMessage extends CentralMessage
    implements OpeningMessage {
  /// Constructor
  const HandshakeResponseMessage({
    required String documentId,
    required this.sessionId,
    required this.versionVector,
    this.snapshot,
    this.changes,
    this.protocolVersion = Protocol.protocolVersion,
    this.acceptsFragments = false,
  }) : super(CentralMessageType.handshakeResponse, documentId);

  /// Create a handshake response message from a JSON map
  factory HandshakeResponseMessage.fromJson(Map<String, dynamic> json) {
    return HandshakeResponseMessage(
      documentId: json['documentId'] as String,
      snapshot: json['snapshot'] != null
          ? _decodeSnapshot(json['snapshot'] as String)
          : null,
      changes: json['changes'] != null
          ? (json['changes'] as List<dynamic>)
              .map((c) => _decodeChange(c as String))
              .toList()
          : null,
      sessionId: json['sessionId'] as String,
      versionVector: _decodeVersionVector(json['versionVector'] as String),
      protocolVersion: Protocol.readVersion(json),
      acceptsFragments: json['acceptsFragments'] as bool? ?? false,
    );
  }

  /// The snapshot, if present
  final Snapshot? snapshot;

  /// The missing changes, if present
  final List<Change>? changes;

  /// The session ID to which the message refers
  final String sessionId;

  /// The server version vector after applying snapshot and changes
  final VersionVector versionVector;

  /// The wire protocol major version the server speaks.
  ///
  /// The server only answers a client it accepts, so this always matches. It
  /// is echoed so a newer client can tell an older server apart from one that
  /// simply never sent the field.
  final int protocolVersion;

  /// Whether the server joins fragments; absent on the wire means
  /// `false`.
  @override
  final bool acceptsFragments;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'snapshot': snapshot != null ? _encodeSnapshot(snapshot!) : null,
      'changes': changes?.map(_encodeChange).toList(),
      'sessionId': sessionId,
      'versionVector': _encodeVersionVector(versionVector),
      'protocolVersion': protocolVersion,
      if (acceptsFragments) 'acceptsFragments': true,
    };
  }

  @override
  String toString() {
    return 'HandshakeResponseMessage(snapshot: $snapshot, '
        'changes: $changes, sessionId: $sessionId,'
        ' versionVector: $versionVector, protocolVersion: $protocolVersion,'
        ' acceptsFragments: $acceptsFragments)';
  }
}

/// Message containing a CRDT change.
class ChangeMessage extends CentralMessage {
  /// Constructor
  const ChangeMessage({
    required this.change,
    required String documentId,
  }) : super(CentralMessageType.change, documentId);

  /// Create a change message from a JSON map
  factory ChangeMessage.fromJson(Map<String, dynamic> json) {
    return ChangeMessage(
      change: _decodeChange(json['change'] as String),
      documentId: json['documentId'] as String,
    );
  }

  /// The CRDT change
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
    return 'ChangeMessage(change: $change, documentId: $documentId)';
  }
}

/// Message containing a set of changes.
class ChangesMessage extends CentralMessage {
  /// Constructor
  const ChangesMessage({
    required this.changes,
    required String documentId,
  }) : super(CentralMessageType.changes, documentId);

  /// Create a changes message from a JSON map
  factory ChangesMessage.fromJson(Map<String, dynamic> json) {
    return ChangesMessage(
      changes: (json['changes'] as List<dynamic>)
          .map((c) => _decodeChange(c as String))
          .toList(),
      documentId: json['documentId'] as String,
    );
  }

  /// The CRDT [Change]s
  final List<Change> changes;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'changes': changes.map(_encodeChange).toList(),
    };
  }

  @override
  String toString() {
    return 'ChangesMessage(changes: $changes, documentId: $documentId)';
  }
}

/// Message containing a full snapshot.
class DocumentStatusMessage extends CentralMessage {
  /// Constructor
  const DocumentStatusMessage({
    required String documentId,
    required this.versionVector,
    this.snapshot,
    this.changes,
  }) : super(CentralMessageType.documentStatus, documentId);

  /// Create a snapshot message from a JSON map
  factory DocumentStatusMessage.fromJson(Map<String, dynamic> json) {
    return DocumentStatusMessage(
      snapshot: json['snapshot'] != null
          ? _decodeSnapshot(json['snapshot'] as String)
          : null,
      documentId: json['documentId'] as String,
      changes: json['changes'] != null
          ? (json['changes'] as List<dynamic>)
              .map((c) => _decodeChange(c as String))
              .toList()
          : null,
      versionVector: _decodeVersionVector(json['versionVector'] as String),
    );
  }

  /// The CRDT snapshot
  final Snapshot? snapshot;

  /// The CRDT changes
  final List<Change>? changes;

  /// The server version vector after applying snapshot and changes
  final VersionVector versionVector;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'snapshot': snapshot != null ? _encodeSnapshot(snapshot!) : null,
      'changes': changes?.map(_encodeChange).toList(),
      'versionVector': _encodeVersionVector(versionVector),
    };
  }

  @override
  String toString() {
    return 'DocumentStatusMessage(snapshot: $snapshot, '
        'changes: $changes, documentId: $documentId,'
        ' versionVector: $versionVector)';
  }
}

/// Snapshot request message sent from client to server.
class DocumentStatusRequestMessage extends CentralMessage {
  /// Constructor
  const DocumentStatusRequestMessage({
    required String documentId,
    this.versionVector,
  }) : super(CentralMessageType.documentStatusRequest, documentId);

  /// Create a snapshot request message from a JSON map
  factory DocumentStatusRequestMessage.fromJson(Map<String, dynamic> json) {
    return DocumentStatusRequestMessage(
      versionVector: json['versionVector'] != null
          ? _decodeVersionVector(json['versionVector'] as String)
          : null,
      documentId: json['documentId'] as String,
    );
  }

  /// The client version vector
  final VersionVector? versionVector;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'versionVector':
          versionVector != null ? _encodeVersionVector(versionVector!) : null,
    };
  }

  @override
  String toString() {
    return 'DocumentStatusRequestMessage(versionVector: $versionVector, '
        'documentId: $documentId)';
  }
}
