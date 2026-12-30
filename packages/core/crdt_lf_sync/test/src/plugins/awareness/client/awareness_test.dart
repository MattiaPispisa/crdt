// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart'
    show CentralProtocol, TransportCentralClient;
import 'package:crdt_lf_sync/central_server.dart'
    show CentralSessionHost, InMemoryCRDTServerRegistry, ServerAwarenessPlugin;
import 'package:crdt_lf_sync/src/plugins/awareness/client/awareness.dart';
import 'package:crdt_lf_sync/src/plugins/awareness/common/message.dart';
import 'package:crdt_lf_sync/src/plugins/awareness/common/model.dart';
import 'package:fake_async/fake_async.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../../utils/awareness.dart';
import '../../../utils/in_memory_transport.dart';
import '../../../utils/mock_session_client.dart';

void main() {
  group('ClientAwarenessPlugin state merge', () {
    // MockCRDTSessionClient reports this fixed session id.
    const sessionId = 'test-session-id';

    late CRDTDocument doc;
    late ClientAwarenessPlugin plugin;
    late MockCRDTSessionClient client;

    setUp(() {
      doc = CRDTDocument(peerId: PeerId.generate(), documentId: 'doc');
      plugin = ClientAwarenessPlugin();
      client = MockCRDTSessionClient(
        document: doc,
        author: doc.peerId,
        plugins: [plugin],
      );
    });

    tearDown(() {
      plugin.dispose();
      client.dispose();
    });

    AwarenessStateMessage serverState(Map<String, ClientAwareness> states) {
      return AwarenessStateMessage(
        documentId: 'doc',
        awareness: DocumentAwareness(documentId: 'doc', states: states),
      );
    }

    test('preserves the local own entry absent from the server state', () {
      plugin.updateLocalState({'cursor': 5});
      expect(plugin.awareness.states[sessionId]?.metadata['cursor'], 5);

      // Server pushes a full state that does not yet include our latest update.
      plugin.onMessage(
        serverState({
          'other': const ClientAwareness(
            clientId: 'other',
            metadata: {'cursor': 1},
          ),
        }),
      );

      // Regression: the local own entry used to be clobbered by the server
      // state. It must survive, and the remote entry must be merged in.
      expect(plugin.awareness.states[sessionId]?.metadata['cursor'], 5);
      expect(plugin.awareness.states['other']?.metadata['cursor'], 1);
    });

    test('local own entry wins over a stale server entry for this client', () {
      plugin
        ..updateLocalState({'cursor': 9})
        // Server has an older value for our own client.
        ..onMessage(
          serverState({
            sessionId: const ClientAwareness(
              clientId: sessionId,
              metadata: {'cursor': 2},
            ),
          }),
        );

      expect(plugin.awareness.states[sessionId]?.metadata['cursor'], 9);
    });

    AwarenessUpdateMessage updateOf(PeerId peer) {
      return AwarenessUpdateMessage(
        documentId: 'doc',
        state: ClientAwareness(
          clientId: peer.toString(),
          metadata: const {'cursor': 1},
        ),
      );
    }

    test('without peers, an update before the server state is dropped', () {
      plugin.onMessage(updateOf(PeerId.generate()));

      expect(plugin.awareness.states, isEmpty);
    });

    test('with a peer, an update needs no full state, and goes with the peer',
        () async {
      final peer = PeerId.generate();
      final published = <int>[];
      plugin.awarenessStream.listen((a) => published.add(a.states.length));

      plugin
        ..onPeerConnected(peer)
        ..onMessage(updateOf(peer));
      expect(plugin.awareness.states.keys, [peer.toString()]);
      expect(client.sentMessages, isEmpty);

      plugin
        ..onPeerDisconnected(peer)
        ..onPeerDisconnected(peer);
      expect(plugin.awareness.states, isEmpty);
      await pumpEventQueue();
      expect(published, [1, 0]);
    });

    test('a query is not answered, and changes nothing', () async {
      plugin.updateLocalState({'cursor': 5});
      client.clearSentMessages();
      final published = <DocumentAwareness>[];
      plugin.awarenessStream.listen(published.add);
      await pumpEventQueue();
      published.clear();

      plugin.onMessage(const AwarenessQueryMessage(documentId: 'doc'));
      await pumpEventQueue();

      expect(client.sentMessages, isEmpty);
      expect(published, isEmpty);
    });

    test('sends the whole local state to each peer that connects', () {
      plugin
        ..updateLocalState({'name': 'Ada'})
        ..updateLocalState({'cursor': 5});
      client.clearSentMessages();

      plugin.onPeerConnected(PeerId.generate());

      final sent = client.sentMessages.single as AwarenessUpdateMessage;
      expect(sent.state.clientId, sessionId);
      expect(sent.state.metadata, {'name': 'Ada', 'cursor': 5});
    });

    test('a send that fails offline leaves no error in the zone', () async {
      final zoneErrors = <Object>[];

      await runZonedGuarded(
        () async {
          client.setShouldThrowOnSendMessage = true;
          plugin
            ..updateLocalState({'cursor': 5})
            ..onPeerConnected(PeerId.generate())
            ..requestState('doc');
          await pumpEventQueue();
        },
        (error, _) => zoneErrors.add(error),
      );

      expect(client.sendAttempts, 3);
      expect(zoneErrors, isEmpty);
      expect(plugin.awareness.states[sessionId]?.metadata['cursor'], 5);
    });

    test('publishes its own update and the full state it receives', () async {
      final published = <Iterable<String>>[];
      plugin.awarenessStream.listen((a) => published.add(a.states.keys));

      plugin
        ..updateLocalState({'cursor': 5})
        ..onMessage(
          serverState({
            'other': const ClientAwareness(clientId: 'other', metadata: {}),
          }),
        );
      await pumpEventQueue();

      expect(published, [
        [sessionId],
        ['other', sessionId],
      ]);
    });

    Iterable<Map<String, dynamic>> sentMetadata() => client.sentMessages
        .cast<AwarenessUpdateMessage>()
        .map((message) => message.state.metadata);

    const window = Duration(milliseconds: 50);

    test('sends the first update at once, then the last one of a burst', () {
      fakeAsync((async) {
        plugin
          ..updateLocalState({'cursor': 1})
          ..updateLocalState({'cursor': 2})
          ..updateLocalState({'cursor': 3});

        expect(sentMetadata(), [
          {'cursor': 1},
        ]);

        async.elapse(window);

        expect(sentMetadata(), [
          {'cursor': 1},
          {'cursor': 3},
        ]);
      });
    });

    test('sends the initial metadata at once, after an update just sent', () {
      fakeAsync((async) {
        final named = ClientAwarenessPlugin(initialMetadata: {'name': 'Ada'});
        MockCRDTSessionClient(
          document: doc,
          author: doc.peerId,
          plugins: [named],
        );

        named
          ..updateLocalState({'cursor': 1})
          ..onConnected();

        final sent = (named.client as MockCRDTSessionClient).sentMessages;
        expect(sent, hasLength(2));
        expect(
          (sent.last as AwarenessUpdateMessage).state.metadata,
          {'cursor': 1, 'name': 'Ada'},
        );
        named.dispose();
      });
    });

    test('an update held back goes with the initial metadata sent meanwhile',
        () {
      fakeAsync((async) {
        final named = ClientAwarenessPlugin(initialMetadata: {'name': 'Ada'});
        final client = MockCRDTSessionClient(
          document: doc,
          author: doc.peerId,
          plugins: [named],
        );

        named
          ..updateLocalState({'cursor': 1})
          ..updateLocalState({'cursor': 2})
          ..onConnected();
        async.elapse(window);

        expect(client.sentMessages, hasLength(3));
        expect(
          (client.sentMessages.last as AwarenessUpdateMessage).state.metadata,
          {'cursor': 2, 'name': 'Ada'},
        );
        named.dispose();
        client.dispose();
      });
    });

    test('an update held back does not go under the id of an old session', () {
      fakeAsync((async) {
        plugin
          ..updateLocalState({'cursor': 1})
          ..updateLocalState({'cursor': 2});
        client.sessionId = 'new-session-id';

        async.elapse(window);

        expect(sentMetadata(), [
          {'cursor': 1},
        ]);
      });
    });

    test('dispose ends the stream and drops the update held back', () {
      fakeAsync((async) {
        var done = false;
        plugin.awarenessStream.listen(null, onDone: () => done = true);
        plugin
          ..updateLocalState({'cursor': 1})
          ..updateLocalState({'cursor': 2})
          ..dispose();

        async.flushMicrotasks();
        expect(done, isTrue);
        expect(async.pendingTimers, isEmpty);
        async.elapse(window);
        expect(client.sentMessages, hasLength(1));
      });
    });
  });

  group('ClientAwarenessPlugin with a server', () {
    test('the clients of a document see each other', () {
      return inFakeTime(() async {
        final room = await _Room.open();
        final a = await room.join();
        final b = await room.join();

        a.plugin.updateLocalState({'x': 0});
        await _settle();

        expect(
          b.plugin.awareness.states[a.id],
          isClientAwareness(
            ClientAwareness(clientId: a.id, metadata: {'x': 0}),
          ),
        );

        b.plugin.updateLocalState({'x': 1});
        a.plugin.updateLocalState({'x': 10});
        await _settle();

        final both = isDocumentAwareness(
          DocumentAwareness(
            documentId: _Room.documentId,
            states: {
              a.id: ClientAwareness(clientId: a.id, metadata: {'x': 10}),
              b.id: ClientAwareness(clientId: b.id, metadata: {'x': 1}),
            },
          ),
        );
        expect(a.plugin.awareness, both);
        expect(b.plugin.awareness, both);

        final answers = <DocumentAwareness>[];
        a.plugin.awarenessStream.listen(answers.add);
        a.plugin.requestState(_Room.documentId);
        await _settle();

        expect(answers.single, both);
        await room.close();
      });
    });

    test('a new session starts again from the initial metadata', () {
      return inFakeTime(() async {
        final room = await _Room.open();
        final b = await room.join();
        final a = await room.join(initialMetadata: {'name': 'Ada'});
        final oldId = a.id;

        expect(b.plugin.awareness.states[oldId]?.metadata, {'name': 'Ada'});

        a.plugin.updateLocalState({'cursor': 5});
        await _settle();
        await a.reconnect();

        expect(a.id, isNot(oldId));
        expect(b.plugin.awareness.states.keys, unorderedEquals([a.id, b.id]));
        expect(b.plugin.awareness.states[a.id]?.metadata, {'name': 'Ada'});
        await room.close();
      });
    });

    for (final metadata in [
      null,
      {'name': 'Ada'},
    ]) {
      test('a reconnected client sees itself once, initial metadata $metadata',
          () {
        return inFakeTime(() async {
          final room = await _Room.open();
          final a = await room.join(initialMetadata: metadata);
          final b = await room.join();
          a.plugin.updateLocalState({'cursor': 5});
          final published = <DocumentAwareness>[];
          a.plugin.awarenessStream.listen(published.add);

          await a.reconnect();

          final states = a.plugin.awareness.states;
          expect(states.keys, unorderedEquals([a.id, b.id]));
          expect(states[a.id]?.metadata, metadata ?? isEmpty);
          expect(published.last, a.plugin.awareness);
          await room.close();
        });
      });
    }

    const longWindow = Duration(seconds: 3);

    test('an update of the new session goes when the old window ends', () {
      return inFakeTime(() async {
        final room = await _Room.open();
        final a = await room.join(throttle: longWindow);
        final b = await room.join();

        a.plugin.updateLocalState({'cursor': 1});
        await a.reconnect();
        a.plugin.updateLocalState({'cursor': 2});
        await Future<void>.delayed(longWindow);

        expect(b.plugin.awareness.states[a.id]?.metadata, {'cursor': 2});
        await room.close();
      });
    });
  });
}

