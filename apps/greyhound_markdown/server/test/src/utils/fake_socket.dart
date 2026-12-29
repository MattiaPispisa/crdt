// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:greyhound_worker/greyhound_worker.dart';

class FakeSocket implements WorkerSocket {
  FakeSocket([this.attachment]);

  final List<Map<String, dynamic>> sent = [];
  bool isClosed = false;

  @override
  String? attachment;

  @override
  void send(Uint8List bytes) =>
      sent.add(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);

  @override
  void close([int code = 1000, String reason = '']) => isClosed = true;
}
