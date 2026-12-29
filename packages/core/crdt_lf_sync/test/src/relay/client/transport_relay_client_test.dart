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

import '../../utils/blobs.dart';
import '../../utils/original_fault.dart';
import '../../utils/recording_plugin.dart';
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

/// Reads every ack as one that throws when its count is read.
MessageCodec<Message> _unreadableAcks(String documentId) =>
    JsonMessageCodec<Message>(
      toJson: (message) => message.toJson(),
      fromJson: (json) => json['type'] == RelayMessageType.relayAck.value
          ? _FakeAckMessage(documentId)
          : RelayMessage.fromJson(json),
    );

final _ackFrame = utf8.encode('{"type": ${RelayMessageType.relayAck.value}}');

/// The next message of type [T] that [client] gets, once it has taken it in.
Future<Message> next<T extends Message>(TransportRelayClient client) =>
    client.messages.firstWhere((message) => message is T);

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

      final statuses = expectLater(
        client.connectionStatus,
        emitsInOrder(
          [ConnectionStatus.connecting, ConnectionStatus.connected],
        ),
      );

      expect(await client.connect(), isTrue);
      await statuses;

      expect(client.sessionId, 'session-1');
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      expect(handler.value, 'hello');
      expect(client.lastKnownSeq, initialChanges.length);
    });

    test('plugins connect after the session id is assigned', () async {
      final plugin = RecordingPlugin();
      final connector = _relay(documentId);
      final client = buildClient(connector, plugins: [plugin]);
      String? sessionAtConnect;
      plugin.onConnect = () => sessionAtConnect = client.sessionId;

      await client.connect();

      // Awareness relies on this ordering: `onConnected` publishes the
      // local state keyed by the session id.
      expect(sessionAtConnect, 'session-1');
    });

    test('local edits are pushed and acked', () async {
      final connector = _relay(documentId);
      final client = buildClient(connector);
      await client.connect();

      final acked = next<RelayAckMessage>(client);
      handler.insert(0, 'ab');
      await acked;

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
      final rebroadcast = next<RelayChangesMessage>(client);
      connector.lastOpened.push(
        RelayChangesMessage(
          documentId: documentId,
          changes: remote,
          seq: remote.length,
          from: 'session-2',
        ),
      );
      await rebroadcast;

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

      final state = next<RelayWelcomeMessage>(client);
      await client.requestSync();
      await state;
      // The state goes in once more.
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

      final unreadable = client.faults.first;
      connector.lastOpened.receive([0, 1, 2, 3]);
      await unreadable;
      expect(client.lastFault!.kind, SyncFaultKind.data);

      final remote = blobsOfText('hi');
      final rebroadcast = next<RelayChangesMessage>(client);
      connector.lastOpened.push(
        RelayChangesMessage(
          documentId: documentId,
          changes: remote,
          seq: remote.length,
        ),
      );
      await rebroadcast;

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

      final acked = next<RelayAckMessage>(client);
      await client.connect();
      await acked;

      expect(
        connector.lastOpened.sentMessages
            .whereType<RelayPushMessage>()
            .single
            .changes,
        [blob],
      );
      expect(client.pendingChangesCount, 0);
    });

    test('nothing is applied once disconnect is called', () async {
      final blobs = blobsOfText('hi');

      // The disconnect comes at every step of the way of a message.
      for (var turns = 0; turns < 12; turns++) {
        final connector = _relay(documentId);
        final doc = CRDTDocument(documentId: documentId);
        final text = CRDTFugueTextHandler(doc, 'content');
        final client = TransportRelayClient(
          document: doc,
          author: doc.peerId,
          connector: connector,
        );
        await client.connect();

        connector.lastOpened.push(
          RelayChangesMessage(
            documentId: documentId,
            changes: blobs,
            seq: blobs.length,
          ),
        );
        for (var i = 0; i < turns; i++) {
          // One turn of the microtask queue.
          await Future<void>.value();
        }
        final applied = text.value;
        unawaited(client.disconnect());
        await pumpEventQueue();

        expect(text.value, applied, reason: 'after $turns turns');
        client.dispose();
      }
    });

    test('a message that fails once the client disconnects is no fault',
        () async {
      final plugin = RecordingPlugin();
      final connector = _relay(documentId);
      final client = TransportRelayClient(
        document: document,
        author: document.peerId,
        connector: connector,
        plugins: [plugin],
        messageCodec: _unreadableAcks(documentId),
      );
      addTearDown(client.dispose);
      final faults = <SyncFault>[];
      client.faults.listen(faults.add);
      await client.connect();
      plugin.onReceived = () => unawaited(client.disconnect());

      final disconnected = client.connectionStatus
          .firstWhere((status) => status == ConnectionStatus.disconnected);
      connector.lastOpened.receive(_ackFrame);
      await disconnected;
      await pumpEventQueue();

      expect(faults, isEmpty);
    });

    test('a disposed client leaves the document, and connects no more',
        () async {
      final connector = _relay(documentId);
      final client = buildClient(connector);
      await client.connect();

      client.dispose();
      handler.insert(0, 'x');
      await pumpEventQueue();

      expect(client.pendingChangesCount, 0);
      expect(await client.connect(), isFalse);
      expect(connector.opened, hasLength(1));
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

        // The handshake timed out, and that is no second fault.
        expect(client.connectionStatusValue, ConnectionStatus.reconnecting);
        expect(faults.single.kind, SyncFaultKind.refusal);
        expect(faults.single.error, isA<ErrorMessage>());
        client.dispose();
        async.flushTimers();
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
            RelayWelcomeMessage(
              documentId: documentId,
              sessionId: 'session-1',
              changes: blobsOfText('a'),
              seq: 1,
              logLength: 1,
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
        // Nothing of what that relay sent is taken.
        expect(client.document.exportChanges(), isEmpty);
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
      final other = RecordingPlugin();
      final (:client, :faults) =
          build(ScriptedConnector(accept), plugins: [plugin, other]);

      final ended = client.faults.drain<void>();
      expect(await client.connect(), isTrue);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      await client.disconnect();
      client.dispose();
      await ended;

      expect(other.events, [
        'message',
        'connected',
        'disconnected',
        'dispose',
      ]);
      expect(other.received.single, isA<RelayWelcomeMessage>());
      expect(faults, hasLength(4));
      for (final fault in faults) {
        expect(fault.kind, SyncFaultKind.plugin);
        expect(fault.error, same(plugin.error));
      }
    });

    test('a loss is told after an error the relay answered with', () {
      fakeAsync((async) {
        final connector = ScriptedConnector(accept);
        final (:client, :faults) = build(connector);
        unawaited(client.connect());
        async.flushMicrotasks();

        connector.opened.single.push(
          Message.error(
            documentId: documentId,
            code: Protocol.errorInternalError,
            message: 'boom',
          ),
        );
        async.flushMicrotasks();
        connector.opened.single.receiveError(StateError('broken'));
        async.flushMicrotasks();

        expect(
          faults.map((fault) => fault.kind),
          [SyncFaultKind.refusal, SyncFaultKind.connection],
        );
        client.dispose();
        async.flushTimers();
      });
    });

    test('an unexpected error in handling a message is a data fault', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(accept);
        final (:client, :faults) = time.run(
          () => build(connector, messageCodec: _unreadableAcks(documentId)),
        );
        expect(await time.complete(client.connect), isTrue);

        connector.lastOpened.receive(_ackFrame);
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
