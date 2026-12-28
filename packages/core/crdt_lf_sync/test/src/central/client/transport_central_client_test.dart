// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import '../../utils/mock_handler.dart';
import '../../utils/recording_plugin.dart';
import '../../utils/scripted_connector.dart';

/// A transport that answers the handshake, captures decoded outgoing messages
/// in [sent], and lets a test push arbitrary inbound messages via [push].
class _DriverTransport implements Transport {
  _DriverTransport(this.documentId, {this.answersHandshake = true});

  final String documentId;

  /// When `false`, the handshake request gets no answer.
  final bool answersHandshake;
  final _incoming = StreamController<List<int>>.broadcast();
  final _codec = JsonMessageCodec<Message>(
    toJson: (m) => m.toJson(),
    fromJson: (json) => CentralMessage.fromJson(json) ?? Message.fromJson(json),
  );
  final List<Message> sent = [];
  bool _closed = false;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  bool get isConnected => !_closed;

  @override
  Future<void> send(List<int> data) async {
    final message = _codec.decode(data);
    if (message == null) return;
    sent.add(message);
    if (message.type == CentralMessageType.handshakeRequest &&
        answersHandshake) {
      push(
        HandshakeResponseMessage(
          documentId: documentId,
          sessionId: 'session-1',
          versionVector: VersionVector({}),
          changes: const [],
        ),
      );
    }
  }

  void push(Message message) {
    if (_closed || _incoming.isClosed) return;
    final data = _codec.encode(message);
    if (data != null) _incoming.add(data);
  }

  @override
  Future<void> close() async {
    _closed = true;
    if (!_incoming.isClosed) {
      unawaited(_incoming.close());
    }
  }
}

/// Bundles a client with the transport driving it.
class _Setup {
  _Setup(this.client, this.transport);
  final TransportCentralClient client;
  final _DriverTransport transport;
}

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

