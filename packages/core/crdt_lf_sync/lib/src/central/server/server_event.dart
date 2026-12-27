// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/server/event.dart';

/// The server event types of the server-client mode.
enum CentralServerEventType with ServerEventTypeValue {
  /// A client has requested a snapshot.
  /// The server accepts the request and creates a snapshot.
  clientDocumentStatusCreated,

  /// A client is out of sync
  clientOutOfSync,
}

/// Checks for the event types of the server-client mode.
extension CentralServerEventTypeChecks on ServerEventTypeValue {
  /// Whether the event is client document status created
  bool get isClientDocumentStatusCreated =>
      this == CentralServerEventType.clientDocumentStatusCreated;

  /// Whether the event is client out of sync
  bool get isClientOutOfSync => this == CentralServerEventType.clientOutOfSync;
}
