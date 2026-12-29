// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:persistence_conformance/persistence_conformance.dart';
import 'package:test/test.dart';

import '../utils/in_memory_transport.dart';
import 'sync_conformance.dart';

/// The server–client mode, on an in-memory transport.
abstract class CentralSystem<R extends CRDTServerRegistry> extends SyncSystem
    implements SyncServer {
  CentralSystem()
      : connectors = {},
        _setup = const ServerSetup();

  /// The connector of each client still open.
  final Map<SystemClient, InMemoryConnector> connectors;
  ServerSetup _setup;
  late R registry;
  late CentralTestHost host;

  /// A registry that holds nothing.
  R emptyRegistry();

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
    );
    await host.start();
  }

  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) {
    final sent = <List<int>>[];
    final received = <List<int>>[];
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
  Future<void> goOffline(SystemClient client) =>
      connectors[client]!.goOffline();

  @override
  void goOnline(SystemClient client) => connectors[client]!.reachable = true;

  @override
  Future<void> cut(SystemClient client) => connectors[client]!.lastLink.drop();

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
  });

  Iterable<String> get sessionIds => sessions.keys;
}

/// A server that keeps its documents in memory.
class InMemoryCentralSystem extends CentralSystem<InMemoryCRDTServerRegistry> {
  @override
  InMemoryCRDTServerRegistry emptyRegistry() => InMemoryCRDTServerRegistry();
}

/// A server that stores its documents.
class PersistentCentralSystem extends CentralSystem<PersistentServerRegistry> {
  @override
  PersistentServerRegistry emptyRegistry() =>
      PersistentServerRegistry(backend: InMemoryStorageBackend());

  @override
  Map<String, Future<void> Function()> get extras => {
        ...super.extras,
        'the server restarts on what it stored': restart,
        'the server releases the document from memory': release,
      };

  Future<void> restart() async {
    final before = await read();
    await host.dispose();
    await start(PersistentServerRegistry(backend: registry.backend));
    expect(
      (await read()).getVersionVector().toString(),
      before.getVersionVector().toString(),
      reason: 'the server lost what it stored',
    );
  }

  Future<void> release() => registry.releaseDocument(Room.documentId);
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
