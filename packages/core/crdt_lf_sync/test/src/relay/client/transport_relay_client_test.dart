// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import '../../utils/scripted_connector.dart';

/// A fully controllable in-memory [Transport] acting as a minimal relay:
/// answers hello/state requests with a welcome, acks pushes and answers
/// pings, recording everything the client sends.
class _FakeRelayTransport implements Transport {
  _FakeRelayTransport({
    required this.documentId,
    this.initialChanges = const [],
    this.compactOnWelcome = false,
    this.answersHello = true,
  });

  final String documentId;
  final List<String> initialChanges;
  final bool compactOnWelcome;

  /// When `false`, the hello gets no welcome.
  final bool answersHello;

  final List<Message> received = [];

  final _incoming = StreamController<List<int>>.broadcast();
  final _codec = JsonMessageCodec<Message>(
    toJson: (m) => m.toJson(),
    fromJson: (json) => RelayMessage.fromJson(json) ?? Message.fromJson(json),
  );

  int _seq = 0;
  bool _closed = false;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  bool get isConnected => !_closed;

  @override
  Future<void> send(List<int> data) async {
    final message = _codec.decode(data);
    if (message == null) return;
    received.add(message);

    if (message is RelayHelloMessage && !answersHello) {
      return;
    }
    if (message is RelayHelloMessage || message is RelayStateRequestMessage) {
      _seq = initialChanges.length;
      push(
        RelayWelcomeMessage(
          documentId: documentId,
          sessionId: 'session-1',
          changes: initialChanges,
          seq: _seq,
          logLength: initialChanges.length,
          compact: compactOnWelcome,
        ),
      );
    } else if (message is RelayPushMessage) {
      _seq += message.changes.length;
      push(
        RelayAckMessage(
          documentId: documentId,
          seq: _seq,
          count: message.changes.length,
          logLength: _seq,
          compact: false,
        ),
      );
    } else if (message is PingMessage) {
      push(
        PongMessage(
          documentId: documentId,
          originalTimestamp: message.timestamp,
          responseTimestamp: message.timestamp,
        ),
      );
    }
  }

  void push(Message message) {
    if (_closed || _incoming.isClosed) return;
    final data = _codec.encode(message);
    if (data != null) _incoming.add(data);
  }

  void pushRaw(List<int> data) {
    if (_closed || _incoming.isClosed) return;
    _incoming.add(data);
  }

  @override
  Future<void> close() async {
    _closed = true;
  }
}

/// Records the client plugin callbacks.
class _RecordingPlugin extends ClientSyncPlugin {
  final List<String> calls = [];

  @override
  String get name => 'recording';

  @override
  MessageCodec<Message> get messageCodec => _NullCodec();

  @override
  void onConnected() => calls.add('connected:${client.sessionId}');

  @override
  void onDisconnected() => calls.add('disconnected');

  @override
  void onMessage(Message message) => calls.add('message:${message.type.value}');

  @override
  void dispose() {}
}

class _NullCodec implements MessageCodec<Message> {
  @override
  List<int>? encode(Message message) => null;

  @override
  Message? decode(List<int> data) => null;
}

