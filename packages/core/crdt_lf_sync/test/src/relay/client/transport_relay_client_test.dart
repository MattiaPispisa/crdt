// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:fake_async/fake_async.dart';
import 'package:mocktail/mocktail.dart' show Fake;
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/null_codec.dart';
import '../../utils/original_fault.dart';
import '../../utils/scripted_connector.dart';

RelayWelcomeMessage _welcome(
  String documentId, {
  List<String> changes = const [],
}) =>
    RelayWelcomeMessage(
      documentId: documentId,
      sessionId: 'session-1',
      changes: changes,
      seq: changes.length,
      logLength: changes.length,
      compact: false,
    );

/// Blobs of every change of a fresh document containing [text].
List<String> blobsOfText(String text) {
  final peer = CRDTDocument(peerId: PeerId.generate());
  CRDTFugueTextHandler(peer, 'content').insert(0, text);
  return peer
      .exportChanges()
      .map((change) => base64Encode(change.toBytes()))
      .toList();
}

/// A minimal relay: answers hello and state requests with a welcome, acks
/// pushes and answers pings.
ScriptedConnector _relay(
  String documentId, {
  List<String> initialChanges = const [],
}) {
  var seq = 0;
  return ScriptedConnector((message, connection) {
    if (message is RelayHelloMessage || message is RelayStateRequestMessage) {
      seq = initialChanges.length;
      connection.push(
        _welcome(documentId, changes: initialChanges),
      );
    } else if (message is RelayPushMessage) {
      seq += message.changes.length;
      connection.push(
        RelayAckMessage(
          documentId: documentId,
          seq: seq,
          count: message.changes.length,
          logLength: seq,
          compact: false,
        ),
      );
    } else if (message is PingMessage) {
      connection.push(
        PongMessage(
          documentId: documentId,
          originalTimestamp: message.timestamp,
          responseTimestamp: message.timestamp,
        ),
      );
    }
  });
}

/// An ack that throws when its count is read.
class _FakeAckMessage extends Fake implements RelayAckMessage {
  _FakeAckMessage(this.documentId);

  @override
  final String documentId;

  @override
  MessageTypeValue get type => RelayMessageType.relayAck;
}

/// Records the client plugin callbacks.
class _RecordingPlugin extends ClientSyncPlugin {
  final List<String> calls = [];

  @override
  String get name => 'recording';

  @override
  MessageCodec<Message> get messageCodec => const NullCodec();

  @override
  void onConnected() => calls.add('connected:${client.sessionId}');

  @override
  void onDisconnected() => calls.add('disconnected');

  @override
  void onMessage(Message message) => calls.add('message:${message.type.value}');

