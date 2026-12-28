// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:crdt_socket_sync_serverpod/sync.dart';
// `Message` is a protocol message in crdt_lf_sync and a request or
// response in serverpod.
import 'package:serverpod/serverpod.dart' hide Message;
import 'package:test/test.dart';

import '../utils/serve.dart';

const _token = 'open';

/// Lets in only the requests that carry [_token].
class _GuardedRoute extends CrdtSyncRoute {
  _GuardedRoute(super.sessionHost);

  @override
  FutureOr<Result> handleCall(Session session, Request request) {
    if (request.url.queryParameters['token'] != _token) {
      return Response.unauthorized();
    }
    return super.handleCall(session, request);
  }
}

void main() {
  group('CrdtSyncRoute', () {
    late InMemoryCRDTServerRegistry registry;
    late CentralSessionHost host;
    late Serverpod pod;
    late Uri url;

    setUp(() {
      registry = InMemoryCRDTServerRegistry();
      host = CentralSessionHost(serverRegistry: registry);
    });

    tearDown(() async {
      await host.dispose();
      await registry.clear();
      await stopPod(pod);
    });

    test('a client completes the handshake through the route', () async {
      (pod, url) = await serveRoute(CrdtSyncRoute(host), path: '/sync');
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

      final reply = codec.decode(
        bytesOf(await channel.stream.first.timeout(limit)),
      );
      expect(reply, isA<HandshakeResponseMessage>());
    });

    test('a cross-origin upgrade gets a 403', () async {
      (pod, url) = await serveRoute(CrdtSyncRoute(host), path: '/sync');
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
        CrdtSyncRoute(host, allowAnyOrigin: true),
        path: '/sync',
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
        CrdtSyncRoute(host, pingInterval: const Duration(milliseconds: 50)),
        path: '/sync',
      );
      await host.start();

      await expectPing(url);
    });

    test('a subclass refuses before the upgrade with a status code', () async {
      (pod, url) = await serveRoute(_GuardedRoute(host), path: '/sync');
      await host.start();

      final connected = <ServerEvent>[];
      eventsOf(
        host.serverEvents,
        ServerEventType.clientConnected,
      ).listen(connected.add);

      expect(await upgradeStatus(url), HttpStatus.unauthorized);
      await expectOnlyClientTaken(
        host.serverEvents,
        connected,
        url.replace(queryParameters: {'token': _token}),
      );
    });
  });
}
