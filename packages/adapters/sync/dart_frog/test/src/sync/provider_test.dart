// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_socket_sync/server.dart';
import 'package:crdt_socket_sync_dart_frog/sync.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';

import '../utils/serve.dart';

void main() {
  group('crdtSyncHostProvider', () {
    test('exposes the host under the type context.read matches on', () async {
      final registry = InMemoryCRDTServerRegistry();
      final host = CentralSessionHost(serverRegistry: registry);
      addTearDown(registry.clear);
      addTearDown(host.dispose);

      CentralSessionHost? read;

      final handler = ((RequestContext context) {
        read = context.read<CentralSessionHost>();
        return Response(body: 'ok');
      }).use(crdtSyncHostProvider(host));

      final (server, url) = await serveOnLoopback(handler);
      addTearDown(() => server.close(force: true));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(url.replace(scheme: 'http'));
      await request.close().timeout(limit);

      expect(read, same(host));
    });
  });
}
