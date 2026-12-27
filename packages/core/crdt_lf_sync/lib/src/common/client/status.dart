// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Enum that represents the status of the connection
enum ConnectionStatus {
  /// The client is connected
  connected,

  /// The client is disconnected
  disconnected,

  /// The client is connecting
  connecting,

  /// The client is reconnecting
  reconnecting,

  /// An error occurred in the connection
  error,

  /// The other side refused this build; the client never leaves this status
  unsupported;

  /// Whether the client is connected
  bool get isConnected => this == connected;

  /// Whether the client is disconnected
  bool get isDisconnected => this == disconnected;

  /// Whether the client is connecting
  bool get isConnecting => this == connecting;

  /// Whether the client is reconnecting
  bool get isReconnecting => this == reconnecting;

  /// Whether the client is in an error state
  bool get isError => this == error;

  /// Whether the other side refused this build
  bool get isUnsupported => this == unsupported;
}
