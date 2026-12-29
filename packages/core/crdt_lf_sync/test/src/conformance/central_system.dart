// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:test/test.dart';

import '../utils/in_memory_transport.dart';
import '../utils/slow_calls.dart';
import '../utils/slow_registry.dart';
import '../utils/slow_storage.dart';
import 'sync_conformance.dart';

/// The server–client mode, on an in-memory transport.
abstract class CentralSystem<R extends SlowRegistryCalls> extends SyncSystem
    implements SyncServer {
  CentralSystem()
      : connectors = {},
        _setup = const ServerSetup();

  /// The connector of each client still open.
  final Map<SystemClient, InMemoryConnector> connectors;
  ServerSetup _setup;
  int? _alignedCompactAfter;

  late R registry;
  late CentralTestHost host;

  /// A registry that holds nothing.
  R emptyRegistry();

  /// Replaces the server with one that holds what this one held.
  Future<void> restart();

  /// What [document] is synced through: a broken system changes it.
  TransportConnector wire(CRDTDocument document, InMemoryConnector connector) =>
      connector;

  @override
  Future<void> open() => start(emptyRegistry());

  /// Starts a new host on [registry].
  Future<void> start(R registry) async {
    this.registry = registry;
    await registry.addDocument(Room.documentId);
    host = CentralTestHost(
      serverRegistry: registry,
      maxMessageSize: _setup.maxMessageSize,
      messageCodec: _setup.joinsFragments ? null : _codecWithoutFragments,
      plugins: [ServerAwarenessPlugin()],
      alignedCompactAfter: _alignedCompactAfter,
    );
    await host.start();
  }

  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) {
    final sent = FrameLog();
    final received = FrameLog();
    final connector = InMemoryConnector(
      accept: (connection) => host.acceptConnection(connection),
      onLocalSend: sent.add,
      onRemoteSend: received.add,
      sendDelay: setup.sendDelay,
    );
    final awareness = ClientAwarenessPlugin();
    final client = SystemClient(
      TransportCentralClient(
        document: document,
        author: document.peerId,
        connector: wire(document, connector),
        maxFrameSize: setup.maxFrameSize,
        maxMessageSize: setup.maxMessageSize,
        pingInterval: setup.pingInterval,
        plugins: [awareness],
      ),
      awareness: awareness,
      sent: sent,
      received: received,
    );
    connectors[client] = connector;
    return client;
  }

  @override
  Future<void> goOffline(SystemClient client) {
    connectors[client]!.reachable = false;
    return _drop(client);
  }

  @override
  void goOnline(SystemClient client) => connectors[client]!.reachable = true;

  @override
  Future<void> cut(SystemClient client) => _drop(client);

  Future<void> _drop(SystemClient client) async =>
      connectors[client]!.links.lastOrNull?.drop();

  @override
  void close(SystemClient client) {
    connectors.remove(client);
    client.client.dispose();
  }

  @override
  Future<void> settle() =>
      Future.delayed(CentralProtocol.reconnectInterval * 3);

  @override
  SyncPart<SyncServer> get server => Supported(this);

  @override
  SyncPart<void Function(SystemClient client)> get compactClient =>
      Supported((client) => client.client.document.takeSnapshot());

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
  Map<String, void Function()> get extraChecks => {
        'the server has one session per client': () => expect(
              host.sessionIds,
              unorderedEquals([
                for (final SystemClient(:client) in connectors.keys)
                  if ((client as TransportCentralClient).sessionId
                      case final id?)
                    id,
              ]),
            ),
      };

  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) {
    T pick<T>(List<T> choices) => choices[random.nextInt(choices.length)];
    if (profile == RandomProfile.hostile) {
      _alignedCompactAfter = pick([null, 1, 4]);
    }
    return [
      RandomAction('sync request', () {
        final client = pick(connectors.keys.toList()).client;
        unawaited((client as TransportCentralClient).requestSync());
        return '${client.author}';
      }),
      RandomAction('server restart', () async {
        await restart();
        return null;
      }),
      if (profile == RandomProfile.hostile)
        ...hostileCalls(
          () => registry,
          random,
          slow: RegistryCall.values,
          failing: RegistryCall.values,
        ),
    ];
  }

  /// Makes a [slow] call of [calls] take time, or the next [failing] one fail.
  List<RandomAction> hostileCalls<C extends Enum>(
    SlowCalls<C> Function() calls,
    Random random, {
    required List<C> slow,
    required List<C> failing,
  }) =>
      [
        RandomAction('slow $C', () {
          final call = slow[random.nextInt(slow.length)];
          final delay = Duration(milliseconds: 20 << random.nextInt(5));
          final hooks = random.nextBool() ? calls().before : calls().after;
          hooks[call] = () => Future<void>.delayed(delay);
          return '${call.name} $delay';
        }),
        RandomAction('failing $C', () {
          final call = failing[random.nextInt(failing.length)];
          // A registry that throws did not apply the change.
          final before = random.nextBool() || call == RegistryCall.applyChange;
          final hooks = before ? calls().before : calls().after;
          SlowCalls.once(hooks, call, () => throw const PlannedFailure());
          return '${call.name} ${before ? 'before' : 'after'}';
        }),
      ];

  @override
  Future<bool> recover() async {
    registry.endSlowCalls();
    // The server closes a session 10 s after a failure.
    await Future<void>.delayed(const Duration(seconds: 11));
    return false;
  }

  @override
  String toString() => 'alignedCompactAfter: $_alignedCompactAfter';

  @override
  Future<void> dispose() => host.dispose();

  @override
  void setUp(ServerSetup setup) => _setup = setup;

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
class CentralTestHost extends CentralSessionHost {
  CentralTestHost({
    required super.serverRegistry,
    required super.maxMessageSize,
    required super.messageCodec,
    required super.plugins,
    super.alignedCompactAfter,
  });

  Iterable<String> get sessionIds => sessions.keys;
}

/// A server that keeps its documents in memory.
class InMemoryCentralSystem extends CentralSystem<SlowRegistry> {
  @override
  SlowRegistry emptyRegistry() => SlowRegistry();

  @override
  Future<void> restart() async {
    final held = registry.documents[Room.documentId]!;
    final snapshot = held.snapshot;
    final copy = CRDTDocument(documentId: held.documentId, peerId: held.peerId)
      ..import(snapshot: snapshot, changes: held.exportChanges());
    await host.dispose();
    await start(
      SlowRegistry(
        documents: {Room.documentId: copy},
        snapshots: {if (snapshot != null) Room.documentId: snapshot},
      ),
    );
  }
}

/// A server that stores its documents.
class PersistentCentralSystem extends CentralSystem<SlowPersistentRegistry> {
  PersistentCentralSystem() : _lostWrite = false;

  int? _compactAfter;
  Duration? _idleAfter;

  /// Whether the last write of a released document failed: it is lost, and
  /// the clients that wrote it stay connected.
  bool _lostWrite;
  late SlowStorageBackend _backend;

  @override
  SlowPersistentRegistry emptyRegistry() =>
      _registryOn(_backend = SlowStorageBackend());

  SlowPersistentRegistry _registryOn(SlowStorageBackend backend) =>
      SlowPersistentRegistry(
        backend: backend,
        compactAfter: _compactAfter,
        idleAfter: _idleAfter,
        onError: (_, __) => _lostWrite |= registry.isReleasing,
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
  Future<bool> recover() async {
    _backend.endSlowCalls();
    return await super.recover() || _lostWrite;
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
