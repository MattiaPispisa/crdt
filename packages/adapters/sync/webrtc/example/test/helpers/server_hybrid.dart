// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_webrtc_sync_example/server.dart';
import 'package:stream_channel/stream_channel.dart';

/// Runs the example's signaling server in the VM for a browser test (see
/// `spawnHybridUri`) and sends its port.
Future<void> hybridMain(StreamChannel<Object?> channel) async {
  final server = await startServer(port: 0);
  channel.sink.add(server.port);
}
