// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crdt_lf_sync/session_host.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:test/test.dart';

const _connected = ServerEvent(
  type: ServerEventType.clientConnected,
  message: 'connected',
);
const _other = ServerEvent(type: ServerEventType.error, message: 'other');

void main() {
  late HttpServer server;
  late Uri url;
  late StreamController<ServerEvent> events;

  setUp(() async {
    events = StreamController.broadcast();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      ..listen((request) async {
        if (request.headers.value('origin') == 'refused') {
          request.response.statusCode = HttpStatus.forbidden;
          await request.response.close();
          return;
        }
        final socket = await WebSocketTransformer.upgrade(request);
        socket
          ..pingInterval = const Duration(milliseconds: 20)
          ..listen(socket.add);
        events.add(_connected);
      });
    url = Uri.parse('ws://127.0.0.1:${server.port}');
  });

  tearDown(() async {
    await server.close(force: true);
    await events.close();
  });

  test('connectClient returns a ready channel', () async {
    final channel = await connectClient(url);
    channel.sink.add('echo');

    expect(await channel.stream.first.timeout(limit), 'echo');
  });

  test('serveSocket gives the socket of the client that dials', () async {
    final (url, upgraded) = await serveSocket();
    final channel = await connectClient(url);
    (await upgraded.timeout(limit)).add('hi');

    expect(await channel.stream.first.timeout(limit), 'hi');
  });

  test('eventsOf keeps one type', () async {
    final kept = eventsOf(events.stream, ServerEventType.error).first;
    events
      ..add(_connected)
      ..add(_other);

    expect(await kept, _other);
  });

  test('expectOnlyClientTaken passes with one connection', () async {
    final connected = <ServerEvent>[];
    events.stream.listen(connected.add);

    await expectOnlyClientTaken(events.stream, connected, url);
  });

  test('expectOnlyClientTaken fails with an earlier connection', () async {
    final connected = <ServerEvent>[_connected];
    events.stream.listen(connected.add);

    await expectLater(
      expectOnlyClientTaken(events.stream, connected, url, origin: 'ok'),
      throwsA(isA<TestFailure>()),
    );
  });

  test('upgradeStatus is the status of the answer', () async {
    expect(await upgradeStatus(url), HttpStatus.switchingProtocols);
    expect(await upgradeStatus(url, origin: 'refused'), HttpStatus.forbidden);
  });

  test('expectPing sees the ping of the server', () => expectPing(url));

  test('bytesOf reads text and binary frames', () {
    expect(bytesOf('é'), utf8.encode('é'));
    expect(bytesOf(<int>[1, 2]), [1, 2]);
  });
}
