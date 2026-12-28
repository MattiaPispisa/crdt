// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'package:crdt_lf_sync/session_host.dart';
import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _TestProtocol extends DatabaseSerializationManager {
  @override
  Table<int?>? getTableForType(Type t) => null;

  @override
  List<Never> getTargetTableDefinitions() => const [];
}

class _NoEndpoints extends EndpointDispatch {
  @override
  void initializeEndpoints(Server server) {}
}

ServerConfig _portZero() {
  return ServerConfig(
    port: 0,
    publicScheme: 'http',
    publicHost: 'localhost',
    publicPort: 0,
  );
}

/// Runs [route] at [path] on a real, database-less Serverpod bound to a free
/// port, and returns the pod with the route's ws URL.
Future<(Serverpod, Uri)> serveRoute(Route route, {String path = '/'}) async {
  final pod = Serverpod(
    [],
    _TestProtocol(),
    _NoEndpoints(),
    config: ServerpodConfig(apiServer: _portZero(), webServer: _portZero()),
  );
  pod.webServer.addRoute(route, path);
  await pod.start();
  return (pod, Uri.parse('ws://127.0.0.1:${pod.webServer.port}$path'));
}

/// Stops a pod started by [serveRoute].
Future<void> stopPod(Serverpod pod) {
  return pod.shutdown(exitProcess: false);
}

/// A [Route] that answers every call with [result].
class ResultRoute extends Route {
  ResultRoute(this.result);

  final Result Function() result;

  @override
  Result handleCall(Session session, Request request) => result();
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
Stream<ServerEvent> eventsOf(Stream<ServerEvent> events, ServerEventType type) {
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
  await socket
      .firstWhere((chunk) {
        received.addAll(chunk);
        final end = latin1.decode(received).indexOf('\r\n\r\n');
        frame = end + 4;
        return end >= 0 && received.length > frame;
      })
      .timeout(limit);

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
