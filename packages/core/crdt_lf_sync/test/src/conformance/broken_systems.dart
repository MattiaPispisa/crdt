// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Systems that break one part of a sync mode each.
///
/// **These tests are meant to fail.** The file has no `_test` suffix, so
/// `dart test` never picks it up on its own: `conformance_test.dart` runs it
/// in a subprocess and checks what goes red.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';

import '../utils/in_memory_transport.dart';
import '../utils/slow_registry.dart';
import 'central_system.dart';
import 'peer_system.dart';
import 'relay_system.dart';
import 'server_system.dart';
import 'sync_conformance.dart';

/// Every broken system, by what is wrong with it.
final brokenSystems = <String, SyncSystem Function()>{
  'loses a change that crosses another': _LosesCrossing.new,
  'loses the edits of an offline client': () => _LosesEdits(_LastEnd.offline),
  'loses the edits of a cut connection': () => _LosesEdits(_LastEnd.cut),
  'loses the edits of a client that left': () => _LosesEdits(_LastEnd.left),
  'loses the edits a client opens with': () => _LosesEdits(_LastEnd.none),
  'serves no history to a new client': _ServesNoHistory.new,
  'loses the deletions': _LosesDeletions.new,
  'forgets a deletion it made itself': _ForgetsOwnDeletion.new,
  'loses a fragment': _LosesFragment.new,
  'keeps the session of a client that left often': _KeepsSessions.new,
  'loses the title': _LosesTitle.new,
  'keeps no title on the server': _KeepsNoTitle.new,
  'loses the presence': _LosesPresence.new,
  'reports a fault for nothing': _FaultsForNothing.new,
  'swaps two characters': () => _ReplacesCharacters(_swapped),
  'shows a character twice': () => _ReplacesCharacters(_mAsN),
  'keeps a character twice on the server': () => _KeepsReplaced(_mAsN),
  'keeps two characters swapped on the server': () => _KeepsReplaced(_swapped),
  'loses the snapshots': _LosesSnapshots.new,
  'claims to hold every change': _ClaimsEverything.new,
  'leaves a stopped client without a state': _LeavesStopped.new,
  'joins fragments but says it does not': _AlwaysJoinsFragments.new,
  'sends no ping': _SendsNoPing.new,
  'has no limit on the server': _UnlimitedServer.new,
  'has no limit on the client': _UnlimitedClient.new,
  'stays down after a restart': _StaysDown.new,
  'deletes a document it releases': _DeletesReleased.new,
  'has no server': _HasNoServer.new,
  'loses an ack of the relay': _LosesAck.new,
  'has a relay that stays down after a restart': _RelayStaysDown.new,
  'has a signaling host that stays down after a restart':
      _SignalingStaysDown.new,
  'has peers that keep a dead link': () =>
      PeerSystem(pingTimeout: const Duration(days: 1)),
  'has peers that wait for a dial without end': () =>
      PeerSystem(dialTimeout: const Duration(days: 1)),
};

/// Every system that is broken in the random runs, by what is wrong with it.
final brokenInRandomRuns = <String, SyncSystem Function()>{
  'acts at random': _ActsAtRandom.new,
  'deletes a character': _DeletesCharacter.new,
  'brings a deleted character back': _RestoresCharacter.new,
  'takes a snapshot in a quiet run': _TakesQuietSnapshot.new,
  'loses the changes for the last client': _LosesLiveChanges.new,
  'writes a character again': _RepeatsCharacter.new,
  'asks for a lost change without end': _LosesOnEveryTry.new,
  'keeps the session of a client that left': () => _KeepsSessions(after: 2),
  'reports no fault': _ReportsNoFault.new,
  'reports the wrong kind of fault': _ReportsWrongKind.new,
  'forgets what it holds': _ForgetsHeld.new,
  'makes up a concurrent snapshot': _MakesUpSnapshot.new,
  'has no server': _HasNoServer.new,
  'has clients that stop at the first loss': _StopsAtLoss.new,
  'has relay clients that stop at the first loss': _RelayStopsAtLoss.new,
  'has peers that stop at the first loss': _PeerStopsAtLoss.new,
  'has a relay that keeps the session of a client that left': () =>
      _RelayKeepsSessions(after: 1),
  'has a relay that forgets what it holds': _RelayForgetsHeld.new,
  'has a relay that makes up a concurrent snapshot': _RelayMakesUpSnapshot.new,
  'has a relay that claims to hold what a client pruned':
      _RelayClaimsPruned.new,
  'has peers that forget who left for good': _PeersForgetGone.new,
  'has two peers that never hear each other': _PeersApart.new,
  'has peers that report the wrong kind of fault': _PeersReportWrongKind.new,
  'has peers that prune': _PeersPrune.new,
};

