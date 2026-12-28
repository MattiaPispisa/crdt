// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'package:crdt_socket_sync/server.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Runs [handler] on a real loopback server and returns it with its ws URL.
Future<(HttpServer, Uri)> serveOnLoopback(Handler handler) async {
  final server = await serve(handler, InternetAddress.loopbackIPv4, 0);
  return (server, Uri.parse('ws://127.0.0.1:${server.port}'));
}

/// How long a test waits for an event of a real socket.
const limit = Duration(seconds: 10);

/// A client of [url], closed when the test ends.
Future<WebSocketChannel> connectClient(Uri url) async {
  final channel = WebSocketChannel.connect(url);
  addTearDown(channel.sink.close);
  await channel.ready.timeout(limit);
  return channel;
}

/// The events of [type] among [events].
Stream<ServerEvent> eventsOf(
  Stream<ServerEvent> events,
  ServerEventType type,
) {
  return events.where((event) => event.type == type);
}

/// Opens a valid client of [url] and checks it is the only one the host took.
///
/// [connected] must be recording the connections since before the refused
/// attempt.
Future<void> expectOnlyClientTaken(
  Stream<ServerEvent> events,
  List<ServerEvent> connected,
  Uri url, {
  String? origin,
}) async {
  final next = eventsOf(events, ServerEventType.clientConnected).first;
  final socket = await WebSocket.connect(
    '$url',
    headers: {if (origin != null) 'origin': origin},
  ).timeout(limit);
  addTearDown(socket.close);
  await next.timeout(limit);

  expect(connected, hasLength(1));
}

const _upgradeHeaders = {
  'connection': 'Upgrade',
  'upgrade': 'websocket',
  'sec-websocket-version': '13',
  'sec-websocket-key': 'dGhlIHNhbXBsZSBub25jZQ==',
};

/// The status code [url] answers an upgrade request with.
Future<int> upgradeStatus(Uri url, {String? origin}) async {
  final client = HttpClient();
  addTearDown(() => client.close(force: true));

  final request = await client.getUrl(url.replace(scheme: 'http'));
  _upgradeHeaders.forEach(request.headers.set);
  if (origin != null) {
    request.headers.set('origin', origin);
  }
  final response = await request.close().timeout(limit);
  return response.statusCode;
}

/// Upgrades a socket of [url] that stays silent, and waits for the server to
/// ping it.
Future<void> expectPing(Uri url) async {
  final socket = await Socket.connect(url.host, url.port);
  addTearDown(socket.destroy);
  socket.write(
    [
      'GET ${url.path.isEmpty ? '/' : url.path} HTTP/1.1',
      'host: ${url.host}',
      for (final header in _upgradeHeaders.entries)
        '${header.key}: ${header.value}',
      '\r\n',
    ].join('\r\n'),
  );

  final received = <int>[];
  var frame = -1;
  await socket.firstWhere((chunk) {
    received.addAll(chunk);
    final end = latin1.decode(received).indexOf('\r\n\r\n');
    frame = end + 4;
    return end >= 0 && received.length > frame;
  }).timeout(limit);

  expect(latin1.decode(received), startsWith('HTTP/1.1 101'));
  // A final frame with the ping opcode.
  expect(received[frame], 0x89);
}

/// The bytes of a WebSocket frame, whichever kind the peer sent.
List<int> bytesOf(dynamic frame) {
  if (frame is String) {
    return utf8.encode(frame);
  }
  return frame as List<int>;
}