/// Longer than the default throttle window.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 100));

/// A server and the clients of one of its documents.
class _Room {
  _Room._(this._server) : _members = [];

  static const documentId = 'doc';

  static Future<_Room> open() async {
    final registry = InMemoryCRDTServerRegistry();
    await registry.addDocument(documentId);
    final server = CentralSessionHost(
      serverRegistry: registry,
      plugins: [ServerAwarenessPlugin()],
    );
    await server.start();
    return _Room._(server);
  }

  final CentralSessionHost _server;
  final List<_Member> _members;

  Future<_Member> join({
    Map<String, dynamic>? initialMetadata,
    Duration throttle = const Duration(milliseconds: 50),
  }) async {
    final document = CRDTDocument(
      peerId: PeerId.generate(),
      documentId: documentId,
    );
    final connector = InMemoryConnector(accept: _server.acceptConnection);
    final plugin = ClientAwarenessPlugin(
      initialMetadata: initialMetadata,
      throttleDuration: throttle,
    );
    final member = _Member(
      TransportCentralClient(
        document: document,
        author: document.peerId,
        plugins: [plugin],
        connector: connector,
      ),
      plugin,
      connector,
    );
    _members.add(member);
    expect(await member.client.connect(), isTrue);
    await _settle();
    return member;
  }

  Future<void> close() async {
    for (final member in _members) {
      member.client.dispose();
    }
    await _server.dispose();
  }
}

class _Member {
  _Member(this.client, this.plugin, this.connector);

  final TransportCentralClient client;
  final ClientAwarenessPlugin plugin;
  final InMemoryConnector connector;

  String get id => client.sessionId!;

  Future<void> reconnect() async {
    connector.lastLink.breakLink();
    await Future<void>.delayed(
      CentralProtocol.reconnectInterval + const Duration(milliseconds: 100),
    );
    expect(client.connectionStatusValue.isConnected, isTrue);
  }
}