void main() {
  brokenSystems.forEach(runScenarios);
  brokenInRandomRuns.forEach(
    (name, create) => runRandomSyncs(name, create, seeds: 8),
  );
}

/// Changes the messages between the clients and the server.
mixin _Tampering<H extends TestHost> on ServerSystem<H> {
  /// What arrives of [message], [sent] by [client] or for it.
  Message? change(_Wire client, Message message, {required bool sent}) =>
      message;

  @override
  TransportConnector wire(
    CRDTDocument document,
    InMemoryConnector connector,
  ) =>
      _Wire(document, connector, change);
}

class _Tampered extends InMemoryCentralSystem with _Tampering {}

class _TamperedRelay extends RelaySystem with _Tampering {}

/// Reads and writes the messages of every mode and of the awareness.
final _codec = JsonMessageCodec<Message>(
  toJson: (message) => message.toJson(),
  fromJson: (json) =>
      AwarenessMessage.fromJson(json) ??
      CentralMessage.fromJson(json) ??
      RelayMessage.fromJson(json) ??
      PeerMessage.fromJson(json) ??
      Message.fromJson(json),
);

/// The frames to send for [data], once [change] saw its message.
List<List<int>> _pass(
  List<int> data,
  Message? Function(Message message) change,
) {
  final message = FrameFragmenter.isFragment(data) ? null : _codec.decode(data);
  if (message == null) {
    return [data];
  }
  final changed = change(message);
  return [
    if (identical(changed, message))
      data
    else if (changed != null)
      _codec.encode(changed)!,
  ];
}

/// One client's connections, with [change] between it and the server.
class _Wire implements TransportConnector {
  _Wire(this.document, this.connector, this.change);

  final CRDTDocument document;
  final InMemoryConnector connector;
  final Message? Function(
    _Wire client,
    Message message, {
    required bool sent,
  }) change;

  @override
  Future<TransportConnection> connect() async =>
      _WireConnection(await connector.connect(), pass);

  /// The frames to send for [data].
  List<List<int>> pass(List<int> data, {required bool sent}) =>
      _pass(data, (message) => change(this, message, sent: sent));
}

class _WireConnection implements TransportConnection {
  _WireConnection(this._inner, this._pass);

  final TransportConnection _inner;
  final List<List<int>> Function(List<int> data, {required bool sent}) _pass;

  @override
  Stream<List<int>> get incoming =>
      _inner.incoming.expand((data) => _pass(data, sent: false));

  @override
  bool get isConnected => _inner.isConnected;

  @override
  Future<void> send(List<int> data) async {
    for (final frame in _pass(data, sent: true)) {
      await _inner.send(frame);
    }
  }

  @override
  Future<void> close() => _inner.close();
}

/// [message] with another [snapshot], [changes] or [version].
Message _served(
  Message message, {
  Snapshot? Function(Snapshot? snapshot)? snapshot,
  List<Change>? Function(List<Change>? changes)? changes,
  VersionVector? version,
}) {
  if (message is! HandshakeResponseMessage) {
    return message;
  }
  return HandshakeResponseMessage(
    documentId: message.documentId,
    sessionId: message.sessionId,
    versionVector: version ?? message.versionVector,
    snapshot: snapshot == null ? message.snapshot : snapshot(message.snapshot),
    changes: changes == null ? message.changes : changes(message.changes),
    acceptsFragments: message.acceptsFragments,
  );
}

OperationEnvelope _operationOf(Change change) =>
    OperationEnvelopeCodec.decode(change.payloadBytes());

bool _isDeletion(Change change) =>
    _operationOf(change).kind == OperationType.kindDelete;

class _LosesCrossing extends _Tampered {
  final Map<_Wire, DateTime> _sentAt = {};

  @override
  Message? change(_Wire client, Message message, {required bool sent}) {
    if (message is! ChangeMessage) {
      return message;
    }
    if (sent) {
      _sentAt[client] = clock.now();
    }
    return sent || _sentAt[client] != clock.now() ? message : null;
  }
}

