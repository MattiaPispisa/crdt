// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// The aliases are what this test checks.
// ignore_for_file: deprecated_member_use_from_same_package

import 'package:crdt_socket_sync/client.dart' as client;
import 'package:crdt_socket_sync/relay_client.dart' as relay_client;
import 'package:crdt_socket_sync/relay_server.dart' as relay_server;
import 'package:crdt_socket_sync/server.dart' as server;
import 'package:test/test.dart';

void main() {
  group('deprecated names', () {
    test('of client.dart are the new types', () {
      expect(client.CRDTSocketClient, client.CRDTSessionClient);
      expect(client.SocketClientProvider, client.PluginClientProvider);
      expect(client.SyncManager, client.CentralSyncManager);
      expect(client.SyncMessage, client.CentralMessage);
      expect(client.SyncSessionEvent, client.CentralSessionEvent);
      expect(client.SyncSessionEventGeneric, client.CentralSessionEventGeneric);
      expect(client.SyncSessionEventType, client.CentralSessionEventType);
      expect(
        client.SessionEventChangeApplied,
        client.CentralSessionEventChangeApplied,
      );
    });

    test('of server.dart are the new types', () {
      expect(server.CRDTSocketServer, server.CRDTSyncServer);
      expect(server.SocketServerProvider, server.PluginServerProvider);
      expect(server.SyncMessage, server.CentralMessage);
      expect(server.SyncSessionEvent, server.CentralSessionEvent);
      expect(server.SyncSessionEventGeneric, server.CentralSessionEventGeneric);
      expect(server.SyncSessionEventType, server.CentralSessionEventType);
      expect(
        server.SessionEventChangeApplied,
        server.CentralSessionEventChangeApplied,
      );
      expect(server.DocumentSessionHost, server.CentralSessionHost);
      expect(server.DocumentClientSession, server.CentralClientSession);
    });

    test('of relay_client.dart are the new types', () {
      expect(relay_client.RelaySocketClient, relay_client.RelayClient);
    });

    test('of relay_server.dart are the new types', () {
      expect(relay_server.CRDTSocketServer, relay_server.CRDTSyncServer);
      expect(
        relay_server.SocketServerProvider,
        relay_server.PluginServerProvider,
      );
    });
  });
}
