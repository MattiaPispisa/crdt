// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:test/test.dart';

/// A fully controllable in-memory [Transport] for exercising the client's
/// ping/pong liveness logic without real sockets or a real server.
///
/// It always answers the handshake so the client can connect. Whether it
/// answers pings with pongs is toggled by [respondToPings], which lets a test
/// simulate a healthy connection or a half-open (silent) one.
class _FakeTransport implements Transport {
  _FakeTransport({
    required this.documentId,
    required this.respondToPings,
    this.refuseWith,
  });

  final String documentId;
  final bool respondToPings;

  /// When set, the handshake is answered with an [ErrorMessage] carrying this
  /// code instead of a [HandshakeResponseMessage], the way a server refuses a
  /// build it cannot serve. The transport then fails, as a closed socket does.
  final String? refuseWith;

  final _incoming = StreamController<List<int>>.broadcast();
  final _codec = JsonMessageCodec<Message>(
    toJson: (m) => m.toJson(),
    fromJson: (json) => CentralMessage.fromJson(json) ?? Message.fromJson(json),
  );

  bool _closed = false;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  bool get isConnected => !_closed;

  @override
  Future<void> send(List<int> data) async {
    final message = _codec.decode(data);
    if (message == null) return;

    if (message.type == CentralMessageType.handshakeRequest) {
      final code = refuseWith;
      if (code != null) {
        _push(
          Message.error(
            documentId: documentId,
            code: code,
            message: 'refused by the test server',
          ),
        );
        _fail();
        return;
      }
      _push(
        HandshakeResponseMessage(
          documentId: documentId,
          sessionId: 'session-1',
          versionVector: VersionVector({}),
          changes: const [],
        ),
      );
    } else if (message.type == MessageType.ping && respondToPings) {
      final ping = message as PingMessage;
      _push(
        PongMessage(
          documentId: documentId,
          originalTimestamp: ping.timestamp,
          responseTimestamp: ping.timestamp,
        ),
      );
    }
  }

  /// Fails the incoming stream, the way a socket dropped by the server does.
  void _fail() {
    if (_closed || _incoming.isClosed) return;
    _incoming.addError(StateError('connection closed by the server'));
  }

  /// Pushes [message] to the client the way the server would.
  void deliver(Message message) => _push(message);

  /// Pushes [data] to the client as it is.
  void deliverData(List<int> data) {
    if (_closed || _incoming.isClosed) return;
    _incoming.add(data);
  }

  void _push(Message message) {
    final data = _codec.encode(message);
    if (data != null) deliverData(data);
  }

  @override
  Future<void> close() async {
    _closed = true;
    if (!_incoming.isClosed) {
      unawaited(_incoming.close());
    }
  }
}

/// A [_FakeTransport] whose sends, once [gate] is set, wait on it.
class _GatedTransport extends _FakeTransport {
  _GatedTransport({required super.documentId}) : super(respondToPings: false);

  Completer<void>? gate;
  final List<Message> sent = [];

  @override
  Future<void> send(List<int> data) async {
    sent.add(_codec.decode(data)!);
    await super.send(data);
    await gate?.future;
  }

  /// Fails the incoming stream, like a broken socket.
  void fail() => _fail();
}

