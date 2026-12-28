// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// The strings of the WebSocket transport and of its servers.
@internal
abstract final class WebSocketStrings {
  static const unreadableFrame =
      '[frameToBytes] a frame is neither bytes nor text.';
  static const serverStopped = 'Server stopped';

  static String serverStarted(String host, int port) =>
      'Server started on $host:$port';

  static String relayServerStarted(String host, int port) =>
      'Relay server started on $host:$port';

  static String httpServerError(Object error) => 'HTTP server error: $error';

  static String upgradeFailed(Object error) =>
      'Failed to accept a WebSocket connection: $error';
}
