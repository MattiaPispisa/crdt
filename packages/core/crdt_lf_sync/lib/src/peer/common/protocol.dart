// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/common.dart';

/// Constants of the peer protocol.
///
/// The core `Protocol` constants (ping cadence, timeouts, buffer and frame
/// limits, protocol version) apply unchanged.
class PeerProtocol {
  /// Base delay of the exponential backoff between two dials of a peer.
  static const Duration reconnectBaseDelay = Duration(milliseconds: 500);

  /// Maximum delay of the backoff between two dials of a peer.
  static const Duration reconnectMaxDelay = Duration(milliseconds: 10000);

  /// Maximum random jitter added to every dial delay.
  static const Duration reconnectJitter = Duration(milliseconds: 250);

  /// How long a dial may take before it counts as failed.
  static const Duration dialTimeout = Duration(seconds: 20);

  /// Error: the other peer has the same peer id.
  static const String errorSamePeerId = 'SAME_PEER_ID';

  /// Error: the peer authenticator refused the other peer.
  static const String errorPeerRefused = 'PEER_REFUSED';

  /// Error: the snapshot of the other peer is concurrent with this one, so
  /// their histories cannot be merged.
  static const String errorConcurrentSnapshot = 'CONCURRENT_SNAPSHOT';

  /// Error: the hello of the other peer is larger than the `maxMessageSize`
  /// of this one.
  ///
  /// To fix it, raise the `maxMessageSize` of the peer that sends this code.
  static const String errorHelloTooLarge = 'HELLO_TOO_LARGE';

  /// The error codes that end a link.
  static const Set<String> refusalErrors = {
    errorSamePeerId,
    errorPeerRefused,
    errorConcurrentSnapshot,
    errorHelloTooLarge,
    Protocol.errorDocumentNotFound,
    ...Protocol.terminalErrors,
  };
}
