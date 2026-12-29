// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:greyhound_worker/greyhound_worker.dart';

/// The join [json] as it is saved: without its token.
Opening? rebuildJoinOpening(Map<String, dynamic> json) {
  final join = SignalingJoinMessage.fromJson(json);
  return Opening(
    SignalingJoinMessage(
      documentId: join.documentId,
      peerId: join.peerId,
      protocolVersion: join.protocolVersion,
    ),
    join.peerId,
  );
}