  @override
  void dispose() {}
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
      TransportConnector connector, {
      List<ClientSyncPlugin>? plugins,
    }) {
      final client = TransportRelayClient(
        document: document,
        author: document.peerId,
        connector: connector,
        plugins: plugins,
      );
      addTearDown(client.dispose);
      return client;
    }

    test('refuses a maxFrameSize below the fragment minimum', () {
      expect(
        () => TransportRelayClient(
          document: document,
          author: document.peerId,
          connector: _relay(documentId),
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

    test('each connect opens a new transport of the factory', () async {
      final connector = _relay(documentId);
      var built = 0;
      final client = TransportRelayClient.test(
        document: document,
        author: document.peerId,
        transportFactory: () {
          built++;
          return Transport.create(connector);
        },
      );
      addTearDown(client.dispose);

      expect(await client.connect(), isTrue);
      await client.disconnect();
      expect(await client.connect(), isTrue);

      expect(built, 2);
      expect(connector.opened, hasLength(2));
    });

    test('a hello that times out is tried again', () {
      return fakeTime((time) async {
        const handshakeTimeout = Duration(milliseconds: 50);
        const reconnectDelay = Duration(milliseconds: 10);
        final connector = ScriptedConnector((_, __) {});
        final client = time.run(
          () => TransportRelayClient(
            document: document,
            author: document.peerId,
            handshakeTimeout: handshakeTimeout,
            reconnectBaseDelay: reconnectDelay,
            reconnectJitter: Duration.zero,
            connector: connector,
          ),
        );

        time.run(() => unawaited(client.connect()));
        await time.elapse(handshakeTimeout);
        expect(connector.opened, hasLength(1));
        expect(client.connectionStatusValue, ConnectionStatus.reconnecting);

        await time.elapse(reconnectDelay);
        expect(connector.opened, hasLength(2));
        time.run(client.dispose);
      });
    });

    test('connect joins the room and imports the served state', () async {
      final initialChanges = blobsOfText('hello');
      final connector = _relay(
        documentId,
        initialChanges: initialChanges,
      );
      final client = buildClient(connector);

      final statuses = <ConnectionStatus>[];
      client.connectionStatus.listen(statuses.add);

      expect(await client.connect(), isTrue);
      await pumpEventQueue();

      expect(client.sessionId, 'session-1');
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      expect(statuses, contains(ConnectionStatus.connecting));
      expect(handler.value, 'hello');
      expect(client.lastKnownSeq, initialChanges.length);
    });

    test('plugins connect after the session id is assigned', () async {
      final plugin = _RecordingPlugin();
      final connector = _relay(documentId);
      final client = buildClient(connector, plugins: [plugin]);

      await client.connect();

      // Awareness relies on this ordering: `onConnected` publishes the
      // local state keyed by the session id.
      expect(plugin.calls, contains('connected:session-1'));
    });

    test('local edits are pushed and acked', () async {
      final connector = _relay(documentId);
      final client = buildClient(connector);
      await client.connect();

      handler.insert(0, 'ab');
      await pumpEventQueue();

      expect(
        connector.lastOpened.sentMessages.whereType<RelayPushMessage>(),
        isNotEmpty,
      );
      expect(client.pendingChangesCount, 0);
      expect(client.lastKnownSeq, greaterThan(0));
    });

    test('rebroadcast changes of other clients are imported', () async {
      final connector = _relay(documentId);
      final client = buildClient(connector);
      await client.connect();

      final remote = blobsOfText('hi');
      connector.lastOpened.push(
        RelayChangesMessage(
          documentId: documentId,
          changes: remote,
          seq: remote.length,
          from: 'session-2',
        ),
      );
      await pumpEventQueue();

      expect(handler.value, 'hi');
    });

    test('requestSync asks for the state and merges the reply', () async {
      final initialChanges = blobsOfText('hello');
      final connector = _relay(
        documentId,
        initialChanges: initialChanges,
      );
      final client = buildClient(connector);
      await client.connect();
      await pumpEventQueue();

      await client.requestSync();
      await pumpEventQueue();

      expect(
        connector.lastOpened.sentMessages.whereType<RelayStateRequestMessage>(),
        hasLength(1),
      );
      // The second welcome re-imported the same state: no duplication.
      expect(handler.value, 'hello');
    });

    test('messages of other rooms are ignored', () async {
      final connector = _relay(documentId);
      final client = buildClient(connector);
      await client.connect();

      final remote = blobsOfText('hi');
      connector.lastOpened.push(
        RelayChangesMessage(
          documentId: 'other-room',
          changes: remote,
          seq: remote.length,
        ),
      );
      await pumpEventQueue();

      expect(handler.value, isEmpty);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
    });

    test('an undecodable frame is dropped without poisoning the stream',
        () async {
      final connector = _relay(documentId);
      final client = buildClient(connector);
      await client.connect();

      connector.lastOpened.receive([0, 1, 2, 3]);
      await pumpEventQueue();
      expect(client.lastFault!.kind, SyncFaultKind.data);

      final remote = blobsOfText('hi');
      connector.lastOpened.push(
        RelayChangesMessage(
          documentId: documentId,
          changes: remote,
          seq: remote.length,
        ),
      );
      await pumpEventQueue();

      expect(handler.value, 'hi');
    });

    test('sendChange enqueues while disconnected and pushes after connect',
        () async {
      final connector = _relay(documentId);
      final client = buildClient(connector);
      // The document does not hold it, so the welcome alone never pushes it.
      final blob = blobsOfText('a').single;

      await client.sendChange(Change.fromBytes(base64Decode(blob)));
      expect(client.pendingChangesCount, 1);

      await client.connect();
      await pumpEventQueue();

      expect(
        connector.lastOpened.sentMessages
            .whereType<RelayPushMessage>()
            .single
            .changes,
        [blob],
      );
      expect(client.pendingChangesCount, 0);
    });
  });

  group('TransportRelayClient reconnect', () {
    const documentId = 'room-1';

    Future<void> withClient(
      Future<void> Function(
        TransportRelayClient client,
        ScriptedConnector connector,
        FakeTime time,
      ) body, {
      int? maxReconnectAttempts,
    }) =>
        fakeTime((time) async {
          final connector = _relay(documentId);
          final client = time.run(() {
            final document = CRDTDocument(documentId: documentId);
            return TransportRelayClient(
              document: document,
              author: document.peerId,
              connector: connector,
              maxReconnectAttempts: maxReconnectAttempts,
              reconnectBaseDelay: const Duration(seconds: 1),
              reconnectMaxDelay: const Duration(seconds: 4),
              reconnectJitter: Duration.zero,
            );
          });
          expect(await time.complete(client.connect), isTrue);
          await body(client, connector, time);
          time.run(client.dispose);
        });

    test('retries without a limit, with backoff', () {
      return withClient((client, connector, time) async {
        final lostAt = time.async.elapsed;
        final dialedAt = <int>[];
        connector
          ..onDial = () async {
            dialedAt.add((time.async.elapsed - lostAt).inSeconds);
            if (dialedAt.length < 12) {
              throw StateError('unreachable');
            }
          }
          ..lastOpened.receiveError(StateError('broken'));

        await time.elapse(const Duration(minutes: 1));

        expect(dialedAt, [1, 3, 7, 11, 15, 19, 23, 27, 31, 35, 39, 43]);
        expect(client.connectionStatusValue, ConnectionStatus.connected);
      });
    });

    test('stops after maxReconnectAttempts, in the error state', () {
      return withClient(maxReconnectAttempts: 2,
          (client, connector, time) async {
        var dials = 0;
        connector
          ..onDial = () {
            dials++;
            return Future.error(StateError('unreachable'));
          }
          ..lastOpened.receiveError(StateError('broken'));

        await time.elapse(const Duration(minutes: 1));

        expect(dials, 2);
        expect(client.connectionStatusValue, ConnectionStatus.error);
      });
    });
  });

  group('TransportRelayClient served state', () {
    const documentId = 'room-1';

    final good = _welcome(documentId);
    final unreadable =
        _welcome(documentId, changes: ['bm90IGEgY2hhbmdl']); // "not a change"

    /// Connects to a relay that answers the nth hello with the nth of
    /// [welcomes].
    Future<void> withClient(
      List<RelayWelcomeMessage> welcomes,
      Future<void> Function(
        TransportRelayClient client,
        ScriptedConnector connector,
        FakeTime time,
        List<SyncFault> faults,
      ) body,
    ) =>
        fakeTime((time) async {
          var hellos = 0;
          final connector = ScriptedConnector((message, connection) {
            if (message is RelayHelloMessage) {
              connection.push(welcomes[hellos++]);
            } else if (message is PingMessage) {
              connection.push(
                Message.pong(
                  documentId: documentId,
                  originalTimestamp: message.timestamp,
                  responseTimestamp: message.timestamp,
                ),
              );
            }
          });
          final faults = <SyncFault>[];
          final client = time.run(() {
            final document = CRDTDocument(documentId: documentId);
            return TransportRelayClient(
              document: document,
              author: document.peerId,
              connector: connector,
              reconnectJitter: Duration.zero,
            )..faults.listen(faults.add);
          });
          expect(await time.complete(client.connect), isTrue);
          await body(client, connector, time, faults);
          time.run(client.dispose);
        });

    void edit(TransportRelayClient client) =>
        CRDTFugueTextHandler(client.document, 'content').insert(0, 'a');

    Iterable<RelayPushMessage> pushes(ScriptedConnector connector) =>
        connector.lastOpened.sentMessages.whereType<RelayPushMessage>();

    test('one it cannot import on connect leaves the error status', () {
      return withClient([unreadable], (client, connector, time, faults) async {
        time.run(() => edit(client));
        await time.elapse(Protocol.pingInterval * 2.5);

        expect(
          connector.lastOpened.sentMessages.whereType<PingMessage>(),
          hasLength(2),
        );
        expect(client.connectionStatusValue, ConnectionStatus.error);
        expect(faults.single.kind, SyncFaultKind.data);
        expect(connector.opened, hasLength(1));
        expect(pushes(connector), isEmpty);
        expect(client.pendingChangesCount, 1);
      });
    });

    test('one it cannot import on a reconnect does not start a loop', () {
      return withClient([good, unreadable, unreadable, unreadable],
          (client, connector, time, faults) async {
        connector.lastOpened.receiveError(StateError('broken'));

        await time.elapse(RelayProtocol.reconnectMaxDelay * 3);

        expect(connector.opened, hasLength(2));
        expect(client.connectionStatusValue, ConnectionStatus.error);
        expect(
          faults.map((fault) => fault.kind),
          [SyncFaultKind.connection, SyncFaultKind.data],
        );
      });
    });

    test('a welcome it can import brings back connected, and the pushes', () {
      return withClient([unreadable], (client, connector, time, faults) async {
        time.run(() => edit(client));

        connector.lastOpened.push(unreadable);
        await time.elapse(Protocol.pingInterval * 1.5);
        expect(faults, hasLength(2));
        expect(client.connectionStatusValue, ConnectionStatus.error);

        connector.lastOpened.push(good);
        await time.flush();
        expect(client.connectionStatusValue, ConnectionStatus.connected);
        expect(pushes(connector), hasLength(1));
      });
    });

    test('a new connection brings back connected', () {
      return withClient([unreadable, good],
          (client, connector, time, faults) async {
        expect(client.connectionStatusValue, ConnectionStatus.error);
        final statuses = <ConnectionStatus>[];
        time.run(() => client.connectionStatus.listen(statuses.add));

        expect(await time.complete(client.connect), isTrue);

        expect(connector.opened, hasLength(2));
        expect(
          statuses,
          [ConnectionStatus.reconnecting, ConnectionStatus.connected],
        );
      });
    });

    test('a welcome of a lost connection does not bring back connected', () {
      return withClient([unreadable, unreadable],
          (client, connector, time, faults) async {
        time.run(() => edit(client));
        final lost = connector.lastOpened
          ..gate = Completer<void>()
          ..push(good);
        await time.flush();
        expect(pushes(connector), hasLength(1));
        lost.receiveError(StateError('broken'));
        await time.elapse(RelayProtocol.reconnectBaseDelay);
        expect(connector.opened, hasLength(2));

        lost.gate!.complete();
        await time.flush();

        expect(client.connectionStatusValue, ConnectionStatus.error);
      });
    });

    test('a connection lost while it answers a welcome is not connected', () {
      return withClient([unreadable, good],
          (client, connector, time, faults) async {
        time.run(() => edit(client));
        connector.lastOpened
          ..sendFault = OriginalFault()
          ..push(good);
        await time.flush();
        expect(client.connectionStatusValue, ConnectionStatus.reconnecting);

        await time.elapse(RelayProtocol.reconnectBaseDelay);

        expect(connector.opened, hasLength(2));
        expect(client.connectionStatusValue, ConnectionStatus.connected);
        expect(pushes(connector), hasLength(1));
      });
    });

    test('one it cannot import as the connection is lost still reconnects',
        () async {
      // The loss comes before, during and after the import.
      for (var turns = 0; turns < 6; turns++) {
        await withClient([good], (client, connector, time, faults) async {
          time.run(() {
            connector.lastOpened.push(unreadable);
            unawaited(loseAfter(turns, connector.lastOpened));
          });
          await time.flush();

          expect(faults, hasLength(2));
          expect(
            client.connectionStatusValue,
            ConnectionStatus.reconnecting,
            reason: 'lost after $turns turns',
          );
        });
      }
    });

    test('what arrives as the connection is lost does not count on the next',
        () async {
      // Each comes before, during and after the failed send.
      for (final last in [
        _welcome(documentId, changes: blobsOfText('a')),
        RelayChangesMessage(
          documentId: documentId,
          changes: blobsOfText('a'),
          seq: 1,
        ),
      ]) {
        for (var turns = 0; turns < 8; turns++) {
          await withClient([good, good],
              (client, connector, time, faults) async {
            time.run(() {
              final old = connector.lastOpened..sendFault = OriginalFault();
              edit(client);
              unawaited(() async {
                for (var i = 0; i < turns; i++) {
                  await Future<void>.microtask(() {});
                }
                old.push(last);
              }());
            });
            await time.elapse(RelayProtocol.reconnectBaseDelay);

            expect(connector.opened, hasLength(2));
            expect(
              client.lastKnownSeq,
              0,
              reason: '${last.type} $turns turns after the send',
            );
          });
        }
      }
    });

    test('the next ping clears the error status of a later one', () {
      return withClient([good], (client, connector, time, faults) async {
        connector.lastOpened.push(unreadable);
        await time.flush();
        expect(faults.single.kind, SyncFaultKind.data);
        expect(client.connectionStatusValue, ConnectionStatus.error);

        await time.elapse(Protocol.pingInterval);

        expect(client.connectionStatusValue, ConnectionStatus.connected);
      });
    });

    test('the next ping clears the error status of an ErrorMessage', () {
      return withClient([good], (client, connector, time, faults) async {
        connector.lastOpened.push(
          Message.error(
            documentId: documentId,
            code: Protocol.errorInternalError,
            message: 'boom',
          ),
        );
        await time.flush();
        expect(client.connectionStatusValue, ConnectionStatus.error);

        await time.elapse(Protocol.pingInterval);

        expect(client.connectionStatusValue, ConnectionStatus.connected);
      });
    });
  });

  group('TransportRelayClient faults', () {
    const documentId = 'room-1';

    void accept(Message message, ScriptedConnection connection) {
      if (message is RelayHelloMessage) {
        connection.push(_welcome(documentId));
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

    test('a refused hello is one fault, whatever follows it', () {
      fakeAsync((async) {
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

    test('each connection that is lost is one fault', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(accept);
        final (:client, :faults) = time.run(() => build(connector));
        expect(await time.complete(client.connect), isTrue);

        for (var losses = 1; losses <= 2; losses++) {
          await time.complete(connector.opened.last.peerCloses);
          await time.elapse(const Duration(milliseconds: 10));

          expect(connector.opened, hasLength(losses + 1));
          expect(client.connectionStatusValue, ConnectionStatus.connected);
          expect(faults, hasLength(losses));
          expect(faults.last.kind, SyncFaultKind.connection);
          expect(faults.last.error, isA<TransportClosedException>());
        }
        time.run(client.dispose);
      });
    });

    test('a silent relay is one fault, then a reconnect', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(accept);
        final (:client, :faults) = time.run(() => build(connector));
        expect(await time.complete(client.connect), isTrue);

        // The first ping past the timeout finds the relay silent.
        await time.elapse(Protocol.pingTimeout + Protocol.pingInterval);

        expect(
          connector.opened.first.sentMessages.whereType<PingMessage>(),
          hasLength(2),
        );
        expect(faults.single.kind, SyncFaultKind.connection);
        expect(faults.single.error, isA<TimeoutException>());

        await time.elapse(const Duration(milliseconds: 10));

        expect(connector.opened, hasLength(2));
        expect(client.connectionStatusValue, ConnectionStatus.connected);
        time.run(client.dispose);
      });
    });

    test('a relay of another protocol version is refused for good', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(
          (_, connection) => connection.push(
            const RelayWelcomeMessage(
              documentId: documentId,
              sessionId: 'session-1',
              changes: [],
              seq: 0,
              logLength: 0,
              compact: false,
              protocolVersion: Protocol.protocolVersion + 1,
            ),
          ),
        );
        final (:client, :faults) = time.run(() => build(connector));

        expect(await time.complete(client.connect), isFalse);
        await time.elapse(const Duration(minutes: 1));

        expect(client.connectionStatusValue, ConnectionStatus.unsupported);
        expect(client.incompatibility!.isProtocolVersionMismatch, isTrue);
        expect(client.sessionId, isNull);
        expect(faults.single.kind, SyncFaultKind.refusal);
        expect(connector.opened.single.isClosed, isTrue);
        time.run(client.dispose);
      });
    });

    test('a refused build stops for good, with one dial', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(
          (_, connection) => connection
            ..push(
              Message.error(
                documentId: documentId,
                code: Protocol.errorUnsupportedProtocolVersion,
                message: 'refused',
              ),
            )
            ..receiveError(StateError('closed by the relay')),
        );
        final (:client, :faults) = time.run(() => build(connector));
        final statuses = <ConnectionStatus>[];
        time.run(() => client.connectionStatus.listen(statuses.add));

        expect(await time.complete(client.connect), isFalse);
        expect(client.incompatibility!.isProtocolVersionMismatch, isTrue);

        await time.elapse(const Duration(minutes: 1));
        expect(await time.complete(client.connect), isFalse);

        expect(connector.opened, hasLength(1));
        expect(faults.single.kind, SyncFaultKind.refusal);
        expect(
          statuses,
          [ConnectionStatus.connecting, ConnectionStatus.unsupported],
        );
        time.run(client.dispose);
      });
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
      await pumpEventQueue();

      expect(other.calls, [
        'message:${RelayMessageType.relayWelcome.value}',
        'connected:session-1',
        'disconnected',
      ]);
      expect(faults, hasLength(4));
      for (final fault in faults) {
        expect(fault.kind, SyncFaultKind.plugin);
        expect(fault.error, same(plugin.error));
      }
    });

    test('an unexpected error in handling a message is a data fault', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(accept);
        final (:client, :faults) = time.run(
          () => build(
            connector,
            messageCodec: JsonMessageCodec<Message>(
              toJson: (message) => message.toJson(),
              fromJson: (json) =>
                  json['type'] == RelayMessageType.relayAck.value
                      ? _FakeAckMessage(documentId)
                      : RelayMessage.fromJson(json),
            ),
          ),
        );
        expect(await time.complete(client.connect), isTrue);

        connector.lastOpened.receive(
          utf8.encode('{"type": ${RelayMessageType.relayAck.value}}'),
        );
        await time.flush();

        expect(faults.single.kind, SyncFaultKind.data);
        expect(faults.single.error, isA<UnimplementedError>());
        expect(client.connectionStatusValue, ConnectionStatus.connected);
        time.run(client.dispose);
      });
    });

    test('a pong it cannot send is one fault', () {
      fakeAsync((async) {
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
