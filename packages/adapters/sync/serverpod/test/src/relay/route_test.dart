// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_server.dart';
import 'package:crdt_socket_sync_serverpod/relay.dart';
import 'package:serverpod/serverpod.dart' show Serverpod;
import 'package:test/test.dart';

import '../utils/serve.dart';

void main() {
  group('CrdtRelayRoute', () {
    late InMemoryRelayStore store;
    late RelaySessionHost host;
    late Serverpod pod;
    late Uri url;

    setUp(() {
      store = InMemoryRelayStore();
      host = RelaySessionHost(store: store);
    });

    tearDown(() async {
      await host.dispose();
      await stopPod(pod);
    });

    test('a relay client joins a room through the route', () async {
      (pod, url) = await serveRoute(CrdtRelayRoute(host), path: '/relay');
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

      final reply = codec.decode(
        bytesOf(await channel.stream.first.timeout(limit)),
      );
      final welcome = reply! as RelayWelcomeMessage;
      expect(welcome.documentId, roomId);
      expect(welcome.sessionId, isNotEmpty);
    });

    test('a cross-origin upgrade gets a 403', () async {
      (pod, url) = await serveRoute(CrdtRelayRoute(host), path: '/relay');
      await host.start();

      final connected = <ServerEvent>[];
      eventsOf(
        host.serverEvents,
        ServerEventType.clientConnected,
      ).listen(connected.add);

      expect(
        await upgradeStatus(url, origin: 'http://evil.example'),
        HttpStatus.forbidden,
      );
      await expectOnlyClientTaken(
        host.serverEvents,
        connected,
        url,
        origin: 'http://127.0.0.1',
      );
    });

    test('allowAnyOrigin lets a cross-origin upgrade in', () async {
      (pod, url) = await serveRoute(
        CrdtRelayRoute(host, allowAnyOrigin: true),
        path: '/relay',
      );
      await host.start();

      final connected = eventsOf(
        host.serverEvents,
        ServerEventType.clientConnected,
      ).first;

      final socket = await WebSocket.connect(
        '$url',
        headers: {'origin': 'http://evil.example'},
      ).timeout(limit);
      addTearDown(socket.close);

      await expectLater(connected.timeout(limit), completes);
    });

    test('pingInterval makes the server ping the socket', () async {
      (pod, url) = await serveRoute(
        CrdtRelayRoute(host, pingInterval: const Duration(milliseconds: 50)),
        path: '/relay',
      );
      await host.start();

      await expectPing(url);
    });
  });
}
