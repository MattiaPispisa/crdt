// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';

/// Runs [handler] on a real loopback server and returns it with its ws URL.
Future<(HttpServer, Uri)> serveOnLoopback(Handler handler) async {
  final server = await serve(handler, InternetAddress.loopbackIPv4, 0);
  return (server, Uri.parse('ws://127.0.0.1:${server.port}'));
}

/// Leaves time for an event that must not come.
///
/// For an event that must come, await the event itself.
Future<void> settle() {
  return Future<void>.delayed(const Duration(milliseconds: 100));
}

/// The bytes of a WebSocket frame, whichever kind the peer sent.
List<int> bytesOf(dynamic frame) {
  if (frame is String) {
    return utf8.encode(frame);
  }
  return frame as List<int>;
}
