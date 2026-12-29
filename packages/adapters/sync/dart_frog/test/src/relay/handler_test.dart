// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/relay_server.dart';
import 'package:crdt_socket_sync_dart_frog/relay.dart';
import 'package:test/test.dart';

import '../utils/serve.dart';

/// The handler is thin, so this is about the protocol working through the
/// route: a real socket upgraded by Dart Frog joins a room.
void main() {
  group('crdtRelayWebSocketHandler', () {
    late InMemoryRelayStore store;
    late RelaySessionHost host;
    late HttpServer server;
    late Uri url;

    setUp(() async {
      store = InMemoryRelayStore();
      host = RelaySessionHost(store: store);
      (server, url) = await serveOnLoopback(crdtRelayWebSocketHandler(host));
    });

    tearDown(() async {
      await host.dispose();
      await server.close(force: true);
    });

    test('a relay client joins a room through the route', () async {
      const roomId = 'room-1';
      await host.start();

      final codec = JsonMessageCodec<Message>(
        toJson: (message) => message.toJson(),
        fromJson: (json) =>
            RelayMessage.fromJson(json) ?? Message.fromJson(json),
      );

      final channel = await connectClient(url);

      final hello = codec.encode(
        RelayHelloMessage(documentId: roomId, author: PeerId.generate()),
      )!;
      channel.sink.add(hello);

      final reply =
          codec.decode(bytesOf(await channel.stream.first.timeout(limit)));
      final welcome = reply! as RelayWelcomeMessage;
      expect(welcome.documentId, roomId);
      expect(welcome.sessionId, isNotEmpty);
    });

    test('only an allowed origin is upgraded', () async {
      final (server, url) = await serveOnLoopback(
        crdtRelayWebSocketHandler(
          host,
          allowedOrigins: ['http://app.example'],
        ),
      );
      addTearDown(() => server.close(force: true));
      await host.start();

      final connected = <ServerEvent>[];
      eventsOf(host.serverEvents, ServerEventType.clientConnected)
          .listen(connected.add);

      expect(
        await upgradeStatus(url, origin: 'http://evil.example'),
        HttpStatus.forbidden,
      );
      await expectOnlyClientTaken(
        host.serverEvents,
        connected,
        url,
        origin: 'http://app.example',
      );
    });

    test('pingInterval makes the server ping the socket', () async {
      final (server, url) = await serveOnLoopback(
        crdtRelayWebSocketHandler(
          host,
          pingInterval: const Duration(milliseconds: 50),
        ),
      );
      addTearDown(() => server.close(force: true));
      await host.start();

      await expectPing(url);
    });

    test('protocols picks the subprotocol of the socket', () async {
      final (server, url) = await serveOnLoopback(
        crdtRelayWebSocketHandler(host, protocols: ['crdt']),
      );
      addTearDown(() => server.close(force: true));
      await host.start();

      final socket =
          await WebSocket.connect('$url', protocols: ['crdt']).timeout(limit);
      addTearDown(socket.close);

      expect(socket.protocol, 'crdt');
    });
  });
}