void main() {
  group('TransportCentralClient behavior', () {
    const documentId = 'doc';

    _Setup build() {
      final transport = _DriverTransport(documentId);
      final doc = CRDTDocument(
        peerId: PeerId.generate(),
        documentId: documentId,
      );
      final client = TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        // Keep the ping timer out of the way of these message-level assertions.
        pingInterval: const Duration(hours: 1),
        transportFactory: () => transport,
      );
      return _Setup(client, transport);
    }

    test('refuses a maxFrameSize below the fragment minimum', () {
      final doc = CRDTDocument(documentId: documentId);
      expect(
        () => TransportCentralClient.test(
          document: doc,
          author: doc.peerId,
          transportFactory: () => _DriverTransport(documentId),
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

    test('a handshake that times out is tried again', () {
      fakeAsync((async) {
        final doc = CRDTDocument(documentId: documentId);
        var attempts = 0;
        final client = TransportCentralClient.test(
          document: doc,
          author: doc.peerId,
          transportFactory: () {
            attempts++;
            return _DriverTransport(documentId, answersHandshake: false);
          },
        );

        unawaited(client.connect());
        async.elapse(
          (Protocol.handshakeTimeout + CentralProtocol.reconnectInterval) * 2 +
              const Duration(seconds: 1),
        );

        expect(attempts, 3);
        expect(client.connectionStatusValue, isNot(ConnectionStatus.connected));
        client.dispose();
        async.flushTimers();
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

    test('an out-of-sync error triggers a document status request', () async {
      final setup = build();
      addTearDown(setup.client.dispose);

      await setup.client.connect();
      setup.transport.sent.clear();

      setup.transport.push(
        Message.error(
          documentId: documentId,
          code: CentralProtocol.errorOutOfSync,
          message: 'out of sync',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        setup.transport.sent.whereType<DocumentStatusRequestMessage>(),
        hasLength(1),
      );
    });

    test('a generic error puts the client in the error state', () async {
      final setup = build();
      addTearDown(setup.client.dispose);

      await setup.client.connect();
      expect(setup.client.connectionStatusValue, ConnectionStatus.connected);

      setup.transport.push(
        Message.error(
          documentId: documentId,
          code: Protocol.errorInternalError,
          message: 'boom',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(setup.client.connectionStatusValue, ConnectionStatus.error);
    });

    test('an error that names no document still reaches the client', () async {
      // The server answers a frame it could not read, so it cannot say which
      // document the answer is about. Dropping it would leave the client
      // waiting for the reply that error is.
      final setup = build();
      addTearDown(setup.client.dispose);

      await setup.client.connect();
      expect(setup.client.connectionStatusValue, ConnectionStatus.connected);

      setup.transport.push(
        Message.error(
          documentId: '',
          code: Protocol.errorInvalidMessage,
          message: 'This frame could not be read.',
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(setup.client.connectionStatusValue, ConnectionStatus.error);
    });

    test('another message that names no document is dropped', () async {
      // Only an error is exempt from the address check: anything else with an
      // empty document id is a frame this client has no reason to act on.
      final setup = build();
      addTearDown(setup.client.dispose);

      await setup.client.connect();
      setup.transport.sent.clear();

      // A ping is the one frame with a visible answer: a pong goes back.
      setup.transport.push(
        Message.ping(documentId: '', timestamp: 0),
      );
      await Future<void>.delayed(Duration.zero);

      expect(setup.transport.sent.whereType<PongMessage>(), isEmpty);
    });

    test('sendChange sends a change message to the server', () async {
      final setup = build();
      addTearDown(setup.client.dispose);

      await setup.client.connect();
      setup.transport.sent.clear();

      final authorDoc = CRDTDocument(peerId: PeerId.generate());
      CRDTListHandler<String>(
        authorDoc,
        'list',
        handlerType: 'CRDTListHandler<String>',
      ).insert(0, 'x');
      final change = authorDoc.exportChanges().first;

      await setup.client.sendChange(change);

      expect(setup.transport.sent.whereType<ChangeMessage>(), hasLength(1));
    });

    test('local document changes are forwarded to the server', () async {
      final setup = build();
      addTearDown(setup.client.dispose);

      await setup.client.connect();
      setup.transport.sent.clear();

      // Mutating the local document emits a local change that the sync manager
      // forwards to the server.
      CRDTListHandler<String>(
        setup.client.document,
        'list',
        handlerType: 'CRDTListHandler<String>',
      ).insert(0, 'y');
      await Future<void>.delayed(Duration.zero);

      expect(setup.transport.sent.whereType<ChangeMessage>(), hasLength(1));
    });
  });

  group('TransportCentralClient faults', () {
    const documentId = 'doc';

    HandshakeResponseMessage welcome() => HandshakeResponseMessage(
          documentId: documentId,
          sessionId: 'session-1',
          versionVector: VersionVector({}),
          changes: const [],
        );

    /// Answers the handshake with [welcome], and nothing else.
    void accept(Message message, ScriptedConnection connection) {
      if (message is HandshakeRequestMessage) {
        connection.push(welcome());
      }
    }

    ({TransportCentralClient client, List<SyncFault> faults}) build(
      TransportConnector connector, {
      List<ClientSyncPlugin>? plugins,
      MessageCodec<Message>? messageCodec,
    }) {
      final doc = CRDTDocument(documentId: documentId);
      final client = TransportCentralClient(
        connector: connector,
        document: doc,
        author: doc.peerId,
        pingInterval: const Duration(seconds: 10),
        pingTimeout: const Duration(seconds: 25),
        plugins: plugins,
        messageCodec: messageCodec,
      );
      final faults = <SyncFault>[];
      client.faults.listen(faults.add);
      return (client: client, faults: faults);
    }

    /// Runs [body] on a fake clock, and expects no error in the zone.
    void run(void Function(FakeAsync async) body) {
      final zoneErrors = <Object>[];
      runZonedGuarded(
        () => fakeAsync(body),
        (error, _) => zoneErrors.add(error),
      );
      expect(zoneErrors, isEmpty);
    }

    void end(FakeAsync async, TransportCentralClient client) {
      client.dispose();
      async.flushTimers();
    }

    test('each failed dial is one connection fault, with its cause', () {
      run((async) {
        final cause = StateError('refused');
        final connector = ScriptedConnector(accept)
          ..onDial = () => Future.error(cause, StackTrace.current);
        final (:client, :faults) = build(connector);

        unawaited(client.connect());
        async.elapse(CentralProtocol.reconnectInterval * 2.5);

        expect(faults, hasLength(3));
        for (final fault in faults) {
          expect(fault.kind, SyncFaultKind.connection);
          expect(fault.error, same(cause));
          expect('${fault.stackTrace}', isNotEmpty);
        }
        end(async, client);
        expect(faults, hasLength(3));
      });
    });

    test('a lost connection is one fault, the original error and stack trace',
        () {
      run((async) {
        final connector = ScriptedConnector(accept);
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

    test('an expired ping is one fault', () {
      run((async) {
        final (:client, :faults) = build(ScriptedConnector(accept));
        unawaited(client.connect());

        async.elapse(const Duration(seconds: 30));

        expect(faults.single.kind, SyncFaultKind.connection);
        expect(faults.single.error, isA<TimeoutException>());
        expect(faults.single.stackTrace, isNotNull);
        end(async, client);
      });
    });

    test('a handshake that times out is one fault', () {
      run((async) {
        final (:client, :faults) = build(ScriptedConnector((_, __) {}));
        unawaited(client.connect());

        async.elapse(Protocol.handshakeTimeout);

        expect(faults.single.kind, SyncFaultKind.connection);
        expect(faults.single.error, isA<TimeoutException>());
        expect(faults.single.stackTrace, isNotNull);
        end(async, client);
      });
    });

    for (final closes in [true, false]) {
      test(
          'a refused handshake is one fault, '
          '${closes ? 'then the server closes' : 'then nothing arrives'}', () {
        run((async) {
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
          final (:client, :faults) = build(connector);
          unawaited(client.connect());

          async.elapse(
            closes
                ? const Duration(milliseconds: 10)
                : Protocol.handshakeTimeout,
          );

          expect(faults.single.kind, SyncFaultKind.refusal);
          expect(
            (faults.single.error as ErrorMessage).code,
            Protocol.errorDocumentNotFound,
          );
          expect(connector.opened, hasLength(1));
          end(async, client);
        });
      });
    }

    for (final reachable in [true, false]) {
      test(
          'a disconnect during a dial that then '
          '${reachable ? 'succeeds' : 'fails'} is no fault', () {
        run((async) {
          final dial = Completer<void>();
          final connector = ScriptedConnector(accept)
            ..onDial = () => dial.future;
          final (:client, :faults) = build(connector);
          unawaited(client.connect());
          async.flushMicrotasks();

          unawaited(client.disconnect());
          async.flushMicrotasks();
          reachable
              ? dial.complete()
              : dial.completeError(StateError('unreachable'));
          async.elapse(const Duration(minutes: 1));

          expect(faults, isEmpty);
          expect(client.lastFault, isNull);
          expect(client.connectionStatusValue, ConnectionStatus.disconnected);
          end(async, client);
        });
      });
    }

    test('an edit made offline is no fault', () {
      run((async) {
        final connector = ScriptedConnector(accept);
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
      run((async) {
        final connector = ScriptedConnector(accept);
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

      expect(await client.connect(), isTrue);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      await client.disconnect();
      client.dispose();
      await Future<void>.delayed(Duration.zero);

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
        run((async) {
          final cause = StateError('codec');
          final (:client, :faults) = build(
            ScriptedConnector(accept),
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
      run((async) {
        final (:client, :faults) = build(ScriptedConnector(accept));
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
      run((async) {
        final cause = StateError('codec');
        final connector = ScriptedConnector(accept);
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

    test('an unexpected error in handling a message is a data fault', () {
      run((async) {
        final connector = ScriptedConnector(accept);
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

  group('TransportCentralClient.capabilities', () {
    TransportCentralClient clientOf({
      DocumentCapabilities? capabilities,
      CRDTDocument? document,
    }) {
      final doc = document ?? CRDTDocument();
      final client = TransportCentralClient.test(
        document: doc,
        author: doc.peerId,
        transportFactory: () => _DriverTransport(doc.documentId),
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
