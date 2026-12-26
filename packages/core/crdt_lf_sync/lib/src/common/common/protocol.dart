// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Class that handles the communication protocol.
class Protocol {
  /// The major version of the wire protocol this build speaks.
  static const int protocolVersion = 1;

  /// The version a frame that carries no version field speaks.
  static const int firstProtocolVersion = 1;

  /// Reads the protocol version out of a decoded frame.
  ///
  /// A frame without the field comes from a build that predates it, which by
  /// definition speaks [firstProtocolVersion].
  static int readVersion(Map<String, dynamic> json) =>
      json['protocolVersion'] as int? ?? firstProtocolVersion;

  /// Handshake timeout
  static const Duration handshakeTimeout = Duration(milliseconds: 5000);

  /// Ping timeout
  static const Duration pingTimeout = Duration(milliseconds: 30000);

  /// Ping interval
  static const Duration pingInterval = Duration(milliseconds: 15000);

  /// Client timeout (time after which a client is considered disconnected)
  static final Duration clientTimeout =
      Duration(seconds: pingInterval.inSeconds * 4);

  /// Maximum reconnect attempts
  static const int maxReconnectAttempts = 5;

  /// Reconnect interval
  static const Duration reconnectInterval = Duration(milliseconds: 1000);

  /// Maximum buffer size
  static const int maxBufferSize = 1024 * 1024; // 1MB

  /// The default largest frame sent whole, in bytes.
  ///
  /// A larger frame goes as fragments to a side that joins them, and whole to
  /// any other.
  static const int maxFrameSize = 64 * 1024; // 64 KiB

  /// The first bytes of a fragment of a large frame: `00 43 52 46`.
  ///
  /// A whole frame that starts with them also goes as fragments.
  static const List<int> fragmentMarker = [0x00, 0x43, 0x52, 0x46];

  /// The default cap, in bytes, on the fragmented messages a peer is joining.
  ///
  /// A message that grows past it is dropped.
  static const int maxMessageSize = 64 * 1024 * 1024; // 64 MiB

  /// Error handshake failed
  static const String errorHandshakeFailed = 'HANDSHAKE_FAILED';

  /// Error connection closed
  static const String errorConnectionClosed = 'CONNECTION_CLOSED';

  /// Error invalid message
  static const String errorInvalidMessage = 'INVALID_MESSAGE';

  /// Error timeout
  static const String errorTimeout = 'TIMEOUT';

  /// Error internal error
  static const String errorInternalError = 'INTERNAL_ERROR';

  /// Error document not found
  static const String errorDocumentNotFound = 'DOCUMENT_NOT_FOUND';

  /// Error client out of sync
  static const String errorOutOfSync = 'OUT_OF_SYNC';

  /// Error: the peer dropped a fragmented message larger than its
  /// [maxMessageSize].
  static const String errorMessageTooLarge = 'MESSAGE_TOO_LARGE';

  /// Error: the peer speaks a different [protocolVersion].
  static const String errorUnsupportedProtocolVersion =
      'UNSUPPORTED_PROTOCOL_VERSION';

  /// Error: the client cannot decode operations the server's document holds.
  ///
  /// Sent when the handshake capabilities miss an operation kind the server
  /// has (see `SyncCapabilities`). Permanent: only a newer client build fixes
  /// it.
  static const String errorUnsupportedClient = 'UNSUPPORTED_CLIENT';

  /// The error codes a client can never recover from by trying again.
  ///
  /// A refusal of the **build**: only a newer one changes the answer, so a
  /// client that hears one stops instead of reconnecting. Every other code in
  /// this class names something that can pass. A new terminal code belongs
  /// here, and nowhere else — the clients read this set rather than each
  /// naming the codes themselves.
  static const Set<String> terminalErrors = {
    errorUnsupportedProtocolVersion,
    errorUnsupportedClient,
  };
}
