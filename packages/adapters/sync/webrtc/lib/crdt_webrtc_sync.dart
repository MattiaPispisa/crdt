// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Peer-to-peer sync of `crdt_lf` documents over WebRTC data channels:
/// `WebRtcPeerClient`, `CRDTReplica` and the peer and signaling contracts.
///
/// The `dart:io` signaling server is in `signaling_server.dart`.
library;

export 'package:crdt_lf_sync/peer.dart';
export 'package:crdt_lf_sync/replica.dart';
export 'package:crdt_lf_sync/signaling.dart';

export 'src/data_channel_connection.dart'
    show DataChannelConnection, DataChannelSendException;
export 'src/web_socket_connector.dart' show WebSocketSignalingConnector;
export 'src/webrtc_peer_client.dart';
export 'src/webrtc_peer_connector.dart';
