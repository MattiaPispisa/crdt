// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/common.dart';

/// Constants of the signaling protocol.
///
/// The core `Protocol` constants (ping cadence, buffer bound, protocol
/// version) apply unchanged.
class SignalingProtocol {
  /// The default largest number of peers in one room.
  static const int defaultMaxPeers = 8;

  /// The default longest signal payload the host forwards, in characters.
  static const int defaultMaxPayloadSize = 64 * 1024;

  /// Base delay of the client exponential reconnect backoff.
  static const Duration reconnectBaseDelay = Duration(milliseconds: 500);

  /// Maximum delay of the client exponential reconnect backoff.
  static const Duration reconnectMaxDelay = Duration(milliseconds: 10000);

  /// Maximum random jitter added to every reconnect delay.
  static const Duration reconnectJitter = Duration(milliseconds: 250);

  /// Error: the room already holds its largest number of peers.
  static const String errorRoomFull = 'ROOM_FULL';

  /// Error: the host refused the join.
  static const String errorJoinRefused = 'JOIN_REFUSED';

  /// Error: a newer connection has the same peer id in the room.
  static const String errorPeerReplaced = 'PEER_REPLACED';

  /// Error: the target of a signal is not in the room.
  static const String errorPeerNotFound = 'PEER_NOT_FOUND';

  /// Error: the target of a signal has too many signals still to read.
  static const String errorPeerBusy = 'PEER_BUSY';

  /// The error codes after which a client stops joining.
  static const Set<String> terminalErrors = {
    errorJoinRefused,
    errorPeerReplaced,
    Protocol.errorUnsupportedProtocolVersion,
  };

  /// The error codes that refuse a join or end a membership.
  static const Set<String> refusalErrors = {
    errorRoomFull,
    ...terminalErrors,
  };
}