void main() {
  group('TransportRelayClient', () {
    const documentId = 'room-1';

    late CRDTDocument document;
    late CRDTFugueTextHandler handler;

    setUp(() {
      document = CRDTDocument(
        peerId: PeerId.generate(),
        documentId: documentId,
      );
      handler = CRDTFugueTextHandler(document, 'content');
    });

    TransportRelayClient buildClient(
      _FakeRelayTransport transport, {
      List<ClientSyncPlugin>? plugins,
    }) {
      final client = TransportRelayClient.test(
        document: document,
        author: document.peerId,
        transportFactory: () => transport,
        plugins: plugins,
      );
      addTearDown(client.dispose);
      return client;
    }

    Future<void> pump() => Future<void>.delayed(Duration.zero);

    /// Blobs of every change of a fresh document containing [text].
    List<String> blobsOfText(String text) {
      final peer = CRDTDocument(peerId: PeerId.generate());
      CRDTFugueTextHandler(peer, 'content').insert(0, text);
      return peer
          .exportChanges()
          .map((change) => base64Encode(change.toBytes()))
          .toList();
    }

    test('refuses a maxFrameSize below the fragment minimum', () {
      expect(
        () => TransportRelayClient.test(
          document: document,
          author: document.peerId,
          transportFactory: () => _FakeRelayTransport(documentId: documentId),
          maxFrameSize: 1023,
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            startsWith('[FrameFragmenter]'),
          ),
        ),
      );
    });

    test('a hello that times out is tried again', () async {
      var attempts = 0;
      final retried = Completer<void>();
      final client = TransportRelayClient.test(
        document: document,
        author: document.peerId,
        handshakeTimeout: const Duration(milliseconds: 50),
        reconnectBaseDelay: const Duration(milliseconds: 10),
        reconnectJitter: Duration.zero,
        transportFactory: () {
          if (++attempts == 2) {
            retried.complete();
          }
          return _FakeRelayTransport(
            documentId: documentId,
            answersHello: false,
          );
        },
      );
      addTearDown(client.dispose);

      expect(await client.connect(), isFalse);
      await retried.future.timeout(const Duration(seconds: 2));
    });

    test('connect joins the room and imports the served state', () async {
      final transport = _FakeRelayTransport(
        documentId: documentId,
        initialChanges: blobsOfText('hello'),
      );
      final client = buildClient(transport);

      final statuses = <ConnectionStatus>[];
      client.connectionStatus.listen(statuses.add);

      expect(await client.connect(), isTrue);
      await pump();

      expect(client.sessionId, 'session-1');
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      expect(statuses, contains(ConnectionStatus.connecting));
      expect(handler.value, 'hello');
      expect(client.lastKnownSeq, transport.initialChanges.length);
    });

    test('plugins connect after the session id is assigned', () async {
      final plugin = _RecordingPlugin();
      final transport = _FakeRelayTransport(documentId: documentId);
      final client = buildClient(transport, plugins: [plugin]);

      await client.connect();

      // Awareness relies on this ordering: `onConnected` publishes the
      // local state keyed by the session id.
      expect(plugin.calls, contains('connected:session-1'));
    });

    test('local edits are pushed and acked', () async {
      final transport = _FakeRelayTransport(documentId: documentId);
      final client = buildClient(transport);
      await client.connect();

      handler.insert(0, 'ab');
      await pump();
      await pump();

      expect(transport.received.whereType<RelayPushMessage>(), isNotEmpty);
      expect(client.pendingChangesCount, 0);
      expect(client.lastKnownSeq, greaterThan(0));
    });

    test('rebroadcast changes of other clients are imported', () async {
      final transport = _FakeRelayTransport(documentId: documentId);
      final client = buildClient(transport);
      await client.connect();

      final remote = blobsOfText('hi');
      transport.push(
        RelayChangesMessage(
          documentId: documentId,
          changes: remote,
          seq: remote.length,
          from: 'session-2',
        ),
      );
      await pump();

      expect(handler.value, 'hi');
    });

    test('a compact welcome answers with a snapshot upload', () async {
      final transport = _FakeRelayTransport(
        documentId: documentId,
        initialChanges: blobsOfText('hello'),
        compactOnWelcome: true,
      );
      final client = buildClient(transport);
      await client.connect();
      await pump();

      final upload =
          transport.received.whereType<RelaySnapshotUploadMessage>().single;
      expect(upload.upToSeq, transport.initialChanges.length);
    });

    test('requestSync asks for the state and merges the reply', () async {
      final transport = _FakeRelayTransport(
        documentId: documentId,
        initialChanges: blobsOfText('hello'),
      );
      final client = buildClient(transport);
      await client.connect();
      await pump();

      await client.requestSync();
      await pump();

      expect(
        transport.received.whereType<RelayStateRequestMessage>(),
        hasLength(1),
      );
      // The second welcome re-imported the same state: no duplication.
      expect(handler.value, 'hello');
    });

    test('messages of other rooms are ignored', () async {
      final transport = _FakeRelayTransport(documentId: documentId);
      final client = buildClient(transport);
      await client.connect();

      final remote = blobsOfText('hi');
      transport.push(
        RelayChangesMessage(
          documentId: 'other-room',
          changes: remote,
          seq: remote.length,
        ),
      );
      await pump();

      expect(handler.value, isEmpty);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
    });

    test('an undecodable frame is dropped without poisoning the stream',
        () async {
      final transport = _FakeRelayTransport(documentId: documentId);
      final client = buildClient(transport);
      await client.connect();

      transport.pushRaw([0, 1, 2, 3]);
      await pump();

      final remote = blobsOfText('hi');
      transport.push(
        RelayChangesMessage(
          documentId: documentId,
          changes: remote,
          seq: remote.length,
        ),
      );
      await pump();

      expect(handler.value, 'hi');
    });

    test('sendChange enqueues while disconnected and pushes after connect',
        () async {
      final transport = _FakeRelayTransport(documentId: documentId);
      final client = buildClient(transport);

      handler.insert(0, 'a');
      await pump();
      expect(client.pendingChangesCount, 1);

      await client.connect();
      await pump();
      await pump();

      expect(transport.received.whereType<RelayPushMessage>(), isNotEmpty);
      expect(client.pendingChangesCount, 0);
    });
  });

  group('TransportRelayClient faults', () {
    const documentId = 'room-1';

    void accept(Message message, ScriptedConnection connection) {
      if (message is RelayHelloMessage) {
        connection.push(
          const RelayWelcomeMessage(
            documentId: documentId,
            sessionId: 'session-1',
            changes: [],
            seq: 0,
            logLength: 0,
            compact: false,
          ),
        );
      }
    }

    ({TransportRelayClient client, List<SyncFault> faults}) build(
      TransportConnector connector, {
      List<ClientSyncPlugin>? plugins,
      MessageCodec<Message>? messageCodec,
    }) {
      final doc = CRDTDocument(documentId: documentId);
      final client = TransportRelayClient(
        connector: connector,
        document: doc,
        author: doc.peerId,
        plugins: plugins,
        messageCodec: messageCodec,
        reconnectBaseDelay: const Duration(milliseconds: 1),
        reconnectJitter: Duration.zero,
      );
      final faults = <SyncFault>[];
      client.faults.listen(faults.add);
      return (client: client, faults: faults);
    }

    void run(void Function(FakeAsync async) body) {
      final zoneErrors = <Object>[];
      runZonedGuarded(
        () => fakeAsync(body),
        (error, _) => zoneErrors.add(error),
      );
      expect(zoneErrors, isEmpty);
    }

    test('a refused hello is one fault, whatever follows it', () {
      run((async) {
        final connector = ScriptedConnector((message, connection) {
          if (message is RelayHelloMessage) {
            connection.push(
              const ErrorMessage(
                documentId: documentId,
                code: Protocol.errorDocumentNotFound,
                message: 'no such room',
              ),
            );
          }
        });
        final (:client, :faults) = build(connector);
        unawaited(client.connect());

        async.elapse(Protocol.handshakeTimeout);

        expect(faults.single.kind, SyncFaultKind.refusal);
        expect(faults.single.error, isA<ErrorMessage>());
        client.dispose();
        async.flushTimers();
      });
    });

    test('each connection that is lost is one fault', () async {
      final connector = ScriptedConnector(accept);
      final (:client, :faults) = build(connector);
      addTearDown(client.dispose);
      expect(await client.connect(), isTrue);

      for (var losses = 1; losses <= 2; losses++) {
        final connected = client.connectionStatus
            .firstWhere((status) => status == ConnectionStatus.connected)
            .timeout(const Duration(seconds: 5));
        await connector.opened.last.peerCloses();
        await connected;

        expect(faults, hasLength(losses));
        expect(faults.last.kind, SyncFaultKind.connection);
        expect(faults.last.error, isA<TransportClosedException>());
      }
    });

    for (final disconnects in [false, true]) {
      test(
          'a plugin that throws in onDisconnected is one fault, then the '
          'stream ends, on a dispose '
          '${disconnects ? 'during' : 'without'} a disconnect', () async {
        final plugin = ThrowingPlugin(onlyOnDisconnected: true);
        final (:client, :faults) =
            build(ScriptedConnector(accept), plugins: [plugin]);
        final ended = client.faults.drain<void>();
        expect(await client.connect(), isTrue);
        expect(faults, isEmpty);

        if (disconnects) {
          unawaited(client.disconnect());
        }
        client.dispose();
        await ended.timeout(const Duration(seconds: 5));

        expect(faults.single.kind, SyncFaultKind.plugin);
        expect(faults.single.error, same(plugin.error));
      });
    }

    test('a plugin that throws is a fault, the client and the others go on',
        () async {
      final plugin = ThrowingPlugin();
      final other = _RecordingPlugin();
      final (:client, :faults) =
          build(ScriptedConnector(accept), plugins: [plugin, other]);

      expect(await client.connect(), isTrue);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      await client.disconnect();
      client.dispose();
      await Future<void>.delayed(Duration.zero);

      expect(other.calls, hasLength(3));
      expect(faults, hasLength(4));
      for (final fault in faults) {
        expect(fault.kind, SyncFaultKind.plugin);
        expect(fault.error, same(plugin.error));
      }
    });

    test('a pong it cannot send is one fault', () {
      run((async) {
        final cause = StateError('codec');
        final connector = ScriptedConnector(accept);
        final (:client, :faults) = build(
          connector,
          messageCodec: JsonMessageCodec<Message>(
            toJson: (message) =>
                message is PongMessage ? throw cause : message.toJson(),
            fromJson: (json) =>
                RelayMessage.fromJson(json) ?? Message.fromJson(json),
          ),
        );
        unawaited(client.connect());
        async.flushMicrotasks();

        connector.opened.single
            .push(Message.ping(documentId: documentId, timestamp: 0));
        async.flushMicrotasks();

        expect(faults.single.kind, SyncFaultKind.data);
        expect(faults.single.error, same(cause));
        client.dispose();
        async.flushTimers();
      });
    });
  });
}
