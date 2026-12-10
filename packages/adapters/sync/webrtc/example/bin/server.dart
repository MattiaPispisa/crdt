// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:crdt_webrtc_sync_example/server.dart';

/// Runs the signaling server until Ctrl-C. The port comes from the first
/// argument, else from `PORT`, else it is 8080.
Future<void> main(List<String> args) async {
  final server = await startServer(port: portFrom(args, Platform.environment));
  stdout.writeln('Signaling server on ws://localhost:${server.port}');

  await ProcessSignal.sigint.watch().first;
  await server.dispose();
}
