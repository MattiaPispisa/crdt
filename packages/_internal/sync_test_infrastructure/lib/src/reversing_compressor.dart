// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/session_host.dart';

/// A compressor that is not the identity, so a test can tell a frame that went
/// through it from one that did not.
///
/// Reverses the bytes behind a marker. [decompress] throws on anything without
/// the marker, the way a real one throws on bytes it did not write.
class ReversingCompressor implements Compressor {
  /// Creates the compressor.
  const ReversingCompressor();

  static const int _marker = 0x01;

  @override
  List<int> compress(List<int> data) => [_marker, ...data.reversed];

  @override
  List<int> decompress(List<int> data) {
    if (data.isEmpty || data.first != _marker) {
      throw const FormatException('Not compressed by this compressor');
    }
    return data.skip(1).toList().reversed.toList();
  }
}
