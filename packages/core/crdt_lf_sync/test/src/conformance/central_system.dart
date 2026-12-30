// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:test/test.dart';

import '../utils/slow_registry.dart';
import '../utils/slow_storage.dart';
import 'server_system.dart';
import 'sync_conformance.dart';

/// The server–client mode, on an in-memory transport.
abstract class CentralSystem<R extends SlowRegistryCalls>
    extends ServerSystem<CentralTestHost> {
  CentralSystem() : _dialsUpToAnswer = {};

  /// The dials of each client up to its last answered handshake, or up to its
  /// last disconnect.
  final Map<SystemClient, int> _dialsUpToAnswer;
  int? _alignedCompactAfter;

  late R registry;

  /// A registry that holds nothing.
  R emptyRegistry();

  @override
  Future<void> open() => start(emptyRegistry());

  /// Starts a new host on [registry].
  Future<void> start(R registry) async {
    this.registry = registry;
    await registry.addDocument(Room.documentId);
    await startHost(
      CentralTestHost(
        serverRegistry: registry,
        maxMessageSize: setup.maxMessageSize,
        messageCodec: setup.joinsFragments ? null : _codecWithoutFragments,
        plugins: [ServerAwarenessPlugin()],
        alignedCompactAfter: _alignedCompactAfter,
      ),
    );
  }

  @override
  CRDTSessionClient createClient(
    CRDTDocument document,
    ClientSetup setup,
    TransportConnector connector,
    ClientAwarenessPlugin awareness,
  ) =>
      TransportCentralClient(
        document: document,
        author: document.peerId,
        connector: connector,
        maxFrameSize: setup.maxFrameSize,
        maxMessageSize: setup.maxMessageSize,
        pingInterval: setup.pingInterval,
        plugins: [awareness],
      );

  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) {
    final client = super.addClient(document, setup);
    final connector = connectors[client]!;
    final session = client.client as CRDTSessionClient;
    String? lastSessionId;
    _dialsUpToAnswer[client] = connector.dials;

    // A handshake that the server answers brings a new session id. A data
    // fault alone proves nothing: a broadcast can come before the answer.
    void readSession() {
      if (session.sessionId != lastSessionId) {
        lastSessionId = session.sessionId;
        _dialsUpToAnswer[client] = connector.dials;
      }
    }

    session.connectionStatus.listen((_) => readSession());
    session.faults.listen((_) => readSession());
    return client;
  }

  @override
  bool hasGivenUp(SystemClient client) =>
      client.client.connectionStatusValue == ConnectionStatus.error &&
      connectors[client]!.dials - _dialsUpToAnswer[client]! >=
          CentralProtocol.maxReconnectAttempts;

  @override
  Future<void> settle() =>
      Future.delayed(CentralProtocol.reconnectInterval * 3);

  @override
  Map<String, Future<void> Function()> get extras => {
        'the server takes an aligned snapshot': () async {
          // The pings tell the server what the clients hold.
          await Future<void>.delayed(Protocol.pingInterval);
          await host.maybeTakeAlignedSnapshot(Room.documentId);
          expect((await read()).snapshot, isNotNull);
        },
      };

  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) {
    if (profile == RandomProfile.hostile) {
      _alignedCompactAfter = [null, 1, 4][random.nextInt(3)];
    }
    return [
      ...super.randomActions(profile, random),
      if (profile == RandomProfile.hostile)
        ...hostileCalls(
          () => registry,
          random,
          slow: RegistryCall.values,
          failing: RegistryCall.values,
          // A registry that throws did not apply the change.
          failingBefore: {RegistryCall.applyChange},
        ),
    ];
  }

  @override
  Future<void> recover() {
    registry.endSlowCalls();
    return super.recover();
  }

  @override
  String toString() => 'alignedCompactAfter: $_alignedCompactAfter';

  @override
  Future<CRDTDocument> read() async {
    final held = (await registry.getDocument(Room.documentId))!;
    return CRDTDocument()
      ..import(snapshot: held.snapshot, changes: held.exportChanges());
  }

  @override
  Future<void> compact() => registry.createSnapshot(Room.documentId);

  @override
  Future<void> restartEmpty() async {
    await host.dispose();
    await start(emptyRegistry());
  }
}

/// A host that tells which sessions it has.
class CentralTestHost extends CentralSessionHost implements TestHost {
  CentralTestHost({
    required super.serverRegistry,
    required super.maxMessageSize,
    required super.messageCodec,
    required super.plugins,
    super.alignedCompactAfter,
  });

  @override
  Iterable<String> get sessionIds => sessions.keys;
}

/// A server that keeps its documents in memory.
class InMemoryCentralSystem extends CentralSystem<SlowRegistry> {
  @override
  SlowRegistry emptyRegistry() => SlowRegistry();

  @override
  Map<String, Future<void> Function()> get extras => {
        ...super.extras,
        'the server restarts on a compacted copy': () async {
          await compact();
          await restart();
        },
      };

  @override
  Future<void> restart() async {
    final held = registry.documents[Room.documentId]!;
    final copy = CRDTDocument(documentId: held.documentId, peerId: held.peerId)
      ..import(snapshot: held.snapshot, changes: held.exportChanges());
    await host.dispose();
    await start(SlowRegistry(documents: {Room.documentId: copy}));
  }
}

/// A server that stores its documents.
class PersistentCentralSystem extends CentralSystem<SlowPersistentRegistry> {
  int? _compactAfter;
  Duration? _idleAfter;

  late SlowStorageBackend _backend;

  @override
  SlowPersistentRegistry emptyRegistry() =>
      _registryOn(_backend = SlowStorageBackend());

  SlowPersistentRegistry _registryOn(SlowStorageBackend backend) =>
      SlowPersistentRegistry(
        backend: backend,
        compactAfter: _compactAfter,
        idleAfter: _idleAfter,
      );

  @override
  Map<String, Future<void> Function()> get extras => {
        ...super.extras,
        'the server restarts on what it stored': () async {
          final before = await read();
          await restart();
          expect(
            (await read()).getVersionVector().toString(),
            before.getVersionVector().toString(),
            reason: 'the server lost what it stored',
          );
        },
        'the server releases the document from memory': release,
      };

  @override
  Future<void> restart() async {
    await host.dispose();
    await start(_registryOn(_backend));
  }

  Future<void> release() => registry.releaseDocument(Room.documentId);

  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) {
    if (profile == RandomProfile.hostile) {
      _compactAfter = random.nextBool() ? 5 : null;
      _idleAfter = random.nextBool() ? const Duration(seconds: 3) : null;
    }
    return [
      ...super.randomActions(profile, random),
      RandomAction('release', () async {
        // A document in use must not be released, and a slow call uses it.
        if (registry.isSlow) {
          return 'not while the registry is slow';
        }
        await release();
        return null;
      }),
      if (profile == RandomProfile.hostile)
        ...hostileCalls(
          () => _backend,
          random,
          slow: StorageCall.values,
          failing: StorageCall.values,
        ),
    ];
  }

  @override
  String toString() => '${super.toString()}, compactAfter: $_compactAfter, '
      'idleAfter: $_idleAfter';

  @override
  Future<void> recover() {
    _backend.endSlowCalls();
    return super.recover();
  }
}

/// The codec of a server from before fragments: it neither declares nor reads
/// the field.
final _codecWithoutFragments = JsonMessageCodec<Message>(
  toJson: (message) => message.toJson()..remove('acceptsFragments'),
  fromJson: (json) {
    json.remove('acceptsFragments');
    return CentralMessage.fromJson(json) ?? Message.fromJson(json);
  },
);
