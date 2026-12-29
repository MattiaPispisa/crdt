// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_lf_sync/relay_server.dart';
import 'package:test/test.dart';

import '../utils/slow_calls.dart';
import '../utils/slow_store.dart';
import '../utils/wire.dart';
import 'server_system.dart';
import 'sync_conformance.dart';

/// The relay mode, on an in-memory transport.
class RelaySystem extends ServerSystem<RelayTestHost> {
  RelaySystem() : _changes = {};

  static const _reconnectMaxDelay = Duration(seconds: 2);

  int? _compactAfter;

  /// Every change a client made.
  final Set<OperationId> _changes;
  late SlowStore store;
  late _Compaction _compaction;

  @override
  Future<void> open() => start(SlowStore());

  /// Starts a new host on [store].
  Future<void> start(SlowStore store) {
    this.store = store;
    _compaction = _Compaction(_compactAfter);
    return startHost(
      RelayTestHost(
        store: store,
        compaction: _compaction,
        maxMessageSize: setup.maxMessageSize,
        messageCodec: setup.joinsFragments ? null : _codecWithoutFragments,
        plugins: [ServerAwarenessPlugin()],
      ),
    );
  }

  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) {
    document.localChanges.listen((change) => _changes.add(change.id));
    return super.addClient(document, setup);
  }

  @override
  RelayClient createClient(
    CRDTDocument document,
    ClientSetup setup,
    TransportConnector connector,
    ClientAwarenessPlugin awareness,
  ) =>
      TransportRelayClient(
        document: document,
        author: document.peerId,
        connector: connector,
        maxFrameSize: setup.maxFrameSize,
        maxMessageSize: setup.maxMessageSize,
        pingInterval: setup.pingInterval,
        reconnectMaxDelay: _reconnectMaxDelay,
        reconnectJitter: Duration.zero,
        plugins: [awareness],
      );

  @override
  Future<void> settle() => Future.delayed(_reconnectMaxDelay * 1.5);

  @override
  Map<String, Future<void> Function()> get extras => {
        'the relay restarts on what it stored': restart,
      };

  @override
  Map<String, void Function()> get extraChecks => {
        ...super.extraChecks,
        'a connected client waits only for the ack of a refused change': () {
          for (final SystemClient(:client, :received) in connectors.keys) {
            if (client.connectionStatusValue == ConnectionStatus.connected) {
              expect(
                (client as RelayClient).pendingChangesCount > 0,
                received.messages(_codec).any(
                      (message) =>
                          message is ErrorMessage &&
                          message.code == Protocol.errorMessageTooLarge,
                    ),
                reason: '${client.pendingChangesCount} changes wait',
              );
            }
          }
        },
      };

  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) {
    if (profile == RandomProfile.hostile) {
      _compactAfter = [null, 1, 4, 10][random.nextInt(4)];
    }
    return [
      ...super.randomActions(profile, random),
      RandomAction('cut before the next ack', () {
        final client = connectors.keys.elementAt(
          random.nextInt(connectors.length),
        );
        SlowCalls.once(store.after, StoreCall.append, () => drop(client));
        return '${client.client.document.peerId}';
      }),
      if (profile == RandomProfile.hostile)
        ...hostileCalls(
          () => store,
          random,
          slow: StoreCall.values,
          failing: StoreCall.values,
          // A store that throws did not save the changes.
          failingBefore: {StoreCall.append},
        ),
    ];
  }

  /// The documentation asks an app for this.
  @override
  String? whyNoSnapshotOf(SystemClient client) =>
      (client.client as RelayClient).pendingChangesCount > 0
          ? 'changes wait for their ack'
          : null;

  /// A client stops when the relay lacks the last change of an author in its
  /// snapshot, and its history too. It does not see an older one that both
  /// lack.
  @override
  String? get whyNotEmpty =>
      connectors.keys.any((client) => _hidesLoss(client.client.document))
          ? 'a client cannot tell what it lacks'
          : null;

  bool _hidesLoss(CRDTDocument document) {
    final history = {for (final change in document.exportChanges()) change.id};
    final pruned = document.snapshot?.versionVector;
    return document.getVersionVector().entries.any((last) {
      final MapEntry(key: author, value: clock) = last;
      final checked = pruned?[author] ?? clock;
      return history.contains(OperationId(author, checked)) &&
          _changes.any(
            (id) =>
                id.peerId == author &&
                id.hlc.compareTo(clock) < 0 &&
                !history.contains(id),
          );
    });
  }

  @override
  Snapshot? finalSnapshotFor(SystemClient client) {
    final last = client.received
        .messages(_codec)
        .whereType<RelayWelcomeMessage>()
        .lastOrNull;
    return _snapshotOf(last?.snapshot);
  }

  @override
  Future<bool> recover() {
    store.endSlowCalls();
    return super.recover();
  }

  @override
  String toString() => 'compactAfter: $_compactAfter';

  @override
  Future<CRDTDocument> read() async {
    final snapshot = await store.getSnapshot(Room.documentId);
    final log = await store.readLog(Room.documentId);
    final changes = [
      for (final entry in log) Change.fromBytes(base64Decode(entry.blob)),
    ];
    return CRDTDocument()
      ..import(
        snapshot: _snapshotOf(snapshot?.blob),
        // A log can hold a change twice.
        changes:
            {for (final change in changes) change.id: change}.values.toList(),
      );
  }

  static Snapshot? _snapshotOf(String? blob) =>
      blob == null ? null : Snapshot.fromBytes(base64Decode(blob));

  /// Asks a client for a snapshot: the first one that gets an answer.
  @override
  Future<void> compact() async {
    _compaction.asksNext = true;
    for (final SystemClient(:client) in connectors.keys) {
      if (client.connectionStatusValue == ConnectionStatus.connected) {
        return (client as RelayClient).requestSync();
      }
    }
  }

  @override
  Future<void> restart() async {
    await host.dispose();
    await start(store);
  }

  @override
  Future<void> restartEmpty() async {
    await host.dispose();
    await start(SlowStore());
  }
}

/// A host that tells which sessions it has.
class RelayTestHost extends RelaySessionHost implements TestHost {
  RelayTestHost({
    required super.store,
    required super.compaction,
    required super.maxMessageSize,
    required super.messageCodec,
    required super.plugins,
  });

  @override
  Iterable<String> get sessionIds => sessions.keys;
}

/// Asks for a snapshot also when a test wants one.
class _Compaction extends RelayCompactionCoordinator {
  _Compaction(int? logCompactThreshold)
      : asksNext = false,
        super(
          logCompactThreshold: logCompactThreshold,
          retryInterval: const Duration(seconds: 2),
        );

  /// Whether to ask at the next answer about a log that is not empty.
  bool asksNext;

  @override
  bool shouldCompact(String roomId, int logLength) {
    final asks = asksNext && logLength > 0;
    if (asks) {
      asksNext = false;
    }
    return super.shouldCompact(roomId, logLength) || asks;
  }
}

final _codec = JsonMessageCodec<Message>(
  toJson: (message) => message.toJson(),
  fromJson: (json) => RelayMessage.fromJson(json) ?? Message.fromJson(json),
);

/// The codec of a relay from before fragments: it neither declares nor reads
/// the field.
final _codecWithoutFragments = JsonMessageCodec<Message>(
  toJson: (message) => message.toJson()..remove('acceptsFragments'),
  fromJson: (json) {
    json.remove('acceptsFragments');
    return RelayMessage.fromJson(json) ?? Message.fromJson(json);
  },
);
