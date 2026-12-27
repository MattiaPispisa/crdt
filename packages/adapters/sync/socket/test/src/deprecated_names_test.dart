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
    });

    test('of server.dart are the new types', () {
      expect(server.CRDTSocketServer, server.CRDTSyncServer);
      expect(server.SocketServerProvider, server.PluginServerProvider);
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