/// How the last connection of a client ended.
enum _LastEnd { none, offline, cut, left }

class _LosesEdits extends _Tampered {
  _LosesEdits(this._after);

  final _LastEnd _after;
  final Map<InMemoryConnector, _LastEnd> _ends = {};

  @override
  Future<void> goOffline(SystemClient client) {
    _ends[connectors[client]!] = _LastEnd.offline;
    return super.goOffline(client);
  }

  @override
  Future<void> cut(SystemClient client) {
    _ends[connectors[client]!] = _LastEnd.cut;
    return super.cut(client);
  }

  @override
  Message? change(_Wire client, Message message, {required bool sent}) {
    final connector = client.connector;
    final end = _ends[connector] ??
        (connector.links.length == 1 ? _LastEnd.none : _LastEnd.left);
    return message is ChangesMessage && end == _after ? null : message;
  }
}

class _ServesNoHistory extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      client.document.getVersionVector().isEmpty
          ? _served(message, snapshot: (_) => null, changes: (_) => null)
          : message;
}

/// Only what a client sends after a connect: a live change lost on every try
/// is asked for again without end.
class _LosesDeletions extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) {
    if (message is! ChangesMessage) {
      return message;
    }
    final left =
        message.changes.where((change) => !_isDeletion(change)).toList();
    return left.isEmpty
        ? null
        : ChangesMessage(documentId: message.documentId, changes: left);
  }
}

/// The text stays right: the deletion of another client changed nothing.
class _ForgetsOwnDeletion extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      _served(
        message,
        changes: (changes) =>
            changes?.where((change) => !_isDeletion(change)).toList(),
      );
}

class _LosesFragment extends InMemoryCentralSystem {
  @override
  TransportConnector wire(
    CRDTDocument document,
    InMemoryConnector connector,
  ) =>
      _FragmentLosingWire(document, connector);
}

class _FragmentLosingWire extends _Wire {
  _FragmentLosingWire(CRDTDocument document, InMemoryConnector connector)
      : super(document, connector, (_, message, {required sent}) => message);

  int _fragments = 0;

  @override
  List<List<int>> pass(List<int> data, {required bool sent}) =>
      sent && FrameFragmenter.isFragment(data) && _fragments++ == 1
          ? []
          : super.pass(data, sent: sent);
}

/// The connections of a client are never closed, from number [after] on.
mixin _KeepingSessions<H extends TestHost> on ServerSystem<H> {
  int get after;

  @override
  TransportConnector wire(
    CRDTDocument document,
    InMemoryConnector connector,
  ) =>
      _SessionKeepingWire(document, connector, after);
}

class _KeepsSessions extends InMemoryCentralSystem with _KeepingSessions {
  _KeepsSessions({this.after = 5});

  @override
  final int after;
}

class _RelayKeepsSessions extends RelaySystem with _KeepingSessions {
  _RelayKeepsSessions({required this.after});

  @override
  final int after;
}

class _SessionKeepingWire extends _Wire {
  _SessionKeepingWire(
    CRDTDocument document,
    InMemoryConnector connector,
    this.after,
  ) : super(document, connector, (_, message, {required sent}) => message);

  final int after;

  @override
  Future<TransportConnection> connect() async {
    final connection = await super.connect();
    return connector.links.length >= after
        ? _UnclosedConnection(connection, pass)
        : connection;
  }
}

class _UnclosedConnection extends _WireConnection {
  _UnclosedConnection(super._inner, super._pass);

  @override
  Future<void> close() async {}
}

class _LosesTitle extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      message is ChangeMessage &&
              _operationOf(message.change).handlerId == 'title'
          ? null
          : message;
}

class _LosesPresence extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      message is AwarenessUpdateMessage ? null : message;
}

class _FaultsForNothing extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) {
    if (!sent &&
        message is AwarenessUpdateMessage &&
        message.state.metadata.isNotEmpty) {
      client.connector.lastLink.local.receive(utf8.encode('{"type":99}'));
    }
    return message;
  }
}

/// [change] with other characters: [bytes] tells what replaces each one. A
/// change of many characters stays as it is: a byte can be part of an id there.
Change _replace(Change change, Map<int, int> bytes) {
  final payload = change.payloadBytes();
  return payload.length > 200
      ? change
      : Change.fromPayloadBytes(
          id: change.id,
          deps: change.deps,
          author: change.author,
          payloadBytes: Uint8List.fromList([
            for (final byte in payload) bytes[byte] ?? byte,
          ]),
        );
}

