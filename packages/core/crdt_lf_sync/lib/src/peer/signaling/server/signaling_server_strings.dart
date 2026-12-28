// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// The strings of the server events and error replies of a signaling host.
@internal
abstract final class SignalingServerStrings {
  static const started = 'Signaling server started';
  static const stopped = 'Signaling server stopped';
  static const alreadyJoined = 'This connection already joined a room.';

  static String startFailed(Object error) =>
      'Failed to start signaling server: $error';

  static String joined(String sessionId, String room, Object peer) =>
      'Session $sessionId joined room $room as $peer';

  static String joinRefused(String room, Object peer) =>
      'The host refused $peer in room $room.';

  static String roomFull(String room, int maxPeers) =>
      'Room $room is full ($maxPeers peers).';

  static String replaced(String room, Object peer) =>
      'A newer connection joined room $room as $peer.';

  static String authorizeFailed(String room, Object peer, Object error) =>
      'authorize failed for $peer in room $room: $error';

  static String notJoined(String room) =>
      'Join room $room before sending to its peers.';

  static String payloadTooLarge(int max) =>
      'A signal payload is at most $max characters.';

  static String notInRoom(String room, Object peer) =>
      'Peer $peer is not in room $room.';

  static String notReading(Object peer) =>
      'Peer $peer is not reading its signals.';
}
