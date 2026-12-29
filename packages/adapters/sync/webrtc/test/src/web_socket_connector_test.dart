// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart'
    show TransportClosedException;
import 'package:crdt_webrtc_sync/src/web_socket_connector.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  late HttpServer server;
  late List<WebSocket> sockets;

  setUp(() async {
    sockets = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.transform(WebSocketTransformer()).listen((socket) {
      sockets.add(socket);
      socket.listen((_) {});
    });
  });

  tearDown(() async {
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  });

  String url() => 'ws://127.0.0.1:${server.port}';

  runTransportConnectionConformanceTests(
    name: 'WebSocketConnection of a server',
    connect: () async {
      final (url, upgraded) = await serveSocket();
      final client = await WebSocketSignalingConnector('$url').connect();
      return (
        WebSocketConnection(IOWebSocketChannel(await upgraded)),
        client,
      );
    },
  );

  test('a text frame arrives as bytes', () async {
    final connection = await WebSocketSignalingConnector(url()).connect();
    addTearDown(connection.close);
    final incoming = connection.incoming.first;

    sockets.single.add('caffè');

    expect(await incoming, utf8.encode('caffè'));
  });

  test('ends with the close code when the server closes the socket', () async {
    final connection = await WebSocketSignalingConnector(url()).connect();
    final ended = expectLater(
      connection.incoming,
      emitsInOrder([
        emitsError(
          isA<TransportClosedException>()
              .having((e) => e.code, 'code', 4001)
              .having((e) => e.reason, 'reason', 'kicked'),
        ),
        emitsDone,
      ]),
    );

    await sockets.single.close(4001, 'kicked');
    await ended;
    expect(connection.isConnected, isFalse);
  });

  test('a frame that is neither bytes nor text is a FormatException', () async {
    final connection = WebSocketConnection(_ChannelOf(Stream.value(42)));

    await expectLater(
      connection.incoming.first,
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          '[WebSocketConnection] a frame is neither bytes nor text.',
        ),
      ),
    );
  });

  test('fails to connect where no server listens', () async {
    final port = server.port;
    await server.close(force: true);

    await expectLater(
      WebSocketSignalingConnector('ws://127.0.0.1:$port').connect(),
      throwsA(isA<WebSocketChannelException>()),
    );
  });
}

class _ChannelOf extends Fake implements WebSocketChannel {
  _ChannelOf(this.stream);

  @override
  final Stream<Object?> stream;
}
