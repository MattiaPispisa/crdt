// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:crdt_webrtc_sync/signaling_server.dart';
import 'package:stream_channel/stream_channel.dart';

/// Runs a [WebSocketSignalingServer] in the VM for a browser test (see
/// `spawnHybridUri`) and sends its port.
Future<void> hybridMain(StreamChannel<Object?> channel) async {
  final server = WebSocketSignalingServer(
    port: 0,
    address: InternetAddress.loopbackIPv4,
  );
  if (!await server.start()) {
    throw StateError('[signaling_server_hybrid] the server did not start');
  }
  channel.sink.add(server.port);
}
