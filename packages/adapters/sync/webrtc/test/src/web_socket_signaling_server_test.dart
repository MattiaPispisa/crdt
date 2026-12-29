// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:crdt_webrtc_sync/signaling_server.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/fake.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _room = 'room';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

/// A port that was free a moment ago.
Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

Future<int> _httpStatus(String url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}

/// A [ServerSocket] whose stream also carries the errors of [errors].
class _FailingServerSocket extends Fake implements ServerSocket {
  _FailingServerSocket(this._inner)
      : errors = StreamController<Socket>(sync: true);

  final ServerSocket _inner;
  final StreamController<Socket> errors;

  @override
  int get port => _inner.port;

  @override
  InternetAddress get address => _inner.address;

  @override
  StreamSubscription<Socket> listen(
    void Function(Socket socket)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    _inner.listen(errors.add, onDone: errors.close);
    return errors.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  Future<ServerSocket> close() => _inner.close();
}

void main() {
  late List<WebSocketSignalingServer> servers;

  Future<WebSocketSignalingServer> start({
    int port = 0,
    String? path,
    int maxPeers = SignalingProtocol.defaultMaxPeers,
    SignalingAuthorize? authorize,
    int maxPayloadSize = SignalingProtocol.defaultMaxPayloadSize,
    int? maxBufferSize,
  }) async {
    final server = WebSocketSignalingServer(
      port: port,
      address: InternetAddress.loopbackIPv4,
      path: path,
      maxPeers: maxPeers,
      authorize: authorize,
      maxPayloadSize: maxPayloadSize,
      maxBufferSize: maxBufferSize,
    );
    servers.add(server);
    expect(await server.start(), isTrue);
    return server;
  }

  TransportSignalingClient client(String url) {
    final client = TransportSignalingClient(
      connector: WebSocketSignalingConnector(url),
      token: 'secret',
      reconnectBaseDelay: const Duration(milliseconds: 20),
      reconnectMaxDelay: const Duration(milliseconds: 100),
      reconnectJitter: Duration.zero,
    );
    addTearDown(client.close);
    return client;
  }

  String urlOf(WebSocketSignalingServer server, [String path = '']) =>
      'ws://127.0.0.1:${server.port}$path';

  setUp(() => servers = []);

  tearDown(() async {
    for (final server in servers) {
      await server.dispose();
    }
  });

  test('peers join, see each other and exchange signals', () async {
    final server = await start();
    expect(server.port, isNot(0));
    expect(server.host, '127.0.0.1');

    final a = client(urlOf(server));
    final b = client(urlOf(server));
    final joinedA = a.peerEvents.first;
    expect(await a.join(room: _room, peerId: _peerId(1)), isTrue);
    expect(await b.join(room: _room, peerId: _peerId(2)), isTrue);

    expect(b.peers, {_peerId(1)});
    expect(await joinedA, SignalingPeerEvent.joined(_peerId(2)));
    expect(server.peersIn(_room), {_peerId(1), _peerId(2)});
    expect(a.connectionStatusValue, ConnectionStatus.connected);

    final received = b.payloads.first;
    await a.send(_peerId(2), 'offer');
    final payload = await received;
    expect(payload.from, _peerId(1));
    expect(payload.payload, 'offer');

    final left = a.peerEvents.first;
    await b.leave();
    expect(await left, SignalingPeerEvent.left(_peerId(2)));
  });

  test('authorize gets the room, the peer id and the token', () async {
    final calls = <(String, PeerId, String?)>[];
    final server = await start(
      authorize: (room, peerId, token) {
        calls.add((room, peerId, token));
        return peerId == _peerId(1);
      },
    );

    final allowed = client(urlOf(server));
    expect(await allowed.join(room: _room, peerId: _peerId(1)), isTrue);

    final refused = client(urlOf(server));
    expect(await refused.join(room: _room, peerId: _peerId(2)), isFalse);
    expect(refused.refusal?.code, SignalingProtocol.errorJoinRefused);
    expect(refused.connectionStatusValue, ConnectionStatus.error);

    expect(calls, [
      (_room, _peerId(1), 'secret'),
      (_room, _peerId(2), 'secret'),
    ]);
    expect(server.peersIn(_room), {_peerId(1)});
  });

  test('a join past maxPeers is refused as room full', () async {
    final server = await start(maxPeers: 1);
    final first = client(urlOf(server));
    expect(await first.join(room: _room, peerId: _peerId(1)), isTrue);

    final second = client(urlOf(server));
    final full = second.errors.first;
    unawaited(second.join(room: _room, peerId: _peerId(2)));
    expect((await full).code, SignalingProtocol.errorRoomFull);
    expect(server.peersIn(_room), {_peerId(1)});
  });

  test('a signal longer than maxPayloadSize is refused', () async {
    final server = await start(maxPayloadSize: 10);
    final a = client(urlOf(server));
    final b = client(urlOf(server));
    await a.join(room: _room, peerId: _peerId(1));
    await b.join(room: _room, peerId: _peerId(2));

    final refusal = a.errors.first;
    final received = b.payloads.first;
    await a.send(_peerId(2), 'x' * 11);
    await a.send(_peerId(2), 'y' * 10);
    expect((await received).payload, 'y' * 10);
    expect((await refusal).code, Protocol.errorMessageTooLarge);
  });

  test('a signal that does not fit in maxBufferSize is refused', () async {
    final server = await start(maxBufferSize: 2000);
    final a = client(urlOf(server));
    final b = client(urlOf(server));
    await a.join(room: _room, peerId: _peerId(1));
    await b.join(room: _room, peerId: _peerId(2));

    final refusal = a.errors.first;
    final received = b.payloads.first;
    await a.send(_peerId(2), 'x' * 1000);
    await a.send(_peerId(2), 'small');
    expect((await received).payload, 'small');
    expect((await refusal).code, SignalingProtocol.errorPeerBusy);
  });

  test('with a path, only WebSockets on that path are accepted', () async {
    final server = await start(path: '/signal');

    final inPath = client(urlOf(server, '/signal'));
    expect(await inPath.join(room: _room, peerId: _peerId(1)), isTrue);

    await expectLater(
      WebSocketSignalingConnector(urlOf(server, '/other')).connect(),
      throwsA(isA<WebSocketChannelException>()),
    );
    expect(
      await _httpStatus('http://127.0.0.1:${server.port}/other'),
      HttpStatus.notFound,
    );
    expect(
      await _httpStatus('http://127.0.0.1:${server.port}/signal'),
      HttpStatus.badRequest,
    );
  });

  test('a path without a leading slash is refused', () {
    expect(
      () => WebSocketSignalingServer(port: 0, path: 'signal'),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          startsWith('[WebSocketSignalingServer]'),
        ),
      ),
    );
  });

  test('concurrent starts bind one server', () async {
    final port = await _freePort();
    final server = WebSocketSignalingServer(
      port: port,
      address: InternetAddress.loopbackIPv4,
    );
    servers.add(server);

    expect(await Future.wait([server.start(), server.start()]), [true, true]);
    expect(server.port, port);
    final peer = client(urlOf(server));
    expect(await peer.join(room: _room, peerId: _peerId(1)), isTrue);
  });

  test('stop drops the peers and frees the port; start serves again', () async {
    final port = await _freePort();
    final server = await start(port: port);

    final peer = client(urlOf(server));
    expect(await peer.join(room: _room, peerId: _peerId(1)), isTrue);

    final stopped = server.serverEvents.firstWhere(
      (event) => event.type == ServerEventType.stopped,
    );
    await server.stop();
    expect(server.port, 0);
    expect(server.host, '');
    expect(server.rooms, isEmpty);
    await stopped;
    await waitFor(
      peer.connectionStatus,
      () => !peer.connectionStatusValue.isConnected,
    );

    expect(await server.start(), isTrue);
    expect(server.port, port);
    // The client joins again by itself.
    await waitFor(
      peer.connectionStatus,
      () => peer.connectionStatusValue.isConnected,
    );
    expect(server.peersIn(_room), {_peerId(1)});
  });

  test('a port in use fails the start with an error event', () async {
    final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(taken.close);
    final server = WebSocketSignalingServer(
      port: taken.port,
      address: InternetAddress.loopbackIPv4,
    );
    servers.add(server);
    final error = server.serverEvents.first;

    expect(await server.start(), isFalse);
    expect((await error).type, ServerEventType.error);
    expect(server.port, 0);
  });

  test('a failed upgrade is an error event, and the next peer joins', () async {
    final server = await start();
    final event = server.serverEvents
        .firstWhere((event) => event.type == ServerEventType.error);
    final http = HttpClient();
    addTearDown(() => http.close(force: true));

    final request = await http.getUrl(Uri.http('127.0.0.1:${server.port}'));
    request.headers
      ..set(HttpHeaders.connectionHeader, 'Upgrade')
      ..set(HttpHeaders.upgradeHeader, 'websocket')
      ..set('Sec-WebSocket-Version', '13')
      ..set('Sec-WebSocket-Key', 'dGhlIHNhbXBsZSBub25jZQ==')
      ..set('Sec-WebSocket-Extensions', 'permessage-deflate; a="b');
    request.close().ignore();

    final failure = await event.timeout(const Duration(seconds: 5));
    expect(failure.error, isA<HttpException>());
    expect(failure.stackTrace, isNotNull);

    final peer = client(urlOf(server));
    expect(await peer.join(room: _room, peerId: _peerId(1)), isTrue);
  });

  test('an error of the http server is an event, and it stays up', () async {
    late _FailingServerSocket socket;
    final server = await IOOverrides.runZoned(
      start,
      serverSocketBind: (
        address,
        port, {
        backlog = 0,
        v6Only = false,
        shared = false,
      }) async {
        final bound = await Zone.root
            .run(() => ServerSocket.bind(address as InternetAddress, port));
        return socket = _FailingServerSocket(bound);
      },
    );
    final event = server.serverEvents
        .firstWhere((event) => event.type == ServerEventType.error);

    const error = SocketException('accept failed');
    socket.errors.addError(error, StackTrace.current);

    final failure = await event.timeout(const Duration(seconds: 5));
    expect(failure.error, same(error));
    expect(failure.stackTrace, isNotNull);
    final peer = client(urlOf(server));
    expect(await peer.join(room: _room, peerId: _peerId(1)), isTrue);
  });

  test('listens on every IPv4 interface by default', () async {
    final server = WebSocketSignalingServer(port: 0);
    servers.add(server);
    final started = server.serverEvents.first;

    expect(await server.start(), isTrue);
    expect(server.host, '0.0.0.0');
    expect(server.maxPeers, SignalingProtocol.defaultMaxPeers);
    expect(server.path, isNull);
    expect((await started).message, contains(':${server.port}'));

    final peer = client(urlOf(server));
    expect(await peer.join(room: _room, peerId: _peerId(1)), isTrue);
  });
}
