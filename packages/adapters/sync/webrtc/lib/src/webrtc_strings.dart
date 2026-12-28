// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// The strings of the WebRTC connections between peers.
@internal
abstract final class WebRtcStrings {
  static const connectorClosed = '[WebRtcPeerConnector] is closed.';
  static const channelClosed = '[DataChannelConnection] the channel is closed.';
  static const channelNeverOpened =
      '[DataChannelConnection] the channel closed before it opened.';

  static String sendFailed(Object cause) =>
      '[DataChannelConnection] send failed: $cause';

  static String readSignal(Object peer) => 'read a signal of the peer $peer';

  static String notASignal(int characters) =>
      '[WebRtcPeerConnector] the payload of $characters '
      'characters is not a WebRTC signal';

  static String acceptFailed(Object peer) =>
      'The connection from the peer $peer did not open';

  static String candidateRefused(Object peer) =>
      'An ICE candidate of the peer $peer was refused';

  static String openTimeout(Object peer) =>
      '[WebRtcPeerConnector] the connection with $peer did not open';

  static String dropped(Object peer) =>
      '[WebRtcPeerConnector] $peer dropped the connection.';

  static String replaced(Object peer) =>
      '[WebRtcPeerConnector] a newer offer from $peer replaced '
      'this connection.';

  static String connectionState(Object peer, String state) =>
      '[WebRtcPeerConnector] the peer connection with $peer is $state.';

  static String channelEnded(Object peer) =>
      '[WebRtcPeerConnector] the channel with $peer closed.';

  static String connectionClosed(Object peer) =>
      '[WebRtcPeerConnector] the connection with $peer is closed.';
}
