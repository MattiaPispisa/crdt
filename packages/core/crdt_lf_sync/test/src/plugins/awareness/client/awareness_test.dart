// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/plugins/awareness/client/awareness.dart';
import 'package:crdt_lf_sync/src/plugins/awareness/common/message.dart';
import 'package:crdt_lf_sync/src/plugins/awareness/common/model.dart';
import 'package:test/test.dart';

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
  });
}