/// Only the last client gets the wrong characters.
class _ReplacesCharacters extends _Tampered {
  _ReplacesCharacters(this._bytes);

  final Map<int, int> _bytes;

  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      !sent &&
              message is ChangeMessage &&
              client.connector == connectors.values.last
          ? ChangeMessage(
              documentId: message.documentId,
              change: _replace(message.change, _bytes),
            )
          : message;
}

/// Tells the others the right characters.
class _KeepsReplaced extends InMemoryCentralSystem {
  _KeepsReplaced(this._bytes);

  final Map<int, int> _bytes;

  @override
  SlowRegistry emptyRegistry() => _ReplacingRegistry(_bytes);
}

class _ReplacingRegistry extends SlowRegistry {
  _ReplacingRegistry(this._bytes);

  final Map<int, int> _bytes;

  @override
  Future<bool> applyChange(String documentId, Change change) =>
      super.applyChange(documentId, _replace(change, _bytes));
}

const _mAsN = {0x4d: 0x4e};
const _swapped = {0x4d: 0x4e, 0x4e: 0x4d};

class _LosesSnapshots extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      _served(message, snapshot: (_) => null);
}

class _ClaimsEverything extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      client.document.snapshot != null
          ? _served(message, version: client.document.getVersionVector())
          : message;
}

class _LeavesStopped extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      sent && message is DocumentStatusRequestMessage ? null : message;
}

class _AlwaysJoinsFragments extends InMemoryCentralSystem {
  @override
  void setUp(ServerSetup setup) =>
      super.setUp(ServerSetup(maxMessageSize: setup.maxMessageSize));
}

class _SendsNoPing extends InMemoryCentralSystem {
  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) =>
      super.addClient(
        document,
        ClientSetup(
          maxFrameSize: setup.maxFrameSize,
          maxMessageSize: setup.maxMessageSize,
          sendDelay: setup.sendDelay,
        ),
      );
}

class _UnlimitedServer extends InMemoryCentralSystem {
  @override
  void setUp(ServerSetup setup) =>
      super.setUp(ServerSetup(joinsFragments: setup.joinsFragments));
}

class _UnlimitedClient extends InMemoryCentralSystem {
  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) =>
      super.addClient(
        document,
        ClientSetup(
          maxFrameSize: setup.maxFrameSize,
          sendDelay: setup.sendDelay,
          pingInterval: setup.pingInterval,
        ),
      );
}

class _StaysDown extends PersistentCentralSystem {
  @override
  Future<void> restart() async {
    await super.restart();
    await host.stop();
  }
}

/// Tells the others about the title, and does not keep it.
class _KeepsNoTitle extends InMemoryCentralSystem {
  @override
  SlowRegistry emptyRegistry() => _RegistryWithoutTitle();
}

class _RegistryWithoutTitle extends SlowRegistry {
  @override
  Future<bool> applyChange(String documentId, Change change) async =>
      _operationOf(change).handlerId == 'title' ||
      await super.applyChange(documentId, change);
}

class _DeletesReleased extends PersistentCentralSystem {
  @override
  Future<void> release() async {
    await super.release();
    await registry.backend.deleteDocument(Room.documentId);
  }
}

/// Breaks nothing: the scenarios that need a server are skipped.
class _HasNoServer extends InMemoryCentralSystem {
  @override
  SyncPart<SyncServer> get server => const Unsupported('it has no server');

  @override
  SyncPart<void Function(SystemClient client)> get compactClient =>
      const Unsupported('it cannot prune');

  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) =>
      super.randomActions(RandomProfile.quiet, random);
}

class _ActsAtRandom extends InMemoryCentralSystem {
  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) => [
        ...super.randomActions(profile, random),
        RandomAction('luck', weight: 20, () => '${Random().nextInt(1 << 30)}'),
      ];
}

/// Writes in the document of the server, as a client nobody knows.
abstract class _WritesOnServer extends InMemoryCentralSystem {
  void write(CRDTFugueTextHandler text);

  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) => [
        ...super.randomActions(profile, random),
        RandomAction('ghost', weight: 5, () async {
          final copy = await read();
          copy.localChanges.listen(
            (change) =>
                unawaited(registry.applyChange(Room.documentId, change)),
          );
          write(CRDTFugueTextHandler(copy, Room.textId));
          return null;
        }),
      ];
}

