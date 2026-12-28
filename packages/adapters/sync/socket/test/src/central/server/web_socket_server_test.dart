// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/web_socket_server.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import '../../utils/stub.dart';

void main() {
  group('WebSocketServer', () {
    late MockHttpServer mockHttpServer;

    /// http request controller used to simulate incoming http requests
    /// that will be upgraded to websocket
    late StreamController<HttpRequest> httpRequestController;

    /// mock web socket transformer
    late MockWebSocketTransformer mockWebSocketTransformer;

    /// server instance
    late WebSocketServer server;

    /// registry instance
    late InMemoryCRDTServerRegistry registry;
    late List<MockWebSocket> mockWebSockets;

    /// codec instance
    late JsonMessageCodec<Message> codec;

    /// message sent controller used to observe every message
    /// sent from the server to the clients
    late StreamController<List<int>> messagesSent;

    setUp(() {
      messagesSent = StreamController<List<int>>.broadcast();
      mockHttpServer = MockHttpServer();
      httpRequestController = StreamController<HttpRequest>.broadcast();
      registry = InMemoryCRDTServerRegistry();
      mockWebSocketTransformer = MockWebSocketTransformer();
      mockWebSockets = <MockWebSocket>[];
      codec = JsonMessageCodec<Message>(
        toJson: (message) => message.toJson(),
        fromJson: (json) =>
            CentralMessage.fromJson(json) ?? Message.fromJson(json),
      );
      server = WebSocketServer.test(
        serverFactory: () async => mockHttpServer,
        serverRegistry: registry,
        serverTransformer: mockWebSocketTransformer,
      );
    });

    tearDown(() async {
      await server.stop();
      await registry.clear();
      await httpRequestController.close();
    });

    test('should create a server', () {
      late WebSocketServer server;
      expect(
        () {
          server = WebSocketServer(
            serverFactory: () async => MockHttpServer(),
            serverRegistry: InMemoryCRDTServerRegistry(),
          );
        },
        returnsNormally,
      );

      expect(server.host, '');
      expect(server.port, 0);
      expect(server.serverEvents.isBroadcast, isTrue);
    });

    test('should return false and emit an error when start fails', () async {
      final failingServer = WebSocketServer.test(
        serverFactory: () async => throw Exception('cannot bind'),
        serverRegistry: registry,
        serverTransformer: mockWebSocketTransformer,
      );
      final events = <ServerEvent>[];
      failingServer.serverEvents.listen(events.add);

      final started = await failingServer.start();

      expect(started, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(
        events.where((e) => e.type == ServerEventType.error),
        isNotEmpty,
      );
    });

    test('should start the server', () async {
      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
      );

      final started = await server.start();
      expect(started, isTrue);

      verify(
        () => mockHttpServer.listen(
          any(),
          onError: any(named: 'onError'),
          cancelOnError: any(named: 'cancelOnError'),
          onDone: any(named: 'onDone'),
        ),
      ).called(1);
    });

    test('should upgrade request to websocket', () async {
      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
      );
      stubWebSocket(
        mockWebSocketTransformer: mockWebSocketTransformer,
        serverSockets: mockWebSockets,
        clientSockets: <MockWebSocket>[],
        messagesSent: messagesSent,
      );

      final started = await server.start();
      expect(started, isTrue);

      httpRequestController.add(MockHttpRequest());

      await Future<void>.delayed(Duration.zero);

      verify(() => mockWebSocketTransformer.upgrade(any())).called(1);
    });

    test('should answer a request that is not an upgrade with 400', () async {
      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
      );
      when(() => mockWebSocketTransformer.isUpgradeRequest(any()))
          .thenReturn(false);
      final request = MockHttpRequest();
      final response = MockHttpResponse();
      when(() => request.response).thenReturn(response);
      when(response.close).thenAnswer((_) async => null);

      await server.start();
      httpRequestController.add(request);
      await Future<void>.delayed(Duration.zero);

      verify(() => response.statusCode = HttpStatus.badRequest).called(1);
      verify(response.close).called(1);
      verifyNever(() => mockWebSocketTransformer.upgrade(any()));
    });

    test('should report a failed upgrade and accept the next one', () async {
      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
      );
      final error = StateError('cannot upgrade');
      when(() => mockWebSocketTransformer.isUpgradeRequest(any()))
          .thenReturn(true);
      when(() => mockWebSocketTransformer.upgrade(any()))
          .thenAnswer((_) => Future<WebSocket>.error(error));
      final events = <ServerEvent>[];
      server.serverEvents.listen(events.add);
      await server.start();

      httpRequestController.add(MockHttpRequest());
      await Future<void>.delayed(Duration.zero);

      final failure =
          events.singleWhere((e) => e.type == ServerEventType.error);
      expect(failure.error, same(error));
      expect(failure.stackTrace, isNotNull);

      stubWebSocket(
        mockWebSocketTransformer: mockWebSocketTransformer,
        serverSockets: mockWebSockets,
        clientSockets: <MockWebSocket>[],
        messagesSent: messagesSent,
      );
      httpRequestController.add(MockHttpRequest());
      await Future<void>.delayed(Duration.zero);

      expect(events.last.type, ServerEventType.clientConnected);
    });

    test('should report an error of the http server and stay up', () async {
      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
      );
      const error = SocketException('accept failed');
      final events = <ServerEvent>[];
      server.serverEvents.listen(events.add);
      await server.start();

      httpRequestController.addError(error, StackTrace.current);
      await Future<void>.delayed(Duration.zero);

      final failure =
          events.singleWhere((e) => e.type == ServerEventType.error);
      expect(failure.error, same(error));
      expect(failure.stackTrace, isNotNull);
      expect(server.isRunning, isTrue);
    });

    test('should ignore a 400 answer that cannot be sent', () async {
      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
      );
      when(() => mockWebSocketTransformer.isUpgradeRequest(any()))
          .thenReturn(false);
      final request = MockHttpRequest();
      final response = MockHttpResponse();
      when(() => request.response).thenReturn(response);
      when(response.close).thenAnswer(
        (_) => Future<dynamic>.error(const SocketException('client gone')),
      );

      await server.start();
      httpRequestController.add(request);
      await Future<void>.delayed(Duration.zero);

      verify(response.close).called(1);
    });

    test('should create a session', () async {
      final completer = Completer<ServerEvent>();

      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
      );
      stubWebSocket(
        mockWebSocketTransformer: mockWebSocketTransformer,
        serverSockets: mockWebSockets,
        clientSockets: <MockWebSocket>[],
        messagesSent: messagesSent,
      );

      server.serverEvents.listen((data) {
        if (data.type == ServerEventType.clientConnected) {
          completer.complete(data);
        }
      });
      await server.start();

      httpRequestController.add(MockHttpRequest());

      final event = await completer.future;

      expect(completer.isCompleted, isTrue);
      expect(event.type, ServerEventType.clientConnected);
      expect(event.message, contains('Client connected'));
    });

    test(
      'should handle handshake',
      () async {
        final completer = Completer<Message>();
        final documentId = PeerId.generate().id;

        final events = <ServerEvent>[];

        stubHttpServer(
          mockHttpServer: mockHttpServer,
          httpRequestController: httpRequestController,
        );
        stubWebSocket(
          mockWebSocketTransformer: mockWebSocketTransformer,
          serverSockets: mockWebSockets,
          clientSockets: <MockWebSocket>[],
          messagesSent: messagesSent,
        );

        await registry.addDocument(documentId);

        messagesSent.stream.listen((data) {
          final message = codec.decode(data);
          completer.complete(message);
        });
        server.serverEvents.listen(events.add);
        await server.start();

        httpRequestController.add(MockHttpRequest());
        final client = PeerId.generate();
        await Future<void>.delayed(Duration.zero);

        mockWebSockets.first.incomingController.add(
          codec.encode(
            HandshakeRequestMessage(
              author: client,
              documentId: documentId,
              versionVector: VersionVector({}),
            ),
          )!,
        );

        final message = await completer.future;

        expect(completer.isCompleted, isTrue);
        expect(message.type, CentralMessageType.handshakeResponse);
        expect(message.documentId, documentId);
        expect(message, isA<HandshakeResponseMessage>());

        await Future<void>.delayed(Duration.zero);

        final handshakeMessage = events.last;
        expect(
          handshakeMessage.message,
          contains('handshake completed:'),
        );
      },
    );
  });

  group(
    'WebSocketServer on a real socket',
    () {
      const limit = Duration(seconds: 2);

      test('stop() closes the port and start() serves again', () async {
        final ports = <int>[];
        final server = WebSocketServer(
          serverFactory: () async {
            final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
            addTearDown(() => http.close(force: true));
            ports.add(http.port);
            return http;
          },
          serverRegistry: InMemoryCRDTServerRegistry(),
        );
        addTearDown(server.dispose);

        await Future.wait([server.start(), server.start()]).timeout(limit);
        await server.stop().timeout(limit);

        for (final port in ports) {
          await expectLater(
            Socket.connect(InternetAddress.loopbackIPv4, port, timeout: limit),
            throwsA(isA<SocketException>()),
          );
        }
        expect(ports, hasLength(1));

        expect(await server.start().timeout(limit), isTrue);
        final connected = server.serverEvents.firstWhere(
          (event) => event.type == ServerEventType.clientConnected,
        );
        final socket = await WebSocket.connect(
          'ws://${server.host}:${server.port}',
        ).timeout(limit);
        addTearDown(socket.close);
        await connected.timeout(limit);
      });
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );
}
