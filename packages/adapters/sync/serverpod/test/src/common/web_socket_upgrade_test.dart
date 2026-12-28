// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'package:crdt_lf_sync/central_server.dart';
import 'package:crdt_socket_sync_serverpod/src/common/web_socket_upgrade.dart';
import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';

import '../utils/serve.dart';

void main() {
  group('hostWebSocketUpgrade', () {
    late InMemoryCRDTServerRegistry registry;
    late CentralSessionHost host;
    late Serverpod pod;
    late Uri url;

    Future<void> serveUpgrade() async {
      (pod, url) = await serveRoute(
        ResultRoute(
          () => hostWebSocketUpgrade(
            host,
            pingInterval: null,
            allowAnyOrigin: false,
          ),
        ),
      );
    }

    setUp(() {
      registry = InMemoryCRDTServerRegistry();
      host = CentralSessionHost(serverRegistry: registry);
    });

    tearDown(() async {
      await host.dispose();
      await registry.clear();
      await stopPod(pod);
    });

    test('an upgraded request becomes a session on the host', () async {
      await serveUpgrade();
      await host.start();

      final connected = eventsOf(
        host.serverEvents,
        ServerEventType.clientConnected,
      ).first;

      await connectClient(url);

      await expectLater(connected.timeout(limit), completes);
    });

    test('a client that closes is a disconnection on the host', () async {
      await serveUpgrade();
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

    test(
      'a stopped host hangs up instead of leaving the socket open',
      () async {
        await serveUpgrade();
        await host.start();
        await host.stop();

        final channel = await connectClient(url);

        await expectLater(
          channel.stream.drain<void>().timeout(limit),
          completes,
        );
      },
    );
  });
}