class _DeletesCharacter extends _WritesOnServer {
  @override
  void write(CRDTFugueTextHandler text) {
    if (text.value.isNotEmpty) {
      text.delete(0, 1);
    }
  }
}

class _RepeatsCharacter extends _WritesOnServer {
  @override
  void write(CRDTFugueTextHandler text) {
    if (text.value.isNotEmpty) {
      text.insert(0, text.value[0]);
    }
  }
}

class _RestoresCharacter extends _WritesOnServer {
  final Set<String> _seen = {};

  @override
  void write(CRDTFugueTextHandler text) {
    final chars = text.value.split('').toSet();
    if (_seen.difference(chars).firstOrNull case final deleted?) {
      text.insert(0, deleted);
    }
    _seen.addAll(chars);
  }
}

class _TakesQuietSnapshot extends InMemoryCentralSystem {
  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) => [
        ...super.randomActions(profile, random),
        if (profile == RandomProfile.quiet)
          RandomAction('snapshot', () async {
            await compact();
            return null;
          }),
      ];
}

class _LosesLiveChanges extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      !sent &&
              message is ChangeMessage &&
              client.connector == connectors.values.last
          ? null
          : message;
}

/// The changes that need the lost one make each side ask the other.
class _LosesOnEveryTry extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) {
    if (message is ChangeMessage && _isDeletion(message.change)) {
      return null;
    }
    return message is ChangesMessage
        ? ChangesMessage(
            documentId: message.documentId,
            changes: [
              for (final change in message.changes)
                if (!_isDeletion(change)) change,
            ],
          )
        : message;
  }
}

class _ReportsNoFault extends InMemoryCentralSystem {
  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) =>
      super.addClient(document, setup)..faults = const Stream.empty();
}

class _ReportsWrongKind extends InMemoryCentralSystem {
  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) =>
      _withFaultsOfKind(SyncFaultKind.plugin, super.addClient(document, setup));
}

/// [client], whose connection faults have another [kind].
SystemClient _withFaultsOfKind(SyncFaultKind kind, SystemClient client) =>
    client
      ..faults = client.faults.map(
        (fault) => fault.kind == SyncFaultKind.connection
            ? SyncFault(reason: fault.reason, error: fault.error, kind: kind)
            : fault,
      );

/// A client with a snapshot stops, as if only it held the changes.
class _ForgetsHeld extends _Tampered {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      client.document.snapshot != null
          ? _served(message, version: VersionVector({}))
          : message;
}

Snapshot _snapshotOfAnother() {
  final document = CRDTDocument();
  CRDTFugueTextHandler(document, Room.textId).insert(0, '?');
  return document.takeSnapshot();
}

class _MakesUpSnapshot extends _Tampered {
  late final Snapshot _made = _snapshotOfAnother();

  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      client.document.snapshot != null
          ? _served(message, snapshot: (_) => _made)
          : message;
}

/// Only the ack of the title, so that no other scenario fails.
class _LosesAck extends _TamperedRelay {
  final Set<_Wire> _waiting = {};

  @override
  Message? change(_Wire client, Message message, {required bool sent}) {
    if (message is RelayPushMessage && _hasTitle(message)) {
      _waiting.add(client);
    }
    return message is RelayAckMessage && _waiting.remove(client)
        ? null
        : message;
  }

  static bool _hasTitle(RelayPushMessage message) => message.changes.any(
        (blob) =>
            _operationOf(Change.fromBytes(base64Decode(blob))).handlerId ==
            'title',
      );
}

class _RelayStaysDown extends RelaySystem {
  @override
  Future<void> restart() async {
    await super.restart();
    await host.stop();
  }
}

/// [message] with another state of the room.
Message _welcomed(Message message, {String? snapshot, List<String>? changes}) =>
    message is RelayWelcomeMessage
        ? RelayWelcomeMessage(
            documentId: message.documentId,
            sessionId: message.sessionId,
            snapshot: snapshot,
            changes: changes ?? message.changes,
            seq: message.seq,
            logLength: message.logLength,
            compact: false,
            acceptsFragments: message.acceptsFragments,
          )
        : message;

