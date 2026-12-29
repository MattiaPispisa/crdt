// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:crdt_lf_sync/relay_server.dart';
import 'package:test/test.dart';

import '../../../utils/fake_connection.dart';
import '../../../utils/original_fault.dart';
import '../../../utils/scripted_connector.dart';
import '../../../utils/wire.dart';

void main() {
  // An unhandled error in the zone fails each of these tests.
  group('ServerAwarenessPlugin', () {
    late OriginalFault fault;
    late ServerAwarenessPlugin plugin;
    late RelaySessionHost host;
    late List<ServerEvent> errors;

    setUp(() {
      fault = OriginalFault();
      plugin = ServerAwarenessPlugin();
      host = RelaySessionHost(plugins: [plugin]);
      errors = [];
      host.serverEvents.where((e) => e.error != null).listen(errors.add);
    });

    tearDown(() => host.dispose());

    Future<void> say(
      FakeTransportConnection connection,
      Message message,
    ) async {
      connection.receive(wireCodec.encode(message)!);
      await pumpEventQueue();
    }

    Future<FakeTransportConnection> join(
      String sessionId, {
      String documentId = 'doc',
      FakeTransportConnection? custom,
    }) async {
      final connection = custom ?? FakeTransportConnection();
      host.acceptConnection(connection, sessionId: sessionId);
      await say(
        connection,
        RelayHelloMessage(documentId: documentId, author: PeerId.generate()),
      );
      return connection;
    }

    /// The awareness messages sent to [connection] since the last call.
    List<Map<String, dynamic>> takeSent(FakeTransportConnection connection) {
      final sent = [
        for (final message in connection.sent.messages(plugin.messageCodec))
          message.toJson(),
      ];
      connection.sent.clear();
      return sent;
    }

    AwarenessUpdateMessage update(
      String clientId, [
      Map<String, dynamic> metadata = const {},
    ]) =>
        AwarenessUpdateMessage(
          documentId: 'doc',
          state: ClientAwareness(clientId: clientId, metadata: metadata),
        );

    AwarenessStateMessage state(Map<String, Map<String, dynamic>> clients) =>
        AwarenessStateMessage(
          documentId: 'doc',
          awareness: DocumentAwareness(
            documentId: 'doc',
            states: {
              for (final MapEntry(:key, :value) in clients.entries)
                key: ClientAwareness(clientId: key, metadata: value),
            },
          ),
        );

    test('a client that joins gets the whole state, the others its entry',
        () async {
      final a = await join('a');
      await say(a, update('a', {'name': 'Ada'}));
      final other = await join('c', documentId: 'other');
      takeSent(a);
      takeSent(other);

      final b = await join('b');

      expect(takeSent(b), [
        state({
          'a': {'name': 'Ada'},
          'b': {},
        }).toJson(),
      ]);
      expect(takeSent(a), [update('b').toJson()]);
      expect(takeSent(other), isEmpty);
    });

    test('an update reaches the others in the document, not its sender',
        () async {
      final a = await join('a');
      final b = await join('b');
      final c = await join('c');
      final other = await join('d', documentId: 'other');
      final all = [a, b, c, other]..forEach(takeSent);

      final moved = update('a', {'cursor': 1});
      await say(a, moved);

      expect(all.map(takeSent), [
        isEmpty,
        [moved.toJson()],
        [moved.toJson()],
        isEmpty,
      ]);
    });

    test('a client that leaves goes out of the state of the others', () async {
      final a = await join('a');
      final b = await join('b');
      final other = await join('c', documentId: 'other');
      final all = [a, b, other]..forEach(takeSent);

      await b.peerCloses();
      await pumpEventQueue();

      expect(all.map(takeSent), [
        [
          state({'a': {}}).toJson(),
        ],
        isEmpty,
        isEmpty,
      ]);
      expect(errors, isEmpty);
    });

    test('no state goes out once the last client of a document has left',
        () async {
      final registry = InMemoryCRDTServerRegistry();
      await registry.addDocument('doc');
      final plugin = ServerAwarenessPlugin();
      final server =
          CentralSessionHost(serverRegistry: registry, plugins: [plugin]);
      addTearDown(server.dispose);
      // Asks for the status and never joins: it gets what is broadcast.
      final watcher = FakeTransportConnection();
      server.acceptConnection(watcher, sessionId: 'watcher');
      await say(watcher, const DocumentStatusRequestMessage(documentId: 'doc'));
      final a = FakeTransportConnection();
      server.acceptConnection(a, sessionId: 'a');
      await say(
        a,
        HandshakeRequestMessage(
          documentId: 'doc',
          author: PeerId.generate(),
          versionVector: VersionVector({}),
        ),
      );
      watcher.sent.clear();

      await a.peerCloses();
      await pumpEventQueue();
      await say(watcher, const AwarenessQueryMessage(documentId: 'doc'));

      expect(watcher.sent.messages(plugin.messageCodec), isEmpty);
    });

    test('an update that names another client changes nothing', () async {
      final a = await join('a');
      final b = await join('b');
      await say(b, update('b', {'name': 'Bob'}));
      final gone = await join('gone');
      await gone.peerCloses();
      await pumpEventQueue();
      final all = [a, b]..forEach(takeSent);

      await say(a, update('b', {'name': 'forged'}));
      await say(a, update('gone', {'name': 'forged'}));

      expect(all.map(takeSent), everyElement(isEmpty));
      final c = await join('c');
      expect(takeSent(c), [
        state({
          'a': {},
          'b': {'name': 'Bob'},
          'c': {},
        }).toJson(),
      ]);
      expect(errors, isEmpty);
    });

    test('a document keeps the state while one of its clients stays', () async {
      final a = await join('a');
      final b = await join('b');
      await say(b, update('b', {'name': 'Bob'}));
      await a.peerCloses();
      await pumpEventQueue();

      final c = await join('c');

      expect(takeSent(c), [
        state({
          'b': {'name': 'Bob'},
          'c': {},
        }).toJson(),
      ]);
    });

    test('a query is answered to its sender alone', () async {
      final a = await join('a');
      final b = await join('b');
      await say(a, update('a', {'cursor': 1}));
      final all = [a, b]..forEach(takeSent);

      await say(a, const AwarenessQueryMessage(documentId: 'doc'));

      expect(all.map(takeSent), [
        [
          state({
            'a': {'cursor': 1},
            'b': {},
          }).toJson(),
        ],
        isEmpty,
      ]);
    });

    for (final (:name, :documentId) in [
      (name: 'in another document', documentId: 'other'),
      (name: 'that has not joined', documentId: null),
    ]) {
      Future<FakeTransportConnection> stranger() async {
        if (documentId != null) {
          return join('s', documentId: documentId);
        }
        final connection = FakeTransportConnection();
        host.acceptConnection(connection, sessionId: 's');
        return connection;
      }

      test('a query from a session $name is not answered', () async {
        await join('a');
        final s = await stranger();
        takeSent(s);

        await say(s, const AwarenessQueryMessage(documentId: 'doc'));

        expect(takeSent(s), isEmpty);
      });

      test('an update from a session $name is ignored', () async {
        final a = await join('a');
        await say(a, update('a', {'name': 'Ada'}));
        final s = await stranger();
        takeSent(a);

        await say(s, update('s', {'name': 'uninvited'}));
        expect(takeSent(a), isEmpty);

        await say(a, const AwarenessQueryMessage(documentId: 'doc'));
        expect(takeSent(a), [
          state({
            'a': {'name': 'Ada'},
          }).toJson(),
        ]);
      });
    }

    test('a state from a client is ignored', () async {
      final a = await join('a');
      final b = await join('b');
      final all = [a, b]..forEach(takeSent);

      await say(
        a,
        state({
          'b': {'name': 'forged'},
        }),
      );
      expect(all.map(takeSent), everyElement(isEmpty));

      await say(a, const AwarenessQueryMessage(documentId: 'doc'));
      expect(takeSent(a), [
        state({'a': {}, 'b': {}}).toJson(),
      ]);
    });

    test('the state sent on a join leaves no unhandled error', () async {
      await join('a', custom: FakeTransportConnection()..sendFault = fault);

      expect(errors, isNotEmpty);
      expect(errors, everyElement(fault.isCarried));
    });

    test('the answer to a query leaves no unhandled error', () async {
      final connection = await join('a');
      connection.sendFault = fault;
      await say(connection, const AwarenessQueryMessage(documentId: 'doc'));

      expect(errors.single, fault.isCarried);
    });

    test('an update sent until after dispose leaves no unhandled error',
        () async {
      final connection = await join('a');
      final slow = await join('b');
      takeSent(slow);
      final gate = slow.gate = Completer<void>();

      await say(connection, update('a'));
      expect(takeSent(slow), [update('a').toJson()]);

      await host.dispose();
      gate.complete();
      await pumpEventQueue();

      expect(errors, isEmpty);
    });
  });
}
