// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:greyhound_worker/greyhound_worker.dart';

class FakeSocket implements WorkerSocket {
  /// Every attachment this socket was given.
  final List<String?> written = [];
  final List<Message> received = [];
  bool isClosed = false;
  String? _attachment;

  @override
  String? get attachment => _attachment;

  @override
  set attachment(String? value) {
    written.add(value);
    _attachment = value;
  }

  @override
  void send(Uint8List bytes) {
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    received.add(
      SignalingMessage.fromJson(json) ?? Message.fromJson(json)!,
    );
  }

  @override
  void close([int code = 1000, String reason = '']) => isClosed = true;

  List<T> of<T extends Message>() => received.whereType<T>().toList();

  List<String> get errorCodes =>
      [for (final error in of<ErrorMessage>()) error.code];

  bool get joined => of<SignalingJoinedMessage>().isNotEmpty;
}