/// A client with a snapshot stops, as if only it held the changes.
class _RelayForgetsHeld extends _TamperedRelay {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      client.document.snapshot != null
          ? _welcomed(message, changes: const [])
          : message;
}

/// The client goes on, and nobody learns that the changes are lost.
class _RelayClaimsPruned extends _TamperedRelay {
  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      switch (client.document.snapshot) {
        null => message,
        final own => _welcomed(message, snapshot: base64Encode(own.toBytes())),
      };
}

class _RelayMakesUpSnapshot extends _TamperedRelay {
  late final String _made = base64Encode(_snapshotOfAnother().toBytes());

  @override
  Message? change(_Wire client, Message message, {required bool sent}) =>
      client.document.snapshot != null
          ? _welcomed(message, snapshot: _made)
          : message;
}

class _SignalingStaysDown extends PeerSystem {
  @override
  Future<void> restartSignaling() async {
    await super.restartSignaling();
    await host.stop();
  }
}

/// Changes the messages that each peer sends.
abstract class _TamperedPeers extends PeerSystem {
  /// What [to] gets of [message], sent by [from].
  Message? change(PeerId from, PeerId to, Message message);

  @override
  PeerConnector wire(CRDTDocument document, PeerConnector connector) =>
      _PeerWire(connector, (to, message) {
        return change(document.peerId, to, message);
      });
}

/// One peer's connections, with [change] on what it sends.
class _PeerWire implements PeerConnector {
  _PeerWire(this._inner, this.change);

  final PeerConnector _inner;
  final Message? Function(PeerId to, Message message) change;

  TransportConnection _wire(PeerId peer, TransportConnection connection) =>
      _WireConnection(
        connection,
        (data, {required sent}) =>
            sent ? _pass(data, (message) => change(peer, message)) : [data],
      );

  @override
  Future<TransportConnection> dial(PeerId peerId) async =>
      _wire(peerId, await _inner.dial(peerId));

  @override
  Stream<IncomingPeerConnection> get incoming => _inner.incoming.map(
        (incoming) => IncomingPeerConnection(
          peerId: incoming.peerId,
          connection: _wire(incoming.peerId, incoming.connection),
        ),
      );

  @override
  Stream<SyncFault> get faults => _inner.faults;

  @override
  Future<void> close() => _inner.close();
}

/// What a peer that left for good wrote stays with who got it from there.
class _PeersForgetGone extends _TamperedPeers {
  @override
  Message? change(PeerId from, PeerId to, Message message) =>
      message is PeerStateMessage
          ? PeerStateMessage(
              documentId: message.documentId,
              snapshot: message.snapshot,
              changes: [
                for (final change in message.changes)
                  if (nodes.keys.any(
                    (client) => client.client.document.peerId == change.author,
                  ))
                    change,
              ],
            )
          : message;
}

/// The others bring to each of the two what the other one writes.
class _PeersApart extends _TamperedPeers {
  late final Set<PeerId> _apart = {
    for (final client in nodes.keys.take(2)) client.client.document.peerId,
  };

  @override
  Message? change(PeerId from, PeerId to, Message message) =>
      message is PeerHelloMessage && _apart.containsAll([from, to])
          ? null
          : message;
}

class _PeersReportWrongKind extends PeerSystem {
  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) =>
      _withFaultsOfKind(SyncFaultKind.data, super.addClient(document, setup));
}

/// [client], which leaves by itself when it loses its connection.
SystemClient _stopsAtLoss(SystemClient client) {
  client.client.connectionStatus.listen((status) {
    if (status == ConnectionStatus.reconnecting) {
      unawaited(client.client.disconnect());
    }
  });
  return client;
}

class _StopsAtLoss extends InMemoryCentralSystem {
  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) =>
      _stopsAtLoss(super.addClient(document, setup));
}

class _RelayStopsAtLoss extends RelaySystem {
  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) =>
      _stopsAtLoss(super.addClient(document, setup));
}

class _PeerStopsAtLoss extends PeerSystem {
  @override
  SystemClient addClient(CRDTDocument document, ClientSetup setup) =>
      _stopsAtLoss(super.addClient(document, setup));
}

class _PeersPrune extends PeerSystem {
  @override
  List<RandomAction> randomActions(RandomProfile profile, Random random) => [
        ...super.randomActions(profile, random),
        RandomAction('snapshot', () {
          nodes.keys.first.client.document.takeSnapshot();
          return null;
        }),
      ];
}
