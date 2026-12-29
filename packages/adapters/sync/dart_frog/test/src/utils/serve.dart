// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:dart_frog/dart_frog.dart';

export 'package:sync_test_infrastructure/io.dart';

/// Runs [handler] on a real loopback server and returns it with its ws URL.
Future<(HttpServer, Uri)> serveOnLoopback(Handler handler) async {
  final server = await serve(handler, InternetAddress.loopbackIPv4, 0);
  return (server, Uri.parse('ws://127.0.0.1:${server.port}'));
}
