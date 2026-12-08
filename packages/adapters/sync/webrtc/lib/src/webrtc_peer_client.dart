// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart' show CRDTDocument, DocumentCapabilities;
import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/signaling.dart' show TransportSignalingClient;
import 'package:crdt_webrtc_sync/src/data_channel_connection.dart';
import 'package:crdt_webrtc_sync/src/web_socket_connector.dart';
import 'package:crdt_webrtc_sync/src/webrtc_peer_connector.dart';

/// Syncs a [CRDTDocument] peer to peer over WebRTC, with signaling over the
/// WebSocket at [url].
///
/// The peers of a document meet in a room of a signaling server
/// (`WebSocketSignalingServer`), named after the document id. Then each pair
/// of peers sends its changes over a WebRTC data channel of its own. The
/// document stays on the devices: two peers sync only while both are online.
/// See
/// [Peer-to-peer](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer).
///
/// ```dart
/// final replica = await CRDTReplica.open(
///   documentId: 'notes',
///   sync: (document) => WebRtcPeerClient(
///     url: 'ws://localhost:8080',
///     document: document,
///     createPeerConnection: createPeerConnection, // from dart_webrtc
///   ),
/// );
/// replica.client!.peers.listen(print); // the linked peers
/// ```
class WebRtcPeerClient extends TransportPeerClient {
  /// Syncs [document] with the peers met through the signaling server at
  /// [url].
  ///
  /// [createPeerConnection] comes from `dart_webrtc` in the browser, or from
  /// `flutter_webrtc` in a Flutter app. [configuration] is the RTC
  /// configuration of each peer connection: its STUN and TURN servers, and
  /// `iceTransportPolicy`. The default is Google's public STUN server.
  ///
  /// [token] goes with each join of the signaling room, for the server's
  /// `authorize`. A connection that does not open within [dialTimeout]
  /// fails. [maxBufferedAmount] and [bufferedAmountLowThreshold] go to each
  /// [DataChannelConnection]; the other parameters go to
  /// [TransportPeerClient]. The connection to the signaling server keeps its
  /// defaults: it reconnects forever, with backoff.
  ///
  /// `null` limits take the `Protocol` defaults. Throws an [ArgumentError]
  /// for a [maxFrameSize] below 1 KiB or above 255 KiB (261120 bytes): a
  /// data channel refuses a message over 256 KiB.
  WebRtcPeerClient({
    required String url,
    required CRDTDocument document,
    required CreatePeerConnection createPeerConnection,
    Map<String, dynamic> configuration =
        WebRtcPeerConnector.defaultConfiguration,
    String? token,
    PeerAuthenticator? authenticator,
    DocumentCapabilities? capabilities,
    Compressor? compressor,
    Duration? handshakeTimeout,
    Duration? pingInterval,
    Duration? pingTimeout,
    Duration? dialTimeout,
    Duration? reconnectBaseDelay,
    Duration? reconnectMaxDelay,
    Duration? reconnectJitter,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    int maxBufferedAmount = DataChannelConnection.defaultMaxBufferedAmount,
    int bufferedAmountLowThreshold =
        DataChannelConnection.defaultBufferedAmountLowThreshold,
  }) : this._(
          maxFrameSize: _checkMaxFrameSize(maxFrameSize),
          url: url,
          signaling: TransportSignalingClient(
            connector: WebSocketSignalingConnector(url),
            token: token,
          ),
          document: document,
          createPeerConnection: createPeerConnection,
          configuration: configuration,
          authenticator: authenticator,
          capabilities: capabilities,
          compressor: compressor,
          handshakeTimeout: handshakeTimeout,
          pingInterval: pingInterval,
          pingTimeout: pingTimeout,
          dialTimeout: dialTimeout,
          reconnectBaseDelay: reconnectBaseDelay,
          reconnectMaxDelay: reconnectMaxDelay,
          reconnectJitter: reconnectJitter,
          maxBufferSize: maxBufferSize,
          maxMessageSize: maxMessageSize,
          maxBufferedAmount: maxBufferedAmount,
          bufferedAmountLowThreshold: bufferedAmountLowThreshold,
        );

  WebRtcPeerClient._({
    required this.url,
    required TransportSignalingClient signaling,
    required CreatePeerConnection createPeerConnection,
    required Map<String, dynamic> configuration,
    required int maxBufferedAmount,
    required int bufferedAmountLowThreshold,
    required super.document,
    required super.dialTimeout,
    required super.authenticator,
    required super.capabilities,
    required super.compressor,
    required super.handshakeTimeout,
    required super.pingInterval,
    required super.pingTimeout,
    required super.reconnectBaseDelay,
    required super.reconnectMaxDelay,
    required super.reconnectJitter,
    required super.maxBufferSize,
    required super.maxFrameSize,
    required super.maxMessageSize,
  }) : super(
          signaling: signaling,
          connector: WebRtcPeerConnector(
            signaling: signaling,
            createPeerConnection: createPeerConnection,
            configuration: configuration,
            connectTimeout: dialTimeout ?? PeerProtocol.dialTimeout,
            maxBufferedAmount: maxBufferedAmount,
            bufferedAmountLowThreshold: bufferedAmountLowThreshold,
          ),
        );

  // Chrome refuses a data channel message over 256 KiB. The 1 KiB margin
  // leaves room for what a compressor adds to a fragment.
  static const int _maxFrameSizeLimit = 255 * 1024;

  /// The URL of the signaling server, such as `ws://localhost:8080`.
  final String url;

  static int? _checkMaxFrameSize(int? maxFrameSize) {
    if (maxFrameSize != null && maxFrameSize > _maxFrameSizeLimit) {
      throw ArgumentError.value(
        maxFrameSize,
        'maxFrameSize',
        '[WebRtcPeerClient] must be at most $_maxFrameSizeLimit bytes',
      );
    }
    return maxFrameSize;
  }
}
