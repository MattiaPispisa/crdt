// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:fake_async/fake_async.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/mock_handler.dart';
import '../../utils/original_fault.dart';
import '../../utils/recording_plugin.dart';
import '../../utils/scripted_connector.dart';

/// A plugin message that no codec of the client can encode.
class _SecretMessage extends Message {
  const _SecretMessage(String documentId)
      : super(AwarenessMessageType.awarenessUpdate, documentId);

  @override
  Map<String, dynamic> toJson() => {'text': 'secret'};

  @override
  String toString() => 'secret';
}

class _FakeChangeMessage extends Message {
  const _FakeChangeMessage(String documentId)
      : super(CentralMessageType.change, documentId);

  @override
  Map<String, dynamic> toJson() => {};
}

HandshakeResponseMessage _welcome(String documentId) =>
    HandshakeResponseMessage(
      documentId: documentId,
      sessionId: 'session-1',
      versionVector: VersionVector({}),
      changes: const [],
    );

/// A client that counts what it is asked to send.
class _CountingClient extends TransportCentralClient {
  _CountingClient(TransportConnector connector, CRDTDocument document)
      : super(
          connector: connector,
          document: document,
          author: document.peerId,
        );

  int sends = 0;

  @override
  Future<void> sendMessage(Message message, {bool attemptReconnect = true}) {
    sends++;
    return super.sendMessage(message, attemptReconnect: attemptReconnect);
  }
}

/// Answers the handshake, and nothing else.
void _accept(Message message, ScriptedConnection connection) {
  if (message is HandshakeRequestMessage) {
    connection.push(_welcome(message.documentId));
  }
}

/// A client of its own `doc`, unless [document] is given.
TransportCentralClient _clientOn(
  TransportConnector connector, {
  CRDTDocument? document,
  Duration? pingInterval,
  Duration? pingTimeout,
  List<ClientSyncPlugin>? plugins,
  MessageCodec<Message>? messageCodec,
  DocumentCapabilities? capabilities,
}) {
  final doc = document ?? CRDTDocument(documentId: 'doc');
  return TransportCentralClient(
    document: doc,
    author: doc.peerId,
    connector: connector,
    pingInterval: pingInterval,
    pingTimeout: pingTimeout,
    plugins: plugins,
    messageCodec: messageCodec,
    capabilities: capabilities,
  );
}

/// A change of another peer, which inserts `x` in the list `list`.
Change _remoteChange() {
  final author = CRDTDocument();
  _listOf(author).insert(0, 'x');
  return author.exportChanges().single;
}

CRDTListHandler<String> _listOf(CRDTDocument document) =>
    CRDTListHandler<String>(document, 'list', handlerType: 'list');

/// A document that cannot import a served state while [fault] is set.
class _ImportDocument extends CRDTDocument {
  _ImportDocument({super.documentId});

  OriginalFault? fault;
  void Function()? onImported;

  @override
  int import({
    Snapshot? snapshot,
    List<Change>? changes,
    bool merge = false,
    bool pruneHistory = true,
    Object? origin,
  }) {
    fault?.raise();
    final imported = super.import(
      snapshot: snapshot,
      changes: changes,
      merge: merge,
      pruneHistory: pruneHistory,
      origin: origin,
    );
    onImported?.call();
    return imported;
  }
}

