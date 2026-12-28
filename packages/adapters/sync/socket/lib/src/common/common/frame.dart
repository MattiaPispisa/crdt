// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_socket_sync/src/common/common/web_socket_strings.dart';

/// Normalize a raw WebSocket frame into transport bytes.
///
/// A frame is either a `String` (text frame) or a `List<int>` (binary frame).
/// Text frames are decoded with [utf8] to stay symmetric with how both the
/// client and the server encode outgoing text (`utf8.encode`).
List<int> frameToBytes(Object? data) {
  if (data is String) {
    return utf8.encode(data);
  }
  if (data is List<int>) {
    return data;
  }
  throw const FormatException(
    WebSocketStrings.unreadableFrame,
  );
}
