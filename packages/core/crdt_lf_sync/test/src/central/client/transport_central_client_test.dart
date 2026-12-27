// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import '../../utils/mock_handler.dart';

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
