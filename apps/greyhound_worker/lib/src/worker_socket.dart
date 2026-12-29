// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

/// A WebSocket of a Durable Object.
abstract interface class WorkerSocket {
  /// Sends [bytes].
  void send(Uint8List bytes);

  /// Closes the socket with [code] and [reason].
  void close([int code = 1000, String reason = '']);

  /// The text kept with the socket across hibernation; `null` for none.
  String? get attachment;

  set attachment(String? value);
}
