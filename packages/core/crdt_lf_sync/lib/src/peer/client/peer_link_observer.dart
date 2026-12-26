// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';

/// Hears the links with the other peers open and close.
///
/// A client plugin that also implements it is told by its
/// `TransportPeerClient`.
abstract interface class PeerLinkObserver {
  /// Called each time a link with [peer] opens, also when it replaces another
  /// one.
  void onPeerConnected(PeerId peer);

  /// Called when no open link with [peer] remains.
  void onPeerDisconnected(PeerId peer);
}
