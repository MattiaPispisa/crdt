// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/protocol.dart';
import 'package:meta/meta.dart';

/// The strings of the faults of a signaling client.
@internal
abstract final class SignalingClientStrings {
  static const hostError = 'The signaling host reported an error';
  static const refused = 'The signaling host refused this peer';

  static String protocolMismatch(int hostVersion) =>
      'The host speaks protocol version $hostVersion, '
      'this client speaks ${Protocol.protocolVersion}.';
}
