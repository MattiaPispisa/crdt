// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';

import 'package:crdt_socket_sync/web_socket_server.dart';
import 'package:mocktail/mocktail.dart';

/// Mock implementations for WebSocket server testing
class MockHttpServer extends Mock implements HttpServer {}

class MockHttpRequest extends Mock implements HttpRequest {}

class MockHttpResponse extends Mock implements HttpResponse {}

class MockWebSocketTransformer extends Mock
    implements WebSocketServerTransformer {}

/// A socket that stays open and never receives anything.
class MockWebSocket extends Mock implements WebSocket {
  @override
  Stream<S> map<S>(S Function(dynamic event) convert) {
    return StreamController<S>().stream;
  }
}

/// Stub configuration for HTTP server in tests
///
/// When [mockHttpServer] is listened
/// the [httpRequestController] is returned.
void stubHttpServer({
  required MockHttpServer mockHttpServer,
  required StreamController<HttpRequest> httpRequestController,
}) {
  registerFallbackValue(MockHttpRequest());

  // Mock the http server
  when(() => mockHttpServer.address).thenReturn(InternetAddress.loopbackIPv4);
  when(() => mockHttpServer.port).thenReturn(8080);
  when(
    () => mockHttpServer.listen(
      any(),
      onError: any(named: 'onError'),
      cancelOnError: any(named: 'cancelOnError'),
      onDone: any(named: 'onDone'),
    ),
  ).thenAnswer((invocation) {
    final onData =
        invocation.positionalArguments[0] as void Function(HttpRequest);
    return httpRequestController.stream.listen(
      onData,
      onError: invocation.namedArguments[const Symbol('onError')] as Function?,
      cancelOnError:
          invocation.namedArguments[const Symbol('cancelOnError')] as bool?,
      onDone:
          invocation.namedArguments[const Symbol('onDone')] as void Function()?,
    );
  });
  when(() => mockHttpServer.close()).thenAnswer((_) async {});
}
