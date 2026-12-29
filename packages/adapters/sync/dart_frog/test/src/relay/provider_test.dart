// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_socket_sync_dart_frog/relay.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';

import '../utils/serve.dart';

void main() {
  group('crdtRelayHostProvider', () {
    test('exposes the host under the type context.read matches on', () async {
      final host = RelaySessionHost();
      addTearDown(host.dispose);

      RelaySessionHost? read;

      final handler = ((RequestContext context) {
        read = context.read<RelaySessionHost>();
        return Response(body: 'ok');
      }).use(crdtRelayHostProvider(host));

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
