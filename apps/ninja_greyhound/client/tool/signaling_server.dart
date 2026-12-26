// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:crdt_webrtc_sync/signaling_server.dart';

/// A signaling server for local trials, on the port of `wrangler dev`.
///
/// It accepts any path, `/room/<id>` included, and asks for no token.
///
///     fvm dart run tool/signaling_server.dart
Future<void> main() async {
  final server = WebSocketSignalingServer(port: 8788);
  await server.start();
  stdout.writeln('Signaling server on ws://localhost:${server.port}');
}
