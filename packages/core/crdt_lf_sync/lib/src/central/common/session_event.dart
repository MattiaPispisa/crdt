// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';

/// Session event types of the CRDT-aware sync protocol (server-client mode).
enum CentralSessionEventType implements SessionEventTypeValue {
  /// Handshake completed
  handshakeCompleted,

  /// Document status created
  documentStatusCreated,

  /// Change applied
  changeApplied,

  /// Client is out of sync
  clientOutOfSync,
}

/// Base class for the server-client (CRDT-aware) session events.
abstract class CentralSessionEvent extends SessionEvent {
  /// Constructor
  const CentralSessionEvent({
    required super.sessionId,
    required super.message,
    required CentralSessionEventType super.type,
  });

  @override
  CentralSessionEventType get type => super.type as CentralSessionEventType;
}

/// Session event for a change applied to the server document.
class CentralSessionEventChangeApplied extends CentralSessionEvent {
  /// Constructor
  const CentralSessionEventChangeApplied({
    required super.sessionId,
    required super.message,
    required this.change,
    required this.documentId,
  }) : super(type: CentralSessionEventType.changeApplied);

  /// The change that was received
  final Change change;

  /// The document id
  final String documentId;
}

/// Session event for a generic sync event (handshake completed, document
/// status created, client out of sync).
class CentralSessionEventGeneric extends CentralSessionEvent {
  /// Constructor
  const CentralSessionEventGeneric({
    required super.sessionId,
    required super.message,
    required super.type,
    this.data,
  });

  /// The data associated with the event
  final Map<String, dynamic>? data;
}
