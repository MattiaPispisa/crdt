// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// The strings of the server events and error replies of the relay mode.
@internal
abstract final class RelayServerStrings {
  static const started = 'Relay server started';
  static const stopped = 'Relay server stopped';
  static const wrongProtocol = 'This server runs the relay protocol: '
      'the CRDT-aware sync protocol is not supported. '
      'Connect with a relay client.';
  static const storeFailed = 'The relay store failed';
  static const pushChanges = 'push changes';
  static const uploadSnapshot = 'upload a snapshot';
  static const requestState = 'request the state';

  static String startFailed(Object error) =>
      'Failed to start relay server: $error';

  static String centralFrameRefused(int type) =>
      'Refused a CRDT-aware sync frame (type $type): '
      'this server runs the relay protocol.';

  static String joined(String room) => 'Client joined relay room $room';

  static String notJoined(String room, String action) =>
      'Client did not join relay room $room, cannot $action';

  static String changesPushed(String room, int count) =>
      '$count change blobs pushed to relay room $room';

  static String snapshotUploaded(String room, int upToSeq) =>
      'Snapshot uploaded for relay room $room (log truncated up to $upToSeq)';

  static String sessionJoined(String sessionId, String message) =>
      'Session $sessionId joined: $message';

  static String sessionPushed(String sessionId, String message) =>
      'Session $sessionId pushed: $message';

  static String sessionCompacted(String sessionId, String message) =>
      'Session $sessionId compacted: $message';
}
