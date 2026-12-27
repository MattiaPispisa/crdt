// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/session_client.dart';

/// Interface for a relay client.
///
/// A relay client syncs a [CRDTDocument] through a relay server that never
/// interprets CRDT data: the relay persists and rebroadcasts opaque change
/// blobs, and merging happens entirely on the clients.
///
/// Deviations from the [CRDTSessionClient] contract:
///
/// - [CRDTSessionClient.sendChange] enqueues the change and delivers it
///   at-least-once: the change leaves the queue only when the relay
///   acknowledges it. Local document changes are enqueued automatically.
/// - [CRDTSessionClient.requestSync] asks the relay for the persisted room
///   state, which is merged into the document (`merge: true`).
/// - [CRDTSessionClient.sessionId] is assigned by the relay on join and is
///   `null` while disconnected.
abstract class RelayClient extends CRDTSessionClient {
  /// Constructor
  RelayClient({super.plugins});

  /// Number of local changes not yet acknowledged by the relay.
  int get pendingChangesCount;

  /// The last relay log sequence number this client knows to have fully
  /// imported (`0` before the first welcome).
  int get lastKnownSeq;
}
