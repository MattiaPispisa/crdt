// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// The strings of the signaling over WebSocket.
@internal
abstract final class SignalingStrings {
  static const connectionClosed = '[WebSocketConnection] is closed.';
  static const unreadableFrame =
      '[WebSocketConnection] a frame is neither bytes nor text.';

  static String serverStarted(String host, int port) =>
      'Signaling server started on $host:$port';

  static String httpServerError(Object error) => 'HTTP server error: $error';

  static String upgradeFailed(Object error) =>
      'Failed to accept a WebSocket connection: $error';
}
