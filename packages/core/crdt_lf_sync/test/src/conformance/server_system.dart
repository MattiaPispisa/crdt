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
import 'sync_conformance.dart';

/// A host that tells which sessions it has.
abstract interface class TestHost implements CRDTSyncServer {
  Iterable<String> get sessionIds;

  void acceptConnection(TransportConnection connection);
}

/// A mode whose clients meet through a server, on an in-memory transport.
abstract class ServerSystem<H extends TestHost> extends SyncSystem
    implements SyncServer {
  ServerSystem()
      : connectors = {},
        setup = const ServerSetup();

  /// The connector of each client still open.
  final Map<SystemClient, InMemoryConnector> connectors;
  ServerSetup setup;
  late H host;

  /// Replaces the server with one that holds what this one held.
  Future<void> restart();

  /// A client of [document] on [connector].
  CRDTSessionClient createClient(
    CRDTDocument document,
    ClientSetup setup,
    TransportConnector connector,
    ClientAwarenessPlugin awareness,
  );

  /// What [document] is synced through: a broken system changes it.
  TransportConnector wire(CRDTDocument document, InMemoryConnector connector) =>
      connector;

  Future<void> startHost(H host) {
    this.host = host;
    return host.start();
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
      createClient(document, setup, wire(document, connector), awareness),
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
    return drop(client);
  }

  @override
  void goOnline(SystemClient client) => connectors[client]!.reachable = true;

  @override
  Future<void> cut(SystemClient client) => drop(client);

  /// Ends the last connection of [client], if any.
  Future<void> drop(SystemClient client) async =>
      connectors[client]?.links.lastOrNull?.drop();

  @override
  void close(SystemClient client) {
    connectors.remove(client);
    client.client.dispose();
  }

  @override
  SyncPart<SyncServer> get server => Supported(this);

  @override
  SyncPart<void Function(SystemClient client)> get compactClient =>
      Supported((client) => client.client.document.takeSnapshot());

  @override
  Map<String, void Function()> get extraChecks => {
        'the server has one session per client': () => expect(
              host.sessionIds,
              unorderedEquals([
                for (final SystemClient(:client) in connectors.keys)
                  if ((client as CRDTSessionClient).sessionId case final id?)
                    id,
              ]),
            ),
      };

  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) => [
        RandomAction('sync request', () {
          final clients = connectors.keys.toList();
          final client = clients[random.nextInt(clients.length)].client;
          unawaited((client as CRDTSessionClient).requestSync());
          return '${client.author}';
        }),
        RandomAction('server restart', () async {
          await restart();
          return null;
        }),
      ];

  /// Makes a [slow] call of [calls] take time, or the next [failing] one fail:
  /// one of [failingBefore] does nothing then.
  List<RandomAction> hostileCalls<C extends Enum>(
    SlowCalls<C> Function() calls,
    Random random, {
    required List<C> slow,
    required List<C> failing,
    Set<C> failingBefore = const {},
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
          final before = random.nextBool() || failingBefore.contains(call);
          final hooks = before ? calls().before : calls().after;
          SlowCalls.once(hooks, call, () => throw const PlannedFailure());
          return '${call.name} ${before ? 'before' : 'after'}';
        }),
      ];

  @override
  String? whyNoSnapshotOf(SystemClient client) => null;

  @override
  String? get whyNotEmpty => null;

  @override
  Snapshot? finalSnapshotFor(SystemClient client) => null;

  @override
  Future<bool> recover() async {
    // The server closes a session 10 s after a failure.
    await Future<void>.delayed(const Duration(seconds: 11));
    return false;
  }

  @override
  Future<void> dispose() => host.dispose();

  @override
  void setUp(ServerSetup setup) => this.setup = setup;
}