void main() {
  group('TransportCentralClient behavior', () {
    const documentId = 'doc';

    ({TransportCentralClient client, ScriptedConnector connector}) build() {
      final connector = ScriptedConnector(_accept);
      final client = _clientOn(
        connector,
        // Keep the ping timer out of the way of these message-level assertions.
        pingInterval: const Duration(hours: 1),
      );
      return (client: client, connector: connector);
    }

    test('refuses a maxFrameSize below the fragment minimum', () {
      final doc = CRDTDocument(documentId: documentId);
      expect(
        () => TransportCentralClient(
          document: doc,
          author: doc.peerId,
          connector: ScriptedConnector(_accept),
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
      final connector = ScriptedConnector(_accept);
      var built = 0;
      final document = CRDTDocument(documentId: documentId);
      final client = TransportCentralClient.test(
        document: document,
        author: document.peerId,
        transportFactory: () {
          built++;
          return Transport.create(connector);
        },
      );
      addTearDown(client.dispose);

      expect(await client.connect(), isTrue);
      expect(client.sessionId, 'session-1');
      await client.disconnect();
      expect(client.sessionId, isNull);
      expect(await client.connect(), isTrue);

      expect(built, 2);
      expect(connector.opened, hasLength(2));
    });

    test('each handshake that times out is one fault, and is tried again', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector((_, __) {});
        final faults = <SyncFault>[];
        final client = time.run(() {
          final doc = CRDTDocument(documentId: documentId);
          return TransportCentralClient(
            document: doc,
            author: doc.peerId,
            connector: connector,
          )..faults.listen(faults.add);
        });

        time.run(() => unawaited(client.connect()));
        await time.elapse(Protocol.handshakeTimeout);

        expect(faults.single.kind, SyncFaultKind.connection);
        expect(faults.single.error, isA<TimeoutException>());
        expect(faults.single.stackTrace, isNotNull);

        await time.elapse(
          Protocol.handshakeTimeout +
              CentralProtocol.reconnectInterval * 2 +
              const Duration(seconds: 1),
        );

        final attempts = connector.opened.length;
        expect(attempts, 3);
        expect(faults, hasLength(2));
        expect(client.connectionStatusValue, isNot(ConnectionStatus.connected));
        time.run(client.dispose);
      });
    });

    test('sendMessage before connect throws StateError', () async {
      final setup = build();
      addTearDown(setup.client.dispose);

      await expectLater(
        setup.client.sendMessage(
          Message.ping(documentId: documentId, timestamp: 0),
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('sendMessage during the handshake throws, and sends nothing', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector((_, __) {});
        final client = time.run(() {
          final doc = CRDTDocument(documentId: documentId);
          return TransportCentralClient(
            document: doc,
            author: doc.peerId,
            connector: connector,
          );
        });
        time.run(() => unawaited(client.connect()));
        await time.flush();

        await expectLater(
          time.complete(
            () => client.sendMessage(
              Message.ping(documentId: documentId, timestamp: 0),
            ),
          ),
          throwsStateError,
        );

        expect(
          connector.opened.single.sentMessages,
          [isA<HandshakeRequestMessage>()],
        );
        expect(client.connectionStatusValue, ConnectionStatus.connecting);
        time.run(client.dispose);
      });
    });

    test('an out-of-sync error triggers a document status request', () async {
      final setup = build();
      addTearDown(setup.client.dispose);
      final faults = <SyncFault>[];
      setup.client.faults.listen(faults.add);

      await setup.client.connect();
      final connection = setup.connector.lastOpened..sent.clear();
      final asked = connection.sends.first;

      connection.push(
        Message.error(
          documentId: documentId,
          code: CentralProtocol.errorOutOfSync,
          message: 'out of sync',
        ),
      );
      await asked;

      expect(
        connection.sentMessages,
        [isA<DocumentStatusRequestMessage>()],
      );
      expect(faults, isEmpty);
      expect(setup.client.connectionStatusValue, ConnectionStatus.connected);
    });

    test('an error that names no document still reaches the client', () async {
      // The server answers a frame it could not read, so it cannot say which
      // document the answer is about. Dropping it would leave the client
      // waiting for the reply that error is.
      final setup = build();
      addTearDown(setup.client.dispose);

      await setup.client.connect();
      expect(setup.client.connectionStatusValue, ConnectionStatus.connected);
      final failed = setup.client.connectionStatus
          .firstWhere((status) => status == ConnectionStatus.error);

      setup.connector.lastOpened.push(
        Message.error(
          documentId: '',
          code: Protocol.errorInvalidMessage,
          message: 'This frame could not be read.',
        ),
      );

      await failed;
    });

    test('another message that names no document is dropped', () async {
      // Only an error is exempt from the address check: anything else with an
      // empty document id is a frame this client has no reason to act on.
      final setup = build();
      addTearDown(setup.client.dispose);

      await setup.client.connect();
      final connection = setup.connector.lastOpened..sent.clear();
      final answered = connection.sends.first;

      // A ping is the one frame with a visible answer: a pong goes back.
      connection
        ..push(Message.ping(documentId: '', timestamp: 1))
        ..push(Message.ping(documentId: documentId, timestamp: 2));
      await answered;

      expect(
        connection.sentMessages
            .whereType<PongMessage>()
            .map((pong) => pong.originalTimestamp),
        [2],
      );
    });

    test('sendChange sends a change message to the server', () async {
      final setup = build();
      addTearDown(setup.client.dispose);

      await setup.client.connect();
      setup.connector.lastOpened.sent.clear();
      final change = _remoteChange();

      await setup.client.sendChange(change);

      expect(
        setup.connector.lastOpened.sentMessages
            .whereType<ChangeMessage>()
            .map((message) => message.change.id),
        [change.id],
      );
    });

    test('the handshake says who the client is and what it holds', () async {
      final setup = build();
      addTearDown(setup.client.dispose);
      final document = setup.client.document;
      _listOf(document).insert(0, 'x');

      await setup.client.connect();

      final request = setup.connector.lastOpened.sentMessages.first
          as HandshakeRequestMessage;
      expect(request.documentId, documentId);
      expect(request.author, document.peerId);
      expect(
        request.versionVector.toBytes(),
        document.getVersionVector().toBytes(),
      );
      expect(request.acceptsFragments, isTrue);
      expect(request.capabilities!.complete, isFalse);
      expect(request.capabilities!.capabilities.handlerTypes, contains('list'));
    });

    test('a ping carries the version the client holds', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(_accept);
        final client = time.run(() => _clientOn(connector));
        expect(await time.complete(client.connect), isTrue);
        time.run(() => _listOf(client.document).insert(0, 'x'));

        await time.elapse(Protocol.pingInterval);

        final ping =
            connector.lastOpened.sentMessages.whereType<PingMessage>().single;
        expect(
          ping.versionVector?.toBytes(),
          client.document.getVersionVector().toBytes(),
        );
        time.run(client.dispose);
      });
    });

    test('nothing is applied once disconnect is called', () async {
      // The disconnect comes at every step of the way of a message.
      for (var turns = 0; turns < 12; turns++) {
        final connector = ScriptedConnector(_accept);
        final client = _clientOn(connector);
        final list = _listOf(client.document);
        await client.connect();

        connector.lastOpened.push(
          ChangeMessage(documentId: documentId, change: _remoteChange()),
        );
        for (var i = 0; i < turns; i++) {
          // One turn of the microtask queue.
          await Future<void>.value();
        }
        final applied = [...list.value];
        unawaited(client.disconnect());
        await pumpEventQueue();

        expect(list.value, applied, reason: 'after $turns turns');
        client.dispose();
      }
    });

    test('a message that fails once the client disconnects is no fault',
        () async {
      final plugin = RecordingPlugin();
      final connector = ScriptedConnector(_accept);
      final client = _clientOn(
        connector,
        plugins: [plugin],
        messageCodec: JsonMessageCodec<Message>(
          toJson: (message) => message.toJson(),
          // A change message of another class.
          fromJson: (json) => json['type'] == CentralMessageType.change.value
              ? const _FakeChangeMessage(documentId)
              : CentralMessage.fromJson(json),
        ),
      );
      final faults = <SyncFault>[];
      client.faults.listen(faults.add);
      await client.connect();
      plugin.onReceived = () => unawaited(client.disconnect());

      connector.lastOpened.receive(utf8.encode('{"type": 2}'));
      await client.connectionStatus
          .firstWhere((status) => status == ConnectionStatus.disconnected);
      await pumpEventQueue();

      expect(faults, isEmpty);
      client.dispose();
    });

    test('a disposed client leaves the document, and connects no more',
        () async {
      final connector = ScriptedConnector(_accept);
      final document = CRDTDocument(documentId: documentId);
      final client = _CountingClient(connector, document);
      await client.connect();

      client.dispose();
      final sends = client.sends;
      _listOf(document).insert(0, 'x');
      await pumpEventQueue();

      expect(client.sends, sends);
      expect(await client.connect(), isFalse);
      expect(connector.opened, hasLength(1));
    });
  });

  group('TransportCentralClient faults', () {
    const documentId = 'doc';

    ({TransportCentralClient client, List<SyncFault> faults}) build(
      TransportConnector connector, {
      List<ClientSyncPlugin>? plugins,
      MessageCodec<Message>? messageCodec,
    }) {
      final client = _clientOn(
        connector,
        pingInterval: const Duration(seconds: 10),
        pingTimeout: const Duration(seconds: 25),
        plugins: plugins,
        messageCodec: messageCodec,
      );
      final faults = <SyncFault>[];
      client.faults.listen(faults.add);
      return (client: client, faults: faults);
    }

    void end(FakeAsync async, TransportCentralClient client) {
      client.dispose();
      async.flushTimers();
    }

    test('each failed dial is one connection fault, with its cause', () {
      fakeAsync((async) {
        final cause = StateError('refused');
        final trace = StackTrace.current;
        var dials = 0;
        final connector = ScriptedConnector(_accept)
          ..onDial = () {
            dials++;
            return Future.error(cause, trace);
          };
        final (:client, :faults) = build(connector);

        unawaited(client.connect());
        async.elapse(CentralProtocol.reconnectInterval * 2.5);
        expect(faults, hasLength(3));

        async.elapse(const Duration(minutes: 1));
        expect(dials, 1 + CentralProtocol.maxReconnectAttempts);
        expect(faults, hasLength(dials));
        expect(client.connectionStatusValue, ConnectionStatus.error);
        for (final fault in faults) {
          expect(fault.kind, SyncFaultKind.connection);
          expect(fault.error, same(cause));
          expect(fault.stackTrace, same(trace));
        }
        end(async, client);
        expect(faults, hasLength(1 + CentralProtocol.maxReconnectAttempts));
      });
    });

    test('a lost connection is one fault, the original error and stack trace',
        () {
      fakeAsync((async) {
        final connector = ScriptedConnector(_accept);
        final (:client, :faults) = build(connector);
        unawaited(client.connect());
        async.flushMicrotasks();
        expect(client.connectionStatusValue, ConnectionStatus.connected);

        final cause = StateError('socket broke');
        final trace = StackTrace.current;
        connector.opened.single.receiveError(cause, trace);
        unawaited(connector.opened.single.peerCloses());
        async.flushMicrotasks();

        expect(faults.single.kind, SyncFaultKind.connection);
        expect(faults.single.error, same(cause));
        expect(faults.single.stackTrace, same(trace));
        end(async, client);
      });
    });

    test('a send that fails is one fault, then a reconnect', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(_accept);
        final (:client, :faults) = time.run(() => build(connector));
        expect(await time.complete(client.connect), isTrue);
        final fault = OriginalFault();
        connector.lastOpened.sendFault = fault;

        await expectLater(
          time.complete(
            () => client.sendMessage(
              Message.ping(documentId: documentId, timestamp: 0),
            ),
          ),
          throwsA(same(fault.error)),
        );
        expect(faults.single.kind, SyncFaultKind.connection);
        expect(faults.single.error, same(fault.error));
        expect(client.connectionStatusValue, ConnectionStatus.reconnecting);

        await time.elapse(CentralProtocol.reconnectInterval);

        expect(connector.opened, hasLength(2));
        expect(client.connectionStatusValue, ConnectionStatus.connected);
        expect(faults, hasLength(1));
        time.run(client.dispose);
      });
    });

    test('a silent server is one fault, then a reconnect', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(_accept);
        final (:client, :faults) = time.run(() => build(connector));
        expect(await time.complete(client.connect), isTrue);

        await time.elapse(const Duration(seconds: 30));

        expect(
          connector.lastOpened.sentMessages.whereType<PingMessage>(),
          hasLength(2),
        );
        expect(faults.single.kind, SyncFaultKind.connection);
        expect(faults.single.error, isA<TimeoutException>());
        expect(faults.single.stackTrace, isNotNull);
        expect(client.connectionStatusValue, ConnectionStatus.reconnecting);

        await time.elapse(CentralProtocol.reconnectInterval);

        expect(connector.opened, hasLength(2));
        expect(client.connectionStatusValue, ConnectionStatus.connected);
        time.run(client.dispose);
      });
    });

    for (final closes in [true, false]) {
      test(
          'a refused handshake is one fault, '
          '${closes ? 'then the server closes' : 'then nothing arrives'}', () {
        return fakeTime((time) async {
          final connector = ScriptedConnector((message, connection) {
            if (message is! HandshakeRequestMessage) {
              return;
            }
            connection.push(
              const ErrorMessage(
                documentId: documentId,
                code: Protocol.errorDocumentNotFound,
                message: 'no such document',
              ),
            );
            if (closes) {
              unawaited(connection.peerCloses());
            }
          });
          final (:client, :faults) = time.run(() => build(connector));
          time.run(() => unawaited(client.connect()));

          await time.elapse(
            closes
                ? const Duration(milliseconds: 10)
                : Protocol.handshakeTimeout,
          );

          expect(faults.single.kind, SyncFaultKind.refusal);
          expect(
            (faults.single.error as ErrorMessage).code,
            Protocol.errorDocumentNotFound,
          );

          // Not a refusal of the build: it is tried again.
          await time.elapse(CentralProtocol.reconnectInterval);

          expect(connector.opened, hasLength(2));
          time.run(client.dispose);
        });
      });
    }

    test('a server of another protocol version is refused for good', () {
      return fakeTime((time) async {
        final connector = ScriptedConnector(
          (_, connection) => connection.push(
            HandshakeResponseMessage(
              documentId: documentId,
              sessionId: 'session-1',
              versionVector: VersionVector({}),
              protocolVersion: Protocol.protocolVersion + 1,
              changes: [_remoteChange()],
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
        // Nothing of what that server sent is taken.
        expect(client.document.exportChanges(), isEmpty);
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
                code: Protocol.errorUnsupportedClient,
                message: 'refused',
              ),
            )
            ..receiveError(StateError('closed by the server')),
        );
        final (:client, :faults) = time.run(() => build(connector));
        final statuses = <ConnectionStatus>[];
        time.run(() => client.connectionStatus.listen(statuses.add));

        expect(await time.complete(client.connect), isFalse);
        expect(client.isUnsupported, isTrue);
        expect(client.incompatibility!.code, Protocol.errorUnsupportedClient);
        expect(client.incompatibility!.isMissingOperationKinds, isTrue);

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

    test('an edit made offline is no fault', () {
      fakeAsync((async) {
        final connector = ScriptedConnector(_accept);
        final (:client, :faults) = build(connector);
        final list = CRDTListHandler<String>(
          client.document,
          'list',
          handlerType: 'CRDTListHandler<String>',
        )..insert(0, 'before the first connect');
        async.flushMicrotasks();
        expect(faults, isEmpty);

        unawaited(client.connect());
        async.flushMicrotasks();
        connector.onDial = () => Future.error(StateError('unreachable'));
        unawaited(connector.opened.single.peerCloses());
        async.flushMicrotasks();
        expect(faults, hasLength(1));

        list.insert(0, 'while reconnecting');
        async.flushMicrotasks();
        expect(faults, hasLength(1));
        end(async, client);
      });
    });

    test('a frame it cannot read is a data fault, the connection stays up', () {
      fakeAsync((async) {
        final connector = ScriptedConnector(_accept);
        final (:client, :faults) = build(connector);
        unawaited(client.connect());
        async.flushMicrotasks();

        connector.opened.single
          ..receive([0xff, 0xfe])
          // A frame of no message type this build knows.
          ..receive(utf8.encode('{"type": 99, "documentId": "secret"}'))
          // A frame of a plugin this build does not have.
          ..receive(utf8.encode('{"type": 150, "documentId": "doc"}'));
        async.flushMicrotasks();

        expect(faults, hasLength(2));
        expect(faults.map((f) => f.kind).toSet(), {SyncFaultKind.data});
        expect(faults.first.error, isA<FormatException>());
        expect(faults.first.stackTrace, isNotNull);
        expect(faults.last.error, isA<StateError>());
        expect('${faults.last}', allOf(contains('99'), isNot(contains('sec'))));
        expect(client.connectionStatusValue, ConnectionStatus.connected);

        // What comes after is read.
        final list = _listOf(client.document);
        connector.opened.single.push(
          ChangeMessage(documentId: documentId, change: _remoteChange()),
        );
        async.flushMicrotasks();
        expect(list.value, ['x']);
        end(async, client);
      });
    });

    for (final disconnects in [false, true]) {
      test(
          'a plugin that throws in onDisconnected is one fault, then the '
          'stream ends, on a dispose '
          '${disconnects ? 'during' : 'without'} a disconnect', () async {
        final plugin = ThrowingPlugin(onlyOnDisconnected: true);
        final (:client, :faults) =
            build(ScriptedConnector(_accept), plugins: [plugin]);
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
          build(ScriptedConnector(_accept), plugins: [plugin, other]);

      expect(await client.connect(), isTrue);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      final ended = client.faults.drain<void>();
      await client.disconnect();
      client.dispose();
      await ended;

      expect(
        other.events,
        ['message', 'connected', 'disconnected', 'dispose'],
      );
      expect(faults, hasLength(4));
      for (final fault in faults) {
        expect(fault.kind, SyncFaultKind.plugin);
        expect(fault.reason, 'notify the plugin throwing');
        expect(fault.error, same(plugin.error));
        expect(fault.stackTrace, isNotNull);
      }
    });

    for (final throws in [true, false]) {
      test(
          'an opening message that ${throws ? 'throws' : 'has no codec'} '
          'when encoded is one fault', () {
        fakeAsync((async) {
          final cause = StateError('codec');
          final (:client, :faults) = build(
            ScriptedConnector(_accept),
            messageCodec: JsonMessageCodec<Message>(
              toJson: (_) => throws ? throw cause : null,
              fromJson: Message.fromJson,
            ),
          );
          unawaited(client.connect());

          async.elapse(const Duration(milliseconds: 500));

          expect(faults.single.kind, SyncFaultKind.data);
          expect(faults.single.stackTrace, isNotNull);
          if (throws) {
            expect(faults.single.error, same(cause));
          }
          end(async, client);
        });
      });
    }

    test('a message it cannot encode is a fault that names only its type', () {
      fakeAsync((async) {
        final (:client, :faults) = build(ScriptedConnector(_accept));
        unawaited(client.connect());
        async.flushMicrotasks();

        Object? thrown;
        unawaited(
          client
              .sendMessage(const _SecretMessage(documentId))
              .then<void>((_) {}, onError: (Object e) => thrown = e),
        );
        async.flushMicrotasks();

        expect(faults.single.kind, SyncFaultKind.data);
        expect('${faults.single}', contains('AwarenessMessageType'));
        expect('${faults.single}', isNot(contains('secret')));
        expect('$thrown', isNot(contains('secret')));
        expect(client.connectionStatusValue, ConnectionStatus.connected);
        end(async, client);
      });
    });

    test('a pong it cannot send is one fault', () {
      fakeAsync((async) {
        final cause = StateError('codec');
        final connector = ScriptedConnector(_accept);
        final (:client, :faults) = build(
          connector,
          messageCodec: JsonMessageCodec<Message>(
            toJson: (message) =>
                message is PongMessage ? throw cause : message.toJson(),
            fromJson: (json) =>
                CentralMessage.fromJson(json) ?? Message.fromJson(json),
          ),
        );
        unawaited(client.connect());
        async.flushMicrotasks();

        connector.opened.single
            .push(Message.ping(documentId: documentId, timestamp: 0));
        async.flushMicrotasks();

        expect(faults.single.kind, SyncFaultKind.data);
        expect(faults.single.error, same(cause));
        end(async, client);
      });
    });

    test('a loss is told after an error the server answered with', () {
      fakeAsync((async) {
        final connector = ScriptedConnector(_accept);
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
        end(async, client);
      });
    });

    test('an unexpected error in handling a message is a data fault', () {
      fakeAsync((async) {
        final connector = ScriptedConnector(_accept);
        final (:client, :faults) = build(
          connector,
          messageCodec: JsonMessageCodec<Message>(
            toJson: (message) => message.toJson(),
            // A change message of another class.
            fromJson: (json) => json['type'] == CentralMessageType.change.value
                ? const _FakeChangeMessage(documentId)
                : CentralMessage.fromJson(json),
          ),
        );
        unawaited(client.connect());
        async.flushMicrotasks();

        connector.opened.single.receive(utf8.encode('{"type": 2}'));
        async.flushMicrotasks();

        expect(faults.single.kind, SyncFaultKind.data);
        expect(faults.single.error, isA<TypeError>());
        expect(client.connectionStatusValue, ConnectionStatus.connected);
        end(async, client);
      });
    });
  });

  group('TransportCentralClient served state', () {
    const documentId = 'doc';

    void Function(ScriptedConnection connection)? serveFirst;

    setUp(() => serveFirst = null);

    /// Answers the handshake and the pings.
    void serve(Message message, ScriptedConnection connection) {
      if (message is HandshakeRequestMessage) {
        serveFirst?.call(connection);
        connection.push(_welcome(documentId));
      } else if (message is PingMessage) {
        connection.push(
          Message.pong(
            documentId: documentId,
            originalTimestamp: message.timestamp,
            responseTimestamp: message.timestamp,
          ),
        );
      }
    }

    final fullState = DocumentStatusMessage(
      documentId: documentId,
      versionVector: VersionVector({}),
      changes: const [],
    );

    Future<void> withClient(
      Future<void> Function(
        TransportCentralClient client,
        ScriptedConnector connector,
        FakeTime time,
        _ImportDocument document,
        List<SyncFault> faults,
      ) body,
    ) =>
        fakeTime((time) async {
          final connector = ScriptedConnector(serve);
          final document =
              time.run(() => _ImportDocument(documentId: documentId));
          final faults = <SyncFault>[];
          final client = time.run(
            () => TransportCentralClient(
              document: document,
              author: document.peerId,
              connector: connector,
            )..faults.listen(faults.add),
          );
          await body(client, connector, time, document, faults);
          time.run(client.dispose);
        });

    test('one it cannot import on connect leaves the error status', () {
      return withClient((client, connector, time, document, faults) async {
        document.fault = OriginalFault();
        final statuses = <ConnectionStatus>[];
        time.run(() => client.connectionStatus.listen(statuses.add));

        expect(await time.complete(client.connect), isTrue);
        await time.elapse(Protocol.pingInterval * 2.5);

        expect(
          connector.lastOpened.sentMessages.whereType<PingMessage>(),
          hasLength(2),
        );
        expect(statuses, [ConnectionStatus.connecting, ConnectionStatus.error]);
        expect(faults.single.kind, SyncFaultKind.data);
        expect(faults.single.error, same(document.fault!.error));
        expect(connector.opened, hasLength(1));
      });
    });

    test('one it cannot import on a reconnect does not start a loop', () {
      return withClient((client, connector, time, document, faults) async {
        expect(await time.complete(client.connect), isTrue);
        document.fault = OriginalFault();
        connector.lastOpened.receiveError(StateError('broken'));

        await time.elapse(const Duration(minutes: 1));

        expect(connector.opened, hasLength(2));
        expect(client.connectionStatusValue, ConnectionStatus.error);
        expect(
          faults.map((fault) => fault.kind),
          [SyncFaultKind.connection, SyncFaultKind.data],
        );
      });
    });

    test('one it cannot import as the connection is lost still reconnects',
        () async {
      // The loss comes before, during and after the import.
      for (var turns = 0; turns < 6; turns++) {
        await withClient((client, connector, time, document, faults) async {
          expect(await time.complete(client.connect), isTrue);
          document.fault = OriginalFault();
          time.run(() {
            connector.lastOpened.push(_welcome(documentId));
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

    test('a full state it can import brings back connected', () {
      return withClient((client, connector, time, document, faults) async {
        document.fault = OriginalFault();
        expect(await time.complete(client.connect), isTrue);

        connector.lastOpened.push(fullState);
        await time.elapse(Protocol.pingInterval * 1.5);
        expect(faults, hasLength(2));
        expect(client.connectionStatusValue, ConnectionStatus.error);

        document.fault = null;
        connector.lastOpened.push(fullState);
        await time.flush();
        expect(client.connectionStatusValue, ConnectionStatus.connected);
      });
    });

    test('a new connection brings back connected', () {
      return withClient((client, connector, time, document, faults) async {
        document.fault = OriginalFault();
        expect(await time.complete(client.connect), isTrue);
        expect(client.connectionStatusValue, ConnectionStatus.error);

        document.fault = null;
        expect(await time.complete(client.connect), isTrue);

        expect(connector.opened, hasLength(2));
        expect(client.connectionStatusValue, ConnectionStatus.connected);
      });
    });

    test('a later one it cannot import leaves the client connected', () {
      return withClient((client, connector, time, document, faults) async {
        expect(await time.complete(client.connect), isTrue);

        document.fault = OriginalFault();
        connector.lastOpened.push(fullState);
        await time.flush();

        expect(faults.single.kind, SyncFaultKind.data);
        expect(client.connectionStatusValue, ConnectionStatus.connected);
      });
    });

    test('a response it cannot import, after a status it could, is a later one',
        () {
      return withClient((client, connector, time, document, faults) async {
        serveFirst = (connection) => connection.push(fullState);
        document.onImported = () => document.fault = OriginalFault();
        expect(await time.complete(client.connect), isTrue);

        expect(faults.single.kind, SyncFaultKind.data);
        expect(client.connectionStatusValue, ConnectionStatus.connected);
        time.run(
          () => CRDTFugueTextHandler(document, 'text').insert(0, 'a'),
        );
        await time.flush();
        expect(
          connector.lastOpened.sentMessages.whereType<ChangeMessage>(),
          hasLength(1),
        );

        // Sent, so this state is only too old.
        document
          ..fault = null
          ..onImported = null
          ..takeSnapshot();
        connector.lastOpened.push(fullState);
        await time.flush();
        expect(faults, hasLength(1));
        expect(client.connectionStatusValue, ConnectionStatus.connected);
      });
    });

    test('the next ping clears the error status of an ErrorMessage', () {
      return withClient((client, connector, time, document, faults) async {
        expect(await time.complete(client.connect), isTrue);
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

  group('TransportCentralClient, changes only in the snapshot,', () {
    const documentId = 'doc';

    late FakeTime time;
    late CRDTDocument author;
    late List<Change> history;
    late CRDTDocument document;
    late CRDTFugueTextHandler text;
    late ScriptedConnector connector;
    late TransportCentralClient client;
    late List<SyncFault> faults;
    late void Function(ScriptedConnection connection) onHandshake;

    HandshakeResponseMessage response([List<Change> held = const []]) =>
        HandshakeResponseMessage(
          documentId: documentId,
          sessionId: 'session-1',
          versionVector: VersionVector({
            for (final change in held) change.author: change.hlc,
          }),
          changes: held,
        );

    DocumentStatusMessage status([List<Change> held = const []]) =>
        DocumentStatusMessage(
          documentId: documentId,
          versionVector: response(held).versionVector,
          changes: held,
        );

    /// Builds a client whose document holds a snapshot of [history] alone.
    Future<void> withClient(Future<void> Function() body) =>
        fakeTime((fakeTime) async {
          time = fakeTime;
          author = CRDTDocument(documentId: documentId);
          CRDTFugueTextHandler(author, 'text')
            ..insert(0, 'off')
            ..insert(3, 'line');
          history = author.exportChanges();
          onHandshake = (connection) => connection.push(response());
          connector = ScriptedConnector((message, connection) {
            if (message is HandshakeRequestMessage) {
              onHandshake(connection);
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
          faults = [];
          time.run(() {
            document = CRDTDocument(documentId: documentId)
              ..importSnapshot(author.takeSnapshot());
            text = CRDTFugueTextHandler(document, 'text');
            client = TransportCentralClient(
              document: document,
              author: document.peerId,
              connector: connector,
            )..faults.listen(faults.add);
          });
          await body();
          time.run(client.dispose);
        });

    Iterable<Message> sent() => connector.lastOpened.sentMessages
        .where((message) => message is! HandshakeRequestMessage);

    test('stop it: pings and state requests are all it sends', () {
      return withClient(() async {
        expect(await time.complete(client.connect), isTrue);
        time.run(() => text.insert(7, '!'));
        await time.complete(() => client.sendChange(history.first));
        await time.elapse(Protocol.pingInterval * 1.5);

        expect(client.connectionStatusValue, ConnectionStatus.error);
        expect(faults.single.kind, SyncFaultKind.data);
        expect(sent(), [isA<PingMessage>()]);

        await time.complete(client.requestSync);
        connector.lastOpened.push(
          Message.error(
            documentId: documentId,
            code: CentralProtocol.errorOutOfSync,
            message: 'out of sync',
          ),
        );
        connector.lastOpened.push(status());
        await time.flush();

        expect(client.connectionStatusValue, ConnectionStatus.error);
        expect(faults, hasLength(1));
        expect(
          sent().skip(1),
          [
            isA<DocumentStatusRequestMessage>(),
            isA<DocumentStatusRequestMessage>(),
          ],
        );
        expect(text.value, 'offline!');
      });
    });

    test('are looked for after an out-of-sync error too', () {
      return withClient(() async {
        onHandshake = (connection) => connection.push(response(history));
        expect(await time.complete(client.connect), isTrue);
        time.run(() => text.insert(7, '!'));
        await time.flush();
        document.takeSnapshot();
        for (final message in [
          Message.error(
            documentId: documentId,
            code: CentralProtocol.errorOutOfSync,
            message: 'out of sync',
          ),
          status(history),
          status(history),
        ]) {
          connector.lastOpened.push(message);
          await time.flush();
        }

        expect(client.connectionStatusValue, ConnectionStatus.error);
        expect(faults.single.kind, SyncFaultKind.data);
      });
    });

    test('go on once a state has them', () {
      return withClient(() async {
        expect(await time.complete(client.connect), isTrue);
        time.run(() => text.insert(7, '!'));

        connector.lastOpened.push(status(history));
        await time.flush();

        expect(client.connectionStatusValue, ConnectionStatus.connected);
        final changes = sent().single as ChangesMessage;
        expect(changes.changes.single.author, document.peerId);
        expect(faults, hasLength(1));
      });
    });

    test('are looked for on every connection', () {
      return withClient(() async {
        onHandshake = (connection) => connection.push(response(history));
        expect(await time.complete(client.connect), isTrue);
        expect(client.connectionStatusValue, ConnectionStatus.connected);

        onHandshake = (connection) => connection.push(response());
        for (var i = 2; i < 4; i++) {
          connector.lastOpened.receiveError(StateError('broken'));
          await time.elapse(CentralProtocol.reconnectInterval);

          expect(client.connectionStatusValue, ConnectionStatus.error);
          expect(connector.opened, hasLength(i));
          expect(faults.last.kind, SyncFaultKind.data);
          expect(sent(), isEmpty);
        }
        expect(faults, hasLength(4));
      });
    });

    test('are looked for in a status that comes before the response', () {
      return withClient(() async {
        onHandshake = (connection) => connection
          ..push(status())
          ..push(response());

        expect(await time.complete(client.connect), isTrue);

        expect(client.connectionStatusValue, ConnectionStatus.error);
        expect(faults, hasLength(1));
      });
    });

    test('can come between a status and the response', () {
      return withClient(() async {
        onHandshake = (connection) => connection.push(status(history));
        time.run(() => unawaited(client.connect()));
        await time.flush();
        time.run(() {
          text.insert(7, '!');
          document.takeSnapshot();
        });
        connector.lastOpened.push(response(history));
        await time.elapse(Protocol.pingInterval * 1.5);

        expect(client.connectionStatusValue, ConnectionStatus.error);
        expect(faults.single.kind, SyncFaultKind.data);
        expect(sent(), [isA<PingMessage>()]);
      });
    });
  });

  test('a change that comes before the first state waits for it', () {
    return fakeTime((time) async {
      final server = CRDTDocument(documentId: 'doc');
      final served = CRDTFugueTextHandler(server, 'text')..insert(0, 'a');
      final mine = time.run(() => CRDTDocument(documentId: 'doc'));
      final text = CRDTFugueTextHandler(mine, 'text')..insert(0, 'mine');
      time.run(() => mine.takeSnapshot(pruneHistory: false));
      server.takeSnapshot();
      served.insert(1, 'b');
      final connector = ScriptedConnector((message, connection) {
        if (message is HandshakeRequestMessage) {
          connection
            ..push(
              ChangeMessage(
                documentId: 'doc',
                change: server.exportChanges().single,
              ),
            )
            ..push(
              HandshakeResponseMessage(
                documentId: 'doc',
                sessionId: 'session-1',
                versionVector: server.getVersionVector(),
                snapshot: server.snapshot,
                changes: server.exportChanges(),
              ),
            );
        }
      });
      final client = time.run(
        () => TransportCentralClient(
          document: mine,
          author: mine.peerId,
          connector: connector,
        ),
      );

      expect(await time.complete(client.connect), isTrue);

      // The document lacks the first change, so nothing may hide it.
      expect(client.lastFault!.error, isA<ConcurrentSnapshotException>());
      expect(client.connectionStatusValue, ConnectionStatus.error);
      expect(text.value, 'mine');
      expect(mine.getVersionVector()[server.peerId], isNull);
      time.run(client.dispose);
    });
  });

  group('TransportCentralClient.capabilities', () {
    TransportCentralClient clientOf({
      DocumentCapabilities? capabilities,
      CRDTDocument? document,
    }) {
      final client = _clientOn(
        ScriptedConnector((_, __) {}),
        document: document ?? CRDTDocument(),
        capabilities: capabilities,
      );
      addTearDown(client.dispose);
      return client;
    }

    test('reads the document when nothing is declared', () {
      final document = CRDTDocument();
      MockHandler(document);

      expect(
        clientOf(document: document).capabilities.handlerTypes,
        contains('MockHandler'),
      );
    });

    test('a build with nothing set up claims the built-in kinds alone', () {
      // The footgun this parameter exists for: a document reports what it has
      // been set up for, and an app usually opens its handlers after connect().
      // That is why a derived description travels as incomplete.
      expect(
        clientOf().capabilities.byHandlerType,
        CRDTDocument.builtInCapabilities.byHandlerType,
      );
    });

    test('the declaration wins, whatever the document has open', () {
      // Stating the build once, at construction, is what stops the answer from
      // depending on when the app happens to open a handler.
      final declared = DocumentCapabilities({
        'MockHandler': const HandlerFormats(
          operationKinds: {0},
          blobVersions: BlobVersionRange.single(1),
        ),
      });

      expect(
        clientOf(capabilities: declared).capabilities.byHandlerType,
        {
          ...CRDTDocument.builtInCapabilities.byHandlerType,
          ...declared.byHandlerType,
        },
      );
    });

    test('are stated as complete only when declared', () {
      expect(clientOf().statedCapabilities!.complete, isFalse);
      expect(
        clientOf(capabilities: DocumentCapabilities({}))
            .statedCapabilities!
            .complete,
        isTrue,
      );
    });

    test('a declared build reads the deletes of any document', () {
      final document = CRDTDocument();
      CRDTMapRefHandler(document, 'root')
        ..child('title', CRDTFugueTextHandler.spec).insert(0, 'Hi')
        ..removeChild('title');
      final client = clientOf(
        capabilities: DocumentCapabilities({
          for (final spec in [
            CRDTMapRefHandler.spec,
            CRDTFugueTextHandler.spec,
          ])
            spec.type: spec.formats,
        }),
      );

      expect(
        client.statedCapabilities!
            .missingFrom(document.describeDataRequirements()),
        isEmpty,
      );
    });
  });
}
