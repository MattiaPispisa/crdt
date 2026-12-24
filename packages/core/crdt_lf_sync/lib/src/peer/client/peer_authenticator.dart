// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:meta/meta.dart';

@immutable
final class PeerAuthContext {
  const PeerAuthContext({
    required this.documentId,
    required this.localPeer,
    required this.remotePeer,
  });

  final String documentId;

  final PeerId localPeer;

  final PeerId? remotePeer;
}

/// Proves this peer to the other peer of a link, and checks the other's
/// proof, during the hello exchange.
abstract interface class PeerAuthenticator {
  /// The data this peer sends in its hello, `null` for none.
  FutureOr<String?> credentials(PeerAuthContext context);

  /// Whether to accept the other peer, which sent [credentials] in its hello.
  /// `false`, or a throw, refuses it.
  FutureOr<bool> accept(PeerAuthContext context, String? credentials);
}

/// A [PeerAuthenticator] that sends nothing and accepts every peer.
final class NoPeerAuthenticator implements PeerAuthenticator {
  /// The default authenticator of a peer link.
  const NoPeerAuthenticator();

  @override
  String? credentials(PeerAuthContext context) => null;

  @override
  bool accept(PeerAuthContext context, String? credentials) => true;
}
