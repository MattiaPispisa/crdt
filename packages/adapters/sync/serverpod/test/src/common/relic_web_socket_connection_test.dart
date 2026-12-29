// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';

import 'package:crdt_lf_sync/transport.dart';
import 'package:crdt_socket_sync_serverpod/src/common/relic_web_socket_connection.dart';
import 'package:serverpod/serverpod.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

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

    runTransportConnectionConformanceTests(
      name: 'RelicWebSocketConnection',
      sendAfterOwnCloseFails: false,
      sendAfterPeerCloseFails: false,
      connect: () async {
        final peer = _PeerConnection(await connectClient(url));
        return (await accepted.future.timeout(limit), peer);
      },
    );

    test('close() reaches the peer as a normal closure', () async {
      final channel = await connectClient(url);
      final connection = await accepted.future.timeout(limit);
      final ended = channel.stream.drain<void>();
      // The server reads the reply to its close frame.
      connection.incoming.drain<void>().ignore();

      await connection.close().timeout(limit);
      await ended.timeout(limit);

      expect(channel.closeCode, 1000);
    });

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
  });
}

class _PeerConnection implements TransportConnection {
  _PeerConnection(this._channel);

  final WebSocketChannel _channel;
  bool _closed = false;

  @override
  Stream<List<int>> get incoming => _channel.stream.map(bytesOf);

  @override
  Future<void> send(List<int> data) async => _channel.sink.add(data);

  @override
  Future<void> close() async {
    _closed = true;
    await _channel.sink.close(1000);
  }

  @override
  bool get isConnected => !_closed && _channel.closeCode == null;
}
