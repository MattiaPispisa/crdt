// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

// `Handler` is a CRDT handler in crdt_lf and a request handler in dart_frog.
import 'package:crdt_lf/crdt_lf.dart' hide Handler;
import 'package:crdt_socket_sync/server.dart';
import 'package:crdt_socket_sync_dart_frog/sync.dart';
import 'package:test/test.dart';

import '../utils/serve.dart';

/// The handler is thin, so this is about the protocol working through the
/// route: a real socket upgraded by Dart Frog completes the handshake.
void main() {
  group('crdtSyncWebSocketHandler', () {
    late InMemoryCRDTServerRegistry registry;
    late CentralSessionHost host;
    late HttpServer server;
    late Uri url;

    setUp(() async {
      registry = InMemoryCRDTServerRegistry();
      host = CentralSessionHost(serverRegistry: registry);
      (server, url) = await serveOnLoopback(crdtSyncWebSocketHandler(host));
    });

    tearDown(() async {
      await host.dispose();
      await registry.clear();
      await server.close(force: true);
    });

    test('a client completes the handshake through the route', () async {
      const documentId = 'doc-1';
      await registry.addDocument(documentId);
      await host.start();

      final codec = JsonMessageCodec<Message>(
        toJson: (message) => message.toJson(),
        fromJson: (json) =>
            CentralMessage.fromJson(json) ?? Message.fromJson(json),
      );

      final channel = await connectClient(url);

      final handshake = codec.encode(
        HandshakeRequestMessage(
          author: PeerId.generate(),
          documentId: documentId,
          versionVector: VersionVector({}),
        ),
      )!;
      channel.sink.add(handshake);

      final reply =
          codec.decode(bytesOf(await channel.stream.first.timeout(limit)));
      expect(reply, isA<HandshakeResponseMessage>());
    });

    test('only an allowed origin is upgraded', () async {
      final (server, url) = await serveOnLoopback(
        crdtSyncWebSocketHandler(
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
        crdtSyncWebSocketHandler(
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
        crdtSyncWebSocketHandler(host, protocols: ['crdt']),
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
