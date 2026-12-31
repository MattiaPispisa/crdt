// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// #docregion open
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show createPeerConnection;

/// Opens the note in memory, and syncs it with the peers that the signaling
/// server at [url] introduces.
///
/// [configuration] is the RTC configuration of each link: the STUN and TURN
/// servers.
Future<CRDTReplica<WebRtcPeerClient>> openNote(
  String url, {
  Map<String, dynamic> configuration = WebRtcPeerConnector.defaultConfiguration,
}) async {
  final replica = await CRDTReplica.open(
    documentId: 'note',
    sync:
        (document) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: createPeerConnection,
          configuration: configuration,
        ),
  );
  CRDTFugueTextHandler(replica.document, 'note');
  return replica;
}
// #enddocregion open
