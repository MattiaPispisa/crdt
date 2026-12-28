// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// The type of a [ServerEvent].
///
/// [ServerEventType] holds the shared ones. A communication mode can add its
/// own.
mixin ServerEventTypeValue implements Enum {
  /// Whether the event is started
  bool get isStarted => this == ServerEventType.started;

  /// Whether the event is stopped
  bool get isStopped => this == ServerEventType.stopped;

  /// Whether the event is client connected
  bool get isClientConnected => this == ServerEventType.clientConnected;

  /// Whether the event is client handshake
  bool get isClientHandshake => this == ServerEventType.clientHandshake;

  /// Whether the event is client change applied
  bool get isClientChangeApplied => this == ServerEventType.clientChangeApplied;

  /// Whether the event is client ping request
  bool get isClientPingRequest => this == ServerEventType.clientPingRequest;

  /// Whether the event is client disconnected
  bool get isClientDisconnected => this == ServerEventType.clientDisconnected;

  /// Whether the event is an error
  bool get isError => this == ServerEventType.error;

  /// Whether the event is a broadcast event
  bool get isMessageBroadcasted => this == ServerEventType.messageBroadcasted;

  /// Whether the event is a sent event
  bool get isMessageSent => this == ServerEventType.messageSent;

  /// Whether the event is a snapshot created event
  bool get isSnapshotCreated => this == ServerEventType.snapshotCreated;
}

/// The server event types that no communication mode owns.
enum ServerEventType with ServerEventTypeValue {
  /// The server has been started
  started,

  /// The server has been stopped
  stopped,

  /// A client has connected.
  clientConnected,

  /// A client has completed the handshake.
  clientHandshake,

  /// A client has sent changes, and the server has taken them in.
  clientChangeApplied,

  /// A client has requested a ping
  clientPingRequest,

  /// A client has disconnected
  clientDisconnected,

  /// An error has occurred
  error,

  /// A message has been broadcasted to clients
  messageBroadcasted,

  /// A message has been sent to a client
  messageSent,

  /// A snapshot replaced the history it covers.
  snapshotCreated,
}

/// Class representing a server event
class ServerEvent {
  /// Constructor
  const ServerEvent({
    required this.type,
    required this.message,
    this.data,
    this.error,
    this.stackTrace,
  });

  /// The event type
  final ServerEventTypeValue type;

  /// What happened, ready to log.
  ///
  /// The wording can change in any release: branch on [type] and [error].
  final String message;

  /// Additional data associated with the event (optional)
  final Map<String, dynamic>? data;

  /// The error behind a [ServerEventType.error] event; `null` when no
  /// exception caused it.
  final Object? error;

  /// Where [error] was thrown; `null` when there is none.
  final StackTrace? stackTrace;

  @override
  String toString() {
    final cause = error == null ? '' : ', error: $error';
    return 'ServerEvent(type: $type, message: $message, data: $data$cause)';
  }
}