void main() {
  group('TransportCentralClient ping/pong liveness', () {
    const documentId = 'doc';
    // Short, injected durations keep the test fast and deterministic.
    //
    // pingTimeout is deliberately wide relative to pingInterval: the liveness
    // check trips only when the gap between two processed pongs exceeds it.
    // Under dart2js in a headless browser the event loop is coarse and bursty,
    // so a tight timeout produced intermittent false reconnects. The margin
    // keeps the healthy test robust while staying fast.
    const pingInterval = Duration(milliseconds: 50);
    const pingTimeout = Duration(milliseconds: 500);

    TransportCentralClient buildClient({required bool respondToPings}) {
      final doc = CRDTDocument(
        peerId: PeerId.generate(),
        documentId: documentId,
      );
      return TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        pingInterval: pingInterval,
        pingTimeout: pingTimeout,
        transportFactory: () => _FakeTransport(
          documentId: documentId,
          respondToPings: respondToPings,
        ),
      );
    }

    test('stays connected while the server answers pings with pongs', () async {
      final client = buildClient(respondToPings: true);
      addTearDown(client.dispose);

      final statuses = <ConnectionStatus>[];
      final sub = client.connectionStatus.listen(statuses.add);

      final connected = await client.connect();
      expect(connected, isTrue);

      // Beyond pingTimeout: several ping/pong round-trips happen, so staying
      // connected proves fresh pongs sustain it (not just the seeded stamp).
      await Future<void>.delayed(pingTimeout * 2);

      expect(client.connectionStatusValue, ConnectionStatus.connected);
      expect(
        statuses,
        isNot(contains(ConnectionStatus.reconnecting)),
        reason: 'a healthy connection must never trigger a reconnect',
      );
      expect(statuses, isNot(contains(ConnectionStatus.error)));

      await sub.cancel();
    });

    test('detects a half-open connection and reconnects when pongs stop',
        () async {
      final client = buildClient(respondToPings: false);
      addTearDown(client.dispose);

      final connected = await client.connect();
      expect(connected, isTrue);
      expect(client.connectionStatusValue, ConnectionStatus.connected);

      // Regression: with no pong tracking the client stayed "connected"
      // forever on a dead link. It must now detect the timeout and reconnect.
      await client.connectionStatus
          .firstWhere((s) => s == ConnectionStatus.reconnecting)
          .timeout(const Duration(seconds: 2));
    });

    test('an incoming fragment counts as a sign of life', () async {
      final transport = _FakeTransport(
        documentId: documentId,
        respondToPings: false,
      );
      final doc = CRDTDocument(documentId: documentId);
      final client = TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        pingInterval: pingInterval,
        pingTimeout: pingTimeout,
        transportFactory: () => transport,
      );
      addTearDown(client.dispose);

      final statuses = <ConnectionStatus>[];
      final sub = client.connectionStatus.listen(statuses.add);
      expect(await client.connect(), isTrue);

      // One message that never ends, a fragment every ping interval, and no
      // pong at all: past pingTimeout the client must still trust the link.
      final fragments = FrameFragmenter(maxFrameSize: 1024)
          .split(List.filled(100 * 1024, 0))
          .toList();
      for (var i = 0; i < (pingTimeout * 2).inMilliseconds ~/ 50; i++) {
        transport.deliverData(fragments[i]);
        await Future<void>.delayed(pingInterval);
      }

      expect(client.connectionStatusValue, ConnectionStatus.connected);
      expect(statuses, isNot(contains(ConnectionStatus.reconnecting)));
      await sub.cancel();
    });

    test('any incoming message counts as a sign of life', () async {
      final transport = _FakeTransport(
        documentId: documentId,
        respondToPings: false,
      );
      final doc = CRDTDocument(documentId: documentId);
      final client = TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        pingInterval: pingInterval,
        pingTimeout: pingTimeout,
        transportFactory: () => transport,
      );
      addTearDown(client.dispose);

      final statuses = <ConnectionStatus>[];
      final sub = client.connectionStatus.listen(statuses.add);
      expect(await client.connect(), isTrue);

      // The server never answers a ping, and keeps sending something else.
      for (var i = 0; i < (pingTimeout * 2).inMilliseconds ~/ 50; i++) {
        transport.deliver(
          Message.ping(documentId: documentId, timestamp: i),
        );
        await Future<void>.delayed(pingInterval);
      }

      expect(client.connectionStatusValue, ConnectionStatus.connected);
      expect(statuses, isNot(contains(ConnectionStatus.reconnecting)));
      await sub.cancel();
    });

    test('a large upload delays the pong timeout, up to ten timeouts',
        () async {
      const timeout = Duration(milliseconds: 100);
      final doc = CRDTDocument(documentId: documentId);
      final client = TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        pingInterval: const Duration(milliseconds: 20),
        pingTimeout: timeout,
        transportFactory: () => _FakeTransport(
          documentId: documentId,
          respondToPings: false,
        ),
      );
      addTearDown(client.dispose);
      expect(await client.connect(), isTrue);

      // At the slowest rate it is given time for, this would take seconds.
      final watch = Stopwatch()..start();
      await client.sendMessage(
        Message.error(documentId: documentId, code: 'x', message: 'x' * 200000),
      );
      await client.connectionStatus
          .firstWhere((s) => s == ConnectionStatus.reconnecting)
          .timeout(const Duration(seconds: 5));

      expect(watch.elapsed, greaterThan(timeout * 3));
      expect(watch.elapsed, lessThan(timeout * 30));
    });

    test('the time given to an upload ends with its connection', () async {
      const timeout = Duration(milliseconds: 200);
      final transports = <_FakeTransport>[];
      final doc = CRDTDocument(documentId: documentId);
      final client = TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        pingInterval: const Duration(milliseconds: 20),
        pingTimeout: timeout,
        transportFactory: () {
          final transport = _FakeTransport(
            documentId: documentId,
            respondToPings: false,
          );
          transports.add(transport);
          return transport;
        },
      );
      addTearDown(client.dispose);
      expect(await client.connect(), isTrue);

      // Far longer than the test: the first connection gets ten timeouts.
      await client.sendMessage(
        Message.error(
          documentId: documentId,
          code: 'x',
          message: 'x' * 1000000,
        ),
      );
      transports.single._fail();
      await client.connectionStatus
          .firstWhere((s) => s == ConnectionStatus.connected)
          .timeout(const Duration(seconds: 5));
      expect(transports, hasLength(2));

      final watch = Stopwatch()..start();
      await client.connectionStatus
          .firstWhere((s) => s == ConnectionStatus.reconnecting)
          .timeout(const Duration(seconds: 5));

      expect(watch.elapsed, lessThan(timeout * 5));
    });

    test('disconnect stops the ping timer (no reconnect afterwards)', () async {
      final client = buildClient(respondToPings: false);
      addTearDown(client.dispose);

      await client.connect();
      await client.disconnect();
      expect(client.connectionStatusValue, ConnectionStatus.disconnected);

      final statuses = <ConnectionStatus>[];
      final sub = client.connectionStatus.listen(statuses.add);

      // Past a full ping-timeout window: a cancelled timer must not fire
      // liveness checks or flip the client into reconnecting.
      await Future<void>.delayed(pingTimeout);

      expect(client.connectionStatusValue, ConnectionStatus.disconnected);
      expect(statuses, isNot(contains(ConnectionStatus.reconnecting)));

      await sub.cancel();
    });
  });

  group('TransportCentralClient transport error', () {
    test('messages queued on a broken transport never reach the next one',
        () async {
      const documentId = 'doc';
      final transports = <_GatedTransport>[];
      final doc = CRDTDocument(documentId: documentId);
      final client = TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        transportFactory: () {
          final transport = _GatedTransport(documentId: documentId);
          transports.add(transport);
          return transport;
        },
      );
      addTearDown(client.dispose);
      expect(await client.connect(), isTrue);

      final broken = transports.single..gate = Completer<void>();
      for (var timestamp = 1; timestamp <= 3; timestamp++) {
        unawaited(
          client
              .sendMessage(
                Message.ping(documentId: documentId, timestamp: timestamp),
              )
              .then<void>((_) {}, onError: (_) {}),
        );
      }
      await Future<void>.delayed(Duration.zero);

      broken.fail();
      await client.connectionStatus
          .firstWhere((s) => s == ConnectionStatus.connected)
          .timeout(const Duration(seconds: 5));
      broken.gate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(transports, hasLength(2));
      expect(
        transports.last.sent.whereType<PingMessage>(),
        isEmpty,
        reason: 'the pings queued on the broken transport stay there',
      );
    });
  });

  group('TransportCentralClient first connect', () {
    const documentId = 'doc';

    TransportCentralClient buildClient(Transport Function() transportFactory) {
      final doc = CRDTDocument(
        peerId: PeerId.generate(),
        documentId: documentId,
      );
      final client = TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        transportFactory: transportFactory,
      );
      addTearDown(client.dispose);
      return client;
    }

    test('retries a first connect that fails, until the server is reachable',
        () async {
      var attempts = 0;
      final client = buildClient(() {
        attempts++;
        // The server is down for the first attempt: the app was opened
        // offline.
        if (attempts < 2) {
          throw Exception('connection refused');
        }
        return _FakeTransport(documentId: documentId, respondToPings: true);
      });

      expect(await client.connect(), isFalse);
      await client.connectionStatus
          .firstWhere((s) => s == ConnectionStatus.connected)
          .timeout(CentralProtocol.reconnectInterval * 3);

      expect(attempts, 2);
    });

    test('disconnect stops the retries of a first connect that fails',
        () async {
      var attempts = 0;
      final client = buildClient(() {
        attempts++;
        throw Exception('connection refused');
      });

      expect(await client.connect(), isFalse);
      await client.disconnect();
      await Future<void>.delayed(
        CentralProtocol.reconnectInterval + const Duration(milliseconds: 200),
      );

      expect(attempts, 1);
      expect(client.connectionStatusValue, ConnectionStatus.disconnected);
    });

    test('disconnect cancels a connect that has not opened its transport',
        () async {
      var attempts = 0;
      final client = buildClient(() {
        attempts++;
        return _FakeTransport(documentId: documentId, respondToPings: true);
      });

      final connecting = client.connect();
      await client.disconnect();

      expect(await connecting, isFalse);
      expect(attempts, 0);
      expect(client.connectionStatusValue, ConnectionStatus.disconnected);
    });
  });

  group('TransportCentralClient refused build', () {
    const documentId = 'doc';
    const pingInterval = Duration(milliseconds: 50);
    const pingTimeout = Duration(milliseconds: 500);

    test('a refused build stops for good and never reconnects', () async {
      final doc = CRDTDocument(
        peerId: PeerId.generate(),
        documentId: documentId,
      );
      final client = TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        pingInterval: pingInterval,
        pingTimeout: pingTimeout,
        transportFactory: () => _FakeTransport(
          documentId: documentId,
          respondToPings: false,
          refuseWith: Protocol.errorUnsupportedClient,
        ),
      );
      addTearDown(client.dispose);

      final statuses = <ConnectionStatus>[];
      final sub = client.connectionStatus.listen(statuses.add);

      expect(await client.connect(), isFalse);

      expect(client.connectionStatusValue, ConnectionStatus.unsupported);
      expect(client.isUnsupported, isTrue);
      expect(
        client.incompatibility!.code,
        Protocol.errorUnsupportedClient,
      );
      expect(client.incompatibility!.isMissingOperationKinds, isTrue);

      // The transport failed right after the refusal. A plain error would
      // schedule a reconnect here; a refusal must not, because retrying can
      // never change the answer.
      await Future<void>.delayed(pingTimeout);

      expect(client.connectionStatusValue, ConnectionStatus.unsupported);
      expect(statuses, isNot(contains(ConnectionStatus.reconnecting)));
      // The terminal status is sticky: the teardown does not downgrade it.
      expect(statuses.last, ConnectionStatus.unsupported);

      // And connecting again gives up at once, without touching the socket.
      expect(await client.connect(), isFalse);
      expect(client.connectionStatusValue, ConnectionStatus.unsupported);

      await sub.cancel();
    });
  });

  group('TransportCentralClient fault reporting', () {
    const documentId = 'doc';

    test('a change it cannot apply is reported, not thrown into the zone',
        () async {
      // The regression: applying runs inside the socket's read callback, so a
      // throw there reaches no `catch` and no `onError` — it lands in the zone,
      // which on Flutter is a crash. It has to arrive as a fault instead.
      final zoneErrors = <Object>[];
      final faults = <SyncFault>[];

      await runZonedGuarded(
        () async {
          final doc = CRDTDocument(
            peerId: PeerId.generate(),
            documentId: documentId,
          );
          late _FakeTransport transport;
          final client = TransportCentralClient.test(
            document: doc,
            author: doc.peerId,
            transportFactory: () => transport = _FakeTransport(
              documentId: documentId,
              respondToPings: false,
            ),
          );
          addTearDown(client.dispose);

          final sub = client.faults.listen(faults.add);
          addTearDown(sub.cancel);

          await client.connect();

          // A change arrives after the document is gone: a real race between a
          // late frame and a teardown.
          final author = CRDTDocument(peerId: PeerId.generate());
          CRDTListHandler<String>(
            author,
            'list',
            handlerType: 'CRDTListHandler<String>',
          ).insert(0, 'x');
          final change = author.exportChanges().single;
          doc.dispose();

          transport.deliver(
            ChangeMessage(change: change, documentId: documentId),
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));
        },
        (error, stack) => zoneErrors.add(error),
      );

      expect(zoneErrors, isEmpty);
      expect(faults, hasLength(1));
      expect(faults.single.error, isA<DocumentDisposedException>());
    });
  });
}
