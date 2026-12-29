// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf_sync/relay_server.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:greyhound_worker/greyhound_worker.dart';

class FakeSocket implements WorkerSocket {
  FakeSocket({String? attachment, this.onSend, this.onClose})
      : _attachment = attachment,
        sent = [],
        written = [],
        closes = 0;

  static const maxAttachment = 16384;

  final List<Uint8List> sent;
  final List<String?> written;
  final void Function(Uint8List bytes)? onSend;
  final void Function()? onClose;
  int closes;

  /// Thrown by every call on this socket.
  Object? failure;
  String? _attachment;

  bool get isClosed => closes > 0;

  Map<String, dynamic> get saved =>
      jsonDecode(_attachment!) as Map<String, dynamic>;

  List<Message> get messages => [
        for (final bytes in sent) _decode(bytes),
      ];

  List<T> received<T extends Message>() =>
      messages.whereType<T>().toList(growable: false);

  @override
  void send(Uint8List bytes) {
    _check();
    if (isClosed) {
      throw StateError('send after close');
    }
    sent.add(bytes);
    onSend?.call(bytes);
  }

  @override
  void close([int code = 1000, String reason = '']) {
    closes++;
    _check();
    onClose?.call();
  }

  @override
  String? get attachment {
    _check();
    return _attachment;
  }

  @override
  set attachment(String? value) {
    _check();
    if (value != null && utf8.encode(value).length > maxAttachment) {
      throw StateError('attachment too large');
    }
    written.add(value);
    _attachment = value;
  }

  void _check() {
    final failure = this.failure;
    if (failure != null) {
      throw StateError('$failure');
    }
  }

  static Message _decode(Uint8List bytes) {
    final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    return RelayMessage.fromJson(json) ??
        SignalingMessage.fromJson(json) ??
        AwarenessMessage.fromJson(json) ??
        Message.fromJson(json)!;
  }
}
