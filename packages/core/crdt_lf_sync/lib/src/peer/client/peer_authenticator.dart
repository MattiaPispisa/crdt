// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:meta/meta.dart';

/// What a [PeerAuthenticator] knows about the link it checks.
@immutable
final class PeerAuthContext {
  /// The context of the link between [localPeer] and [remotePeer] for
  /// [documentId].
  const PeerAuthContext({
    required this.documentId,
    required this.localPeer,
    required this.remotePeer,
  });

  /// The id of the document the link syncs.
  final String documentId;

  /// This peer.
  final PeerId localPeer;

  /// The other peer; `null` when it is not known yet.
  final PeerId? remotePeer;
}

/// Proves this peer to the other peer of a link, and checks the other's
/// proof, during the hello exchange.
///
/// A proof is not bound to the connection: whoever receives it can use it
/// again as the peer that sent it. So it is only useful between peers that
/// already trust each other.
abstract interface class PeerAuthenticator {
  /// The data this peer sends in its hello, `null` for none.
  ///
  /// It travels as JSON, readable by the other peer. A value that JSON cannot
  /// hold closes the link, with a fault.
  FutureOr<Map<String, dynamic>?> credentials(PeerAuthContext context);

  /// Whether to accept the other peer, which sent [credentials] in its hello.
  /// `false`, or a throw, refuses it.
  FutureOr<bool> accept(
    PeerAuthContext context,
    Map<String, dynamic>? credentials,
  );
}

/// A [PeerAuthenticator] that sends nothing and accepts every peer.
final class NoPeerAuthenticator implements PeerAuthenticator {
  /// The default authenticator of a peer link.
  const NoPeerAuthenticator();

  @override
  Map<String, dynamic>? credentials(PeerAuthContext context) => null;

  @override
  bool accept(PeerAuthContext context, Map<String, dynamic>? credentials) =>
      true;
}
