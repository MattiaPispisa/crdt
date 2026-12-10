// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';

/// Proves this peer to the other peer of a link, and checks the other's
/// proof, during the hello exchange.
abstract interface class PeerAuthenticator {
  /// The data [peerId] sends in its hello for [documentId], `null` for none.
  FutureOr<String?> credentials({
    required String documentId,
    required PeerId peerId,
  });

  /// Whether to accept [peerId], which sent [credentials] in its hello for
  /// [documentId]. `false`, or a throw, refuses it.
  FutureOr<bool> accept({
    required String documentId,
    required PeerId peerId,
    required String? credentials,
  });
}

/// A [PeerAuthenticator] that sends nothing and accepts every peer.
final class NoPeerAuthenticator implements PeerAuthenticator {
  /// The default authenticator of a peer link.
  const NoPeerAuthenticator();

  @override
  String? credentials({
    required String documentId,
    required PeerId peerId,
  }) =>
      null;

  @override
  bool accept({
    required String documentId,
    required PeerId peerId,
    required String? credentials,
  }) =>
      true;
}
