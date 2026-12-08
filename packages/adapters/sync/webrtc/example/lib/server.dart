// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// #docregion imports
import 'package:crdt_webrtc_sync/signaling_server.dart';

// #enddocregion imports

/// The port of the signaling server when neither the arguments nor `PORT`
/// name one.
const defaultPort = 8080;

// #docregion server
/// Starts a signaling server on [port]: it introduces the peers of each
/// document to each other, and never sees the document.
Future<WebSocketSignalingServer> startServer({int port = defaultPort}) async {
  final server = WebSocketSignalingServer(port: port);
  if (!await server.start()) {
    throw StateError('[startServer] cannot listen on port $port');
  }
  return server;
}
// #enddocregion server

/// The port in the first of [args], else in the `PORT` entry of
/// [environment], else [defaultPort].
int portFrom(List<String> args, Map<String, String> environment) {
  final value = args.isNotEmpty ? args.first : environment['PORT'];
  return int.tryParse(value ?? '') ?? defaultPort;
}
