// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/protocol.dart';
import 'package:meta/meta.dart';

/// The strings of the events of a client session, and of its error replies.
@internal
abstract final class SessionStrings {
  static const alreadyClosed = 'Session is closed';
  static const manuallyClosed = 'Session manually closed';
  static const disposed = 'Session disposed';
  static const clientDisconnected = 'Client disconnected';
  static const clientTimeout = 'Client timeout';
  static const pingReceived = 'Ping received from client';
  static const unreadableFrame = 'This frame could not be read.';
  static const silent =
      '[ClientSession] Nothing received for longer than the client timeout';

  static String refused(String documentId, String reason) =>
      'Client refused for document $documentId: $reason';

  static String protocolMismatch(int clientVersion) =>
      'The client speaks protocol version $clientVersion, '
      'this server speaks ${Protocol.protocolVersion}.';

  static String cannotEncode(int type) =>
      'Failed to encode message: type $type. $_noPlugin';

  static String sendFailed(Object error) => 'Failed to send message: $error';

  static String decodeFailed(Object error) =>
      'Failed to decode message: $error';

  static String undecodable({required int? type, required int bytes}) {
    final size = '$bytes bytes';
    return 'Failed to decode message: '
        '${type == null ? size : 'type $type, $size'}. $_noPlugin';
  }

  static String undecodableFailed(Object error) =>
      'Failed to handle an undecodable frame: $error';

  static String joinFailed(Object error) =>
      'Failed to join a fragmented message: $error';

  static String connectionError(Object error) => 'Connection error: $error';

  static String handleFailed(Object error) =>
      'Failed to handle message: $error';

  static String pluginFailed(String plugin, String hook, Object error) =>
      'Plugin $plugin failed in $hook: $error';

  static String inactive(int seconds) =>
      'Client timeout - no activity for ${seconds}s';

  static const _noPlugin = 'This message is not supported by any plugin.';
}

/// The strings of the events of a session host.
@internal
abstract final class SessionHostStrings {
  static const started = 'Server started';
  static const stopped = 'Server stopped';
  static const hostStopped = 'the host is stopped';
  static const hostNotStarted = 'the host is not started';

  static String startFailed(Object error) => 'Failed to start server: $error';

  static String stopFailed(Object error) => 'Failed to stop server: $error';

  static String disposeFailed(Object error) =>
      'Error disposing the host: $error';

  static String idInUse(String sessionId) =>
      'session id $sessionId is already in use';

  static String connectionRefused(String reason) =>
      'Connection refused: $reason';

  static String clientConnected(String sessionId) =>
      'Client connected with session id: $sessionId';

  static String clientDisconnected(String sessionId) =>
      'Client disconnected with session id: $sessionId';

  static String messageSent(String sessionId) =>
      'Message sent to client $sessionId';

  static String broadcasted(int clients) =>
      'Message broadcasted to $clients clients';

  static String broadcastFailed(String sessionId, Object error) =>
      'Failed to broadcast to session $sessionId: $error';

  static String eventFailed(String sessionId, Object error) =>
      'Failed to handle an event of session $sessionId: $error';

  static String sessionError(String sessionId, Object? error) =>
      'Session $sessionId error: $error';

  static String sessionPing(String sessionId, String message) =>
      'Session $sessionId ping request: $message';

  static String sessionDisconnected(String sessionId, String message) =>
      'Session $sessionId disconnected: $message';
}
