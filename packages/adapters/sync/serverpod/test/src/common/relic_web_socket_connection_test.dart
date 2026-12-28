// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';

import 'package:crdt_socket_sync_serverpod/src/common/relic_web_socket_connection.dart';
import 'package:serverpod/serverpod.dart';
import 'package:test/test.dart';

import '../utils/serve.dart';

void main() {
  group('RelicWebSocketConnection', () {
    late Serverpod pod;
    late Uri url;
    late Completer<RelicWebSocketConnection> accepted;

    setUp(() async {
      accepted = Completer<RelicWebSocketConnection>();
      (pod, url) = await serveRoute(
        ResultRoute(
          () => WebSocketUpgrade(
            (ws) => accepted.complete(RelicWebSocketConnection(ws)),
          ),
        ),
      );
    });

    tearDown(() => stopPod(pod));

    test('text and binary frames both arrive as bytes', () async {
      final channel = await connectClient(url);
      final connection = await accepted.future.timeout(limit);

      final received = connection.incoming.take(2).toList();

      channel.sink
        ..add('hi')
        ..add([1, 2, 3]);

      expect(await received.timeout(limit), [
        [104, 105],
        [1, 2, 3],
      ]);
    });

    test('send reaches the peer', () async {
      final channel = await connectClient(url);
      final connection = await accepted.future.timeout(limit);

      await connection.send([4, 5, 6]);

      expect(bytesOf(await channel.stream.first.timeout(limit)), [4, 5, 6]);
    });

    test('close ends the peer stream and the connection', () async {
      final channel = await connectClient(url);
      final connection = await accepted.future.timeout(limit);
      final incomingDone = connection.incoming.drain<void>();

      expect(connection.isConnected, isTrue);

      await connection.close();

      await expectLater(channel.stream.drain<void>().timeout(limit), completes);
      await expectLater(incomingDone.timeout(limit), completes);
      expect(connection.isConnected, isFalse);
    });
  });
}
