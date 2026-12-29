// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crdt_socket_sync/web_socket_server.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:test/test.dart';

import '../../utils/stub.dart';

/// The next event of [type] of [server].
Future<ServerEvent> _next(WebSocketServer server, ServerEventType type) =>
    server.serverEvents.firstWhere((event) => event.type == type);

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

    setUp(() {
      mockHttpServer = MockHttpServer();
      httpRequestController = StreamController<HttpRequest>.broadcast();
      registry = InMemoryCRDTServerRegistry();
      mockWebSocketTransformer = MockWebSocketTransformer();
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

    test('has no host nor port before start', () {
      expect(server.host, '');
      expect(server.port, 0);
    });

    test('should refuse an alignedCompactAfter that is not positive', () {
      for (final create in [WebSocketServer.new, WebSocketServer.test]) {
        expect(
          () => create(
            serverFactory: () async => mockHttpServer,
            serverRegistry: registry,
            alignedCompactAfter: 0,
          ),
          throwsArgumentError,
        );
      }
    });

    test('should return false and emit an error when start fails', () async {
      final failingServer = WebSocketServer.test(
        serverFactory: () async => throw Exception('cannot bind'),
        serverRegistry: registry,
        serverTransformer: mockWebSocketTransformer,
      );
      final error = _next(failingServer, ServerEventType.error);

      expect(await failingServer.start(), isFalse);
      await error;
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
      final answered = Completer<void>();
      when(response.close).thenAnswer((_) async => answered.complete());

      await server.start();
      httpRequestController.add(request);
      await answered.future;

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
      await server.start();

      final failed = _next(server, ServerEventType.error);
      httpRequestController.add(MockHttpRequest());

      final failure = await failed;
      expect(failure.error, same(error));
      expect(failure.stackTrace, isNotNull);

      final socket = MockWebSocket();
      when(() => socket.close(any())).thenAnswer((_) async {});
      when(() => mockWebSocketTransformer.upgrade(any()))
          .thenAnswer((_) async => socket);
      final connected = _next(server, ServerEventType.clientConnected);
      httpRequestController.add(MockHttpRequest());
      await connected;
    });

    test('should report an error of the http server and stay up', () async {
      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
      );
      const error = SocketException('accept failed');
      await server.start();

      final failed = _next(server, ServerEventType.error);
      httpRequestController.addError(error, StackTrace.current);

      final failure = await failed;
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
      final answered = Completer<void>();
      when(response.close).thenAnswer((_) {
        answered.complete();
        return Future<dynamic>.error(const SocketException('client gone'));
      });

      await server.start();
      httpRequestController.add(request);
      await answered.future;

      verify(response.close).called(1);
    });
  });

  group(
    'WebSocketServer on a real socket',
    () {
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
