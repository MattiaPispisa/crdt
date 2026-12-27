// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';

/// A connection that the peer [peerId] opened to this peer.
class IncomingPeerConnection {
  /// [connection], opened by [peerId].
  const IncomingPeerConnection({
    required this.peerId,
    required this.connection,
  });

  /// The peer that opened the connection.
  final PeerId peerId;

  /// The connection.
  final TransportConnection connection;
}

/// Opens connections to the other peers of a room, and receives the ones
/// they open.
///
/// A connection keeps the frames that arrive before its
/// [TransportConnection.incoming] is listened to.
abstract interface class PeerConnector {
  /// Opens a connection to [peerId]; throws when it cannot.
  Future<TransportConnection> dial(PeerId peerId);

  /// The connections other peers open to this one. Listened to once.
  Stream<IncomingPeerConnection> get incoming;

  /// The failures that no [dial] future carries, such as of an accepted
  /// connection. Broadcast, and nothing is replayed.
  Stream<SyncFault> get faults;

  /// Stops dialing and accepting, and ends [incoming]. It may end [faults]
  /// too.
  Future<void> close();
}
