// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Constants of the server-client protocol.
class CentralProtocol {
  /// Maximum reconnect attempts
  static const int maxReconnectAttempts = 5;

  /// Reconnect interval
  static const Duration reconnectInterval = Duration(milliseconds: 1000);

  /// Error client out of sync
  static const String errorOutOfSync = 'OUT_OF_SYNC';
}
