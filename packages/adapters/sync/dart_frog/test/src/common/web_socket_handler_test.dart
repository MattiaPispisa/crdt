// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_socket_sync/server.dart';
import 'package:crdt_socket_sync_dart_frog/src/common/web_socket_handler.dart';
import 'package:test/test.dart';

import '../utils/serve.dart';

/// The seam both modes share: a socket upgraded by Dart Frog reaches the host
/// as a session, and a refused one is hung up on.
void main() {
  group('hostWebSocketHandler', () {
    late InMemoryCRDTServerRegistry registry;
    late CentralSessionHost host;
    late HttpServer server;
    late Uri url;

    setUp(() async {
      registry = InMemoryCRDTServerRegistry();
      host = CentralSessionHost(serverRegistry: registry);
      (server, url) = await serveOnLoopback(
        hostWebSocketHandler(
          host,
          protocols: null,
          allowedOrigins: null,
          pingInterval: null,
        ),
      );
    });

    tearDown(() async {
      await host.dispose();
      await registry.clear();
      await server.close(force: true);
    });

    test('an upgraded request becomes a session on the host', () async {
      await host.start();

      final connected = eventsOf(
        host.serverEvents,
        ServerEventType.clientConnected,
      ).first;

      await connectClient(url);

      await expectLater(connected.timeout(limit), completes);
    });

    test('a client that closes is a disconnection on the host', () async {
      await host.start();

      final connected = eventsOf(
        host.serverEvents,
        ServerEventType.clientConnected,
      ).first;
      final disconnected = eventsOf(
        host.serverEvents,
        ServerEventType.clientDisconnected,
      ).first;

      final channel = await connectClient(url);
      await connected.timeout(limit);
      await channel.sink.close();

      await expectLater(disconnected.timeout(limit), completes);
    });

    test('a stopped host hangs up instead of leaving the socket open',
        () async {
      await host.start();
      await host.stop();

      final channel = await connectClient(url);

      // The refusal closes the connection from the server side, which the
      // client sees as its stream ending. Without it the client would sit on
      // a socket nobody is reading.
      await expectLater(channel.stream.drain<void>().timeout(limit), completes);
    });

    test('a request that is not an upgrade is answered with a 404', () async {
      await host.start();

      final connected = <ServerEvent>[];
      eventsOf(host.serverEvents, ServerEventType.clientConnected)
          .listen(connected.add);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(url.replace(scheme: 'http'));
      final response = await request.close().timeout(limit);

      expect(response.statusCode, HttpStatus.notFound);
      await expectOnlyClientTaken(host.serverEvents, connected, url);
    });
  });
}
