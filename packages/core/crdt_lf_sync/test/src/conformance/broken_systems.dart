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
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';

import '../utils/in_memory_transport.dart';
import 'central_system.dart';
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
};

void main() => brokenSystems.forEach(runSyncConformanceTests);

/// Changes the messages between the clients and the server.
class _Tampered extends InMemoryCentralSystem {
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

/// Reads and writes the messages of the central mode and of the awareness.
final _codec = JsonMessageCodec<Message>(
  toJson: (message) => message.toJson(),
  fromJson: (json) =>
      AwarenessMessage.fromJson(json) ??
      CentralMessage.fromJson(json) ??
      Message.fromJson(json),
);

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
      _WireConnection(await connector.connect(), this);

  /// The frames to send for [data].
  List<List<int>> pass(List<int> data, {required bool sent}) {
    final message =
        FrameFragmenter.isFragment(data) ? null : _codec.decode(data);
    if (message == null) {
      return [data];
    }
    final changed = change(this, message, sent: sent);
    return [
      if (identical(changed, message))
        data
      else if (changed != null)
        _codec.encode(changed)!,
    ];
  }
}

class _WireConnection implements TransportConnection {
  _WireConnection(this._inner, this._wire);

  final TransportConnection _inner;
  final _Wire _wire;

  @override
  Stream<List<int>> get incoming =>
      _inner.incoming.expand((data) => _wire.pass(data, sent: false));

  @override
  bool get isConnected => _inner.isConnected;

  @override
  Future<void> send(List<int> data) async {
    for (final frame in _wire.pass(data, sent: true)) {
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

class _KeepsSessions extends InMemoryCentralSystem {
  @override
  TransportConnector wire(
    CRDTDocument document,
    InMemoryConnector connector,
  ) =>
      _SessionKeepingWire(document, connector);
}

class _SessionKeepingWire extends _Wire {
  _SessionKeepingWire(CRDTDocument document, InMemoryConnector connector)
      : super(document, connector, (_, message, {required sent}) => message);

  @override
  Future<TransportConnection> connect() async {
    final connection = await super.connect();
    return connector.links.length == 5
        ? _UnclosedConnection(connection, this)
        : connection;
  }
}

class _UnclosedConnection extends _WireConnection {
  _UnclosedConnection(super._inner, super._wire);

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
  InMemoryCRDTServerRegistry emptyRegistry() => _ReplacingRegistry(_bytes);
}

class _ReplacingRegistry extends InMemoryCRDTServerRegistry {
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
  Future<void> restart() => host.dispose();
}

/// Tells the others about the title, and does not keep it.
class _KeepsNoTitle extends InMemoryCentralSystem {
  @override
  InMemoryCRDTServerRegistry emptyRegistry() => _RegistryWithoutTitle();
}

class _RegistryWithoutTitle extends InMemoryCRDTServerRegistry {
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
}
