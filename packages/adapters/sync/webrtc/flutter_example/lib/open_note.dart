// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// #docregion open
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show createPeerConnection;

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
