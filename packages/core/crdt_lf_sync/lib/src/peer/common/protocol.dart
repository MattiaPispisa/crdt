// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/common.dart';

/// Constants of the peer protocol.
///
/// The core `Protocol` constants (ping cadence, timeouts, buffer and frame
/// limits, protocol version) apply unchanged.
class PeerProtocol {
  /// Error: the other peer has the same peer id.
  static const String errorSamePeerId = 'SAME_PEER_ID';

  /// Error: the peer authenticator refused the other peer.
  static const String errorPeerRefused = 'PEER_REFUSED';

  /// The error codes that end a link.
  static const Set<String> refusalErrors = {
    errorSamePeerId,
    errorPeerRefused,
    Protocol.errorDocumentNotFound,
    ...Protocol.terminalErrors,
  };
}
