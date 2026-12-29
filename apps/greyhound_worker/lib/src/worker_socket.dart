// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

abstract interface class WorkerSocket {
  void send(Uint8List bytes);

  void close([int code = 1000, String reason = '']);

  String? get attachment;

  set attachment(String? value);
}
