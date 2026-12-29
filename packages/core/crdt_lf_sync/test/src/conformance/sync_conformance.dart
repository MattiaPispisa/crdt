// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../utils/peer_ids.dart';
import '../utils/scripted_connector.dart';
import '../utils/slow_calls.dart';
import '../utils/wire.dart';

part 'random_sync.dart';

/// One sync mode, as the conformance suite drives it.
///
/// Every method runs in fake time. Each test uses a system of its own.
abstract class SyncSystem {
  /// Starts what the clients meet through. The constructor opens nothing.
  Future<void> open();

  /// Builds a client of [document], not connected yet.
  SystemClient addClient(CRDTDocument document, ClientSetup setup);

  /// Ends every connection of [client], which cannot open another one.
  Future<void> goOffline(SystemClient client);

  /// Lets [client] open connections again.
  void goOnline(SystemClient client);

  /// Breaks every connection of [client], with what is on its way. The client
  /// can open another one.
  Future<void> cut(SystemClient client);

  /// Whether [client] used up the attempts that the mode documents, so only a
  /// connect of the app can bring it back.
  bool hasGivenUp(SystemClient client);

  /// Closes [client] for good, as an app that ends.
  void close(SystemClient client);

  /// Waits for a reconnect, and for every message that follows it.
  Future<void> settle();

  /// The server that keeps the document.
  SyncPart<SyncServer> get server;

  /// Moves the history of a client into a snapshot.
  SyncPart<void Function(SystemClient client)> get compactClient;

  /// What can happen in this mode only, by name. Read before [open] for the
  /// names.
  Map<String, Future<void> Function()> get extras;

  /// What must hold in this mode after each scenario, by name. It comes on top
  /// of [FinalChecks].
  Map<String, void Function()> get extraChecks;

  /// What only this mode does in a random run of [profile], on top of the
  /// actions of the suite. Called before [open]: [random] can also pick the
  /// settings of the system, which `toString` tells.
  List<RandomAction> randomActions(RandomProfile profile, Random random);

  /// Why a random run must not take a snapshot of [client] now: the mode does
  /// not support it. `null` when it does.
  String? whyNoSnapshotOf(SystemClient client);

  /// The snapshot in the last state that the server sent to [client], when
  /// nothing came after it that makes the client ask for another.
  Snapshot? finalSnapshotFor(SystemClient client);

  /// Ends what the [randomActions] made slow or made fail, and waits until the
  /// system has reacted to every failure. In a mode with a server, only a
  /// [RandomProfile.hostile] run needs it.
  Future<void> recover();

  /// Stops what [open] started. The clients are closed by then.
  Future<void> dispose();
}

/// The server of a [SyncSystem].
abstract class SyncServer {
  /// Sets the limits of the server. Called before [SyncSystem.open].
  void setUp(ServerSetup setup);

  /// A copy of what the server holds.
  Future<CRDTDocument> read();

  /// Moves the history of the server into a snapshot.
  Future<void> compact();

  /// Replaces the server with one that holds nothing.
  Future<void> restartEmpty();
}

/// A part of a [SyncSystem] that a mode can lack.
sealed class SyncPart<T> {
  const SyncPart();
}

/// The mode has the part.
final class Supported<T> extends SyncPart<T> {
  const Supported(this.value);

  final T value;
}

/// The mode lacks the part. A scenario that needs it is skipped with [reason].
final class Unsupported<T> extends SyncPart<T> {
  const Unsupported(this.reason);

  final String reason;
}

/// How a client is built; `null` leaves the default of the mode.
class ClientSetup {
  const ClientSetup({
    this.maxFrameSize,
    this.maxMessageSize,
    this.sendDelay,
    this.pingInterval,
  });

  final int? maxFrameSize;
  final int? maxMessageSize;

  /// How long a frame of this client, or for it, takes.
  final Duration? sendDelay;
  final Duration? pingInterval;
}

/// How a server is built; `null` leaves the default of the mode.
class ServerSetup {
  const ServerSetup({this.maxMessageSize, this.joinsFragments = true});

  final int? maxMessageSize;

  /// Whether the server says that it joins fragments.
  final bool joinsFragments;
}

/// A client a [SyncSystem] built.
class SystemClient {
  SystemClient(
    this.client, {
    required this.awareness,
    required this.sent,
    required this.received,
  })  : faults = client.faults,
        isWanted = false;

  final CRDTSyncClient client;

  /// Whether the last call of the app was a [connect].
  bool isWanted;

  Future<bool> connect() {
    isWanted = true;
    return client.connect();
  }

  Future<void> disconnect() {
    isWanted = false;
    return client.disconnect();
  }

  /// What [client] reports: a broken system changes it.
  Stream<SyncFault> faults;
  final ClientAwarenessPlugin awareness;

  /// Every frame the client sent.
  final FrameLog sent;

  /// Every frame sent to the client.
  final FrameLog received;
}

/// The frames that went one way. It refuses a frame over [limit], so that an
/// exchange without end fails the test instead of blocking it.
class FrameLog extends ListBase<List<int>> {
  FrameLog() : _frames = [];

  static const limit = 1000;

  final List<List<int>> _frames;

  @override
  int get length => _frames.length;

  @override
  set length(int length) => throw UnsupportedError('a log only grows');

  @override
  List<int> operator [](int index) => _frames[index];

  @override
  void operator []=(int index, List<int> frame) =>
      throw UnsupportedError('a log only grows');

  @override
  void add(List<int> element) {
    if (length >= limit) {
      throw StateError('more than $limit frames');
    }
    _frames.add(element);
  }
}

/// The checks after each scenario, on every client in the room.
abstract final class FinalChecks {
  static const connected = 'every client is connected';
  static const edits = 'every client holds every edit once';
  static const order = 'every client reads the same text';
  static const version = 'every client has the same version';
  static const server = 'the server holds what the clients hold';
  static const faults = 'every fault is explained';
  static const frames = 'the frames of every client end';

  static const all = [connected, edits, order, version, server, faults, frames];
}

/// The names of the tests that [system] runs, without the skipped ones.
Set<String> scenariosOf(SyncSystem system) => {
      for (final scenario in _scenariosOf(system))
        if (scenario.missingPart(system) == null) scenario.name,
    };

/// Runs every scenario and every random run on the systems [create] makes, one
/// each.
void runSyncConformanceTests(String mode, SyncSystem Function() create) {
  runScenarios(mode, create);
  runRandomSyncs(mode, create);
}

/// The scenarios of [runSyncConformanceTests] alone, for a broken system.
void runScenarios(String mode, SyncSystem Function() create) {
  group(mode, () {
    final described = create();
    for (final scenario in _scenariosOf(described)) {
      test(
        scenario.name,
        () => fakeTime(
          (time) => time.complete(
            () => _run(scenario, create()),
            limit: const Duration(minutes: 10),
          ),
        ),
        skip: scenario.missingPart(described),
      );
    }
  });
}

Future<void> _run(_Scenario scenario, SyncSystem system) async {
  if (scenario.server case final setup?) {
    _get(system.server).setUp(setup);
  }
  await _inRoom(system, (room) async {
    await scenario.body(room);
    await room.settle();
    await room._check();
  });
}

Future<void> _inRoom(
  SyncSystem system,
  Future<void> Function(Room room) body,
) async {
  await system.open();
  final room = Room._(system);
  try {
    await body(room);
  } finally {
    room._members.toList().forEach(room.close);
    await system.dispose();
  }
}

T _get<T>(SyncPart<T> part) => switch (part) {
      Supported(:final value) => value,
      Unsupported(:final reason) => throw StateError(reason),
    };

class _Scenario {
  const _Scenario(
    this.name,
    this.body, {
    this.needsServer = false,
    this.needsCompactClient = false,
    this.server,
  });

  final String name;
  final Future<void> Function(Room room) body;
  final bool needsServer;
  final bool needsCompactClient;
  final ServerSetup? server;

  /// Why [system] cannot run this scenario, or `null` when it can.
  String? missingPart(SyncSystem system) {
    final parts = [
      if (needsServer || server != null) system.server,
      if (needsCompactClient) system.compactClient,
    ];
    return parts.whereType<Unsupported<Object?>>().firstOrNull?.reason;
  }
}

/// The clients of one scenario, and what they must hold at its end.
class Room {
  Room._(this._system)
      : _members = [],
        _added = 0,
        _written = {},
        _deleted = {};

  final SyncSystem _system;
  final List<Member> _members;
  int _added;
  final Set<String> _written;
  final Set<String> _deleted;

  SyncServer get server => _get(_system.server);

  /// Adds a client that is not connected yet.
  Member add([ClientSetup setup = const ClientSetup()]) =>
      _add(testPeerId(++_added), setup);

  /// Adds a client and connects it.
  Future<Member> join([ClientSetup setup = const ClientSetup()]) async {
    final member = add(setup);
    expect(await member.connect(), isTrue, reason: '$member connects');
    return member;
  }

  void close(Member member) {
    if (_members.remove(member)) {
      _system.close(member._client);
    }
  }

  /// Closes [member], then opens a client on what its document held.
  Member reopen(Member member, [ClientSetup setup = const ClientSetup()]) {
    close(member);
    final CRDTDocument(:peerId, :snapshot) = member.document;
    return _add(
      peerId,
      setup,
      snapshot: snapshot,
      changes: member.document.exportChanges(),
    );
  }

  Member _add(
    PeerId peerId,
    ClientSetup setup, {
    Snapshot? snapshot,
    List<Change>? changes,
    int clock = 0,
  }) {
    final document = CRDTDocument(
      documentId: documentId,
      peerId: peerId,
      initialClock: HybridLogicalClock(l: _future + clock, c: 0),
    )..import(snapshot: snapshot, changes: changes);
    final member = Member._(this, _system.addClient(document, setup));
    _members.add(member);
    return member;
  }

  Future<void> settle() => _system.settle();

  /// The network of every client can fail from now on.
  void allowNetworkFaults() {
    for (final member in _members) {
      member.explains(SyncFaultKind.connection);
    }
  }

  /// What the clients must hold is the text of [changes], and no longer what
  /// they wrote.
  void _expectOnly(Iterable<Change> changes) {
    final document = CRDTDocument()..importChanges(changes.toList());
    _deleted.clear();
    _written
      ..clear()
      ..addAll(_charsOf(Member._textOf(document)));
  }

  void _checkFrames() {
    for (final member in _members) {
      expect(
        max(member.sent.length, member.received.length),
        lessThan(FrameLog.limit),
        reason: '${FinalChecks.frames}: $member',
      );
    }
  }

  Future<void> _check() async {
    _checkFrames();
    final shared = _written.difference(_deleted);
    for (final member in _members) {
      final difference = member._difference;
      if (difference != null) {
        shared.removeAll(_charsOf(difference.holds));
      }
    }

    for (final member in _members) {
      final difference = member._difference;
      final holds = _charsOf(difference?.holds ?? '');
      final lacks = _charsOf(difference?.lacks ?? '');
      expect(
        member.status,
        difference?.status ?? ConnectionStatus.connected,
        reason: '${FinalChecks.connected}: $member, ${member.faults}',
      );
      _expectChars(
        member.text.value,
        shared.union(holds).difference(lacks),
        reason: '${FinalChecks.edits}: $member',
      );
      member._checkFaults();
    }

    final equal = _members.where((member) => member._difference == null);
    // A snapshot can change the order of what is written at the same time.
    var inOrder = equal.every((member) => member.document.snapshot == null);
    final first = equal.first;
    for (final member in equal.skip(1)) {
      expect(
        _sameVersion(member.document, first.document),
        isTrue,
        reason: '${FinalChecks.version}: $member and $first',
      );
      if (inOrder) {
        expect(
          member.text.value,
          first.text.value,
          reason: '${FinalChecks.order}: $member and $first',
        );
      }
    }

    if (_system.server case Supported(value: final server)) {
      final served = await server.read();
      final text = Member._textOf(served);
      _expectChars(text, shared, reason: FinalChecks.server);
      inOrder &= served.snapshot == null;
      if (inOrder) {
        expect(
          text,
          first.text.value,
          reason: '${FinalChecks.server}, in order',
        );
      }
      expect(
        _sameVersion(served, first.document),
        isTrue,
        reason: '${FinalChecks.server}: version',
      );
    }

    _checkExtras();
  }

  void _checkExtras() {
    _system.extraChecks.forEach((name, check) {
      try {
        check();
      } on TestFailure catch (failure) {
        fail('$name: ${failure.message}');
      }
    });
  }

  static Set<String> _charsOf(String text) =>
      text.runes.map(String.fromCharCode).toSet();

  static void _expectChars(
    String text,
    Set<String> expected, {
    required String reason,
  }) {
    final chars = _charsOf(text);
    expect(text.runes, hasLength(chars.length), reason: '$reason, twice');
    expect(chars.difference(expected), isEmpty, reason: '$reason, too many');
    expect(expected.difference(chars), isEmpty, reason: '$reason, missing');
  }

  static bool _sameVersion(CRDTDocument a, CRDTDocument b) {
    final (one, other) = (a.getVersionVector(), b.getVersionVector());
    return one.isStrictlyNewerOrEqualThan(other) &&
        other.isStrictlyNewerOrEqualThan(one);
  }

  static const documentId = 'conformance';
  static const textId = 'text';

  /// The year 2100. A clock ahead of the time of the machine only counts, so a
  /// test gives the same ids each time.
  static const _future = 4102444800000;
}

/// A client of a [Room].
class Member {
  Member._(this._room, this._client)
      : text = CRDTFugueTextHandler(_client.client.document, Room.textId),
        title = CRDTFugueTextHandler(_client.client.document, 'title'),
        faults = [],
        _explained = {} {
    _client.faults.listen(faults.add);
  }

  static String _textOf(CRDTDocument document) =>
      CRDTFugueTextHandler(document, Room.textId).value;

  final Room _room;
  final SystemClient _client;
  final CRDTFugueTextHandler text;
  final CRDTFugueTextHandler title;
  final List<SyncFault> faults;
  final Set<SyncFaultKind> _explained;
  ({ConnectionStatus status, String holds, String lacks})? _difference;

  CRDTDocument get document => _client.client.document;
  ConnectionStatus get status => _client.client.connectionStatusValue;
  ClientAwarenessPlugin get awareness => _client.awareness;
  FrameLog get sent => _client.sent;
  FrameLog get received => _client.received;

  /// Inserts [chars], each new in the room, at [at] or at the end.
  void write(String chars, {int? at}) {
    final added = Room._charsOf(chars);
    assert(
      added.length == chars.runes.length &&
          _room._written.intersection(added).isEmpty,
      'every character of a room is written once',
    );
    _room._written.addAll(added);
    text.insert(at ?? text.length, chars);
  }

  void delete(String chars) {
    _room._deleted.addAll(Room._charsOf(chars));
    text.delete(text.value.indexOf(chars), chars.length);
  }

  Future<bool> connect() => _client.connect();

  Future<void> disconnect() => _client.disconnect();

  Future<void> goOffline() {
    explains(SyncFaultKind.connection);
    return _room._system.goOffline(_client);
  }

  /// Gets the network back, and connects as an app does then.
  Future<void> goOnline() async {
    _room._system.goOnline(_client);
    await connect();
  }

  Future<void> cut() {
    explains(SyncFaultKind.connection);
    return _room._system.cut(_client);
  }

  void compact() => _get(_room._system.compactClient)(_client);

  /// The scenario gives this client a reason to report a fault of [kind].
  void explains(SyncFaultKind kind) => _explained.add(kind);

  void _checkFaults() => expect(
        faults.where((fault) => !_explained.contains(fault.kind)),
        isEmpty,
        reason: '${FinalChecks.faults}: $this',
      );

  /// This client ends with [status], and does not agree with the others: only
  /// it holds [holds], and only it lacks [lacks].
  void differs(
    ConnectionStatus status, {
    String holds = '',
    String lacks = '',
  }) {
    assert(holds.isNotEmpty || lacks.isNotEmpty, 'it agrees with the others');
    _difference = (status: status, holds: holds, lacks: lacks);
  }

  @override
  String toString() => 'client ${document.peerId.toString().split('-').last}';
}

/// More than one default frame.
final _large = String.fromCharCodes(List.generate(5000, (i) => 0x4e00 + i));

/// More than the default outbound buffer, which holds many frames.
final _huge = String.fromCharCodes(List.generate(35000, (i) => 0x20000 + i));

Future<void> _wait(int milliseconds) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

const _slow = ClientSetup(sendDelay: Duration(milliseconds: 20));

List<_Scenario> _scenariosOf(SyncSystem system) => [
      ..._scenarios,
      for (final name in system.extras.keys)
        _Scenario('nothing is lost when $name', (room) async {
          final writer = await room.join();
          final returning = await room.join();
          await room.join();
          writer.write('a');
          await room.settle();
          await returning.goOffline();
          returning.write('b');
          writer.write('c');
          await room.settle();
          room.allowNetworkFaults();

          await room._system.extras[name]!();
          await room.settle();
          writer.write('d');
          await returning.goOnline();
        }),
    ];

final _scenarios = [
  _Scenario('edits made at the same time reach everyone', (room) async {
    final members = [for (var i = 0; i < 3; i++) await room.join()];
    members.first
      ..write('M')
      ..write('N');
    await room.settle();
    for (final round in ['abc', 'def']) {
      for (final (i, member) in members.indexed) {
        member.write(round[i], at: 0);
      }
      await room.settle();
    }
  }),
  _Scenario('edits made offline reach everyone on the return', (room) async {
    final writer = await room.join();
    final other = await room.join();
    writer.write('a');
    await room.settle();

    await writer.goOffline();
    writer
      ..write('b')
      ..write('c');
    other.write('d');
    await room.settle();
    await writer.goOnline();
  }),
  _Scenario('an edit made just before the client closes is not lost',
      (room) async {
    await room.join();
    var writer = await room.join(_slow);
    for (final char in ['a', 'b', 'c']) {
      writer.write(char);
      writer = room.reopen(writer, _slow);
      expect(await writer.connect(), isTrue);
    }
  }),
  _Scenario('a connection cut during an exchange loses nothing', (room) async {
    final writer = await room.join(_slow);
    final other = await room.join(_slow);
    for (final (mine, theirs) in [('a', 'b'), ('c', 'd'), ('e', 'f')]) {
      writer.write(mine);
      other.write(theirs);
      // The edit of the writer is on its way.
      await _wait(10);
      await writer.cut();
      await room.settle();
    }
  }),
  _Scenario('a client that joins late gets everything', (room) async {
    final first = await room.join();
    final second = await room.join();
    first.write('a');
    second.write('b');
    await room.settle();

    final late = await room.join();
    await room.settle();
    late.write('c');
  }),
  _Scenario('a client that leaves and comes back catches up', (room) async {
    final leaver = await room.join();
    final other = await room.join();
    leaver.write('a');
    await room.settle();

    await leaver.disconnect();
    expect(leaver.status, ConnectionStatus.disconnected);
    leaver.write('b');
    other.write('c');
    await room.settle();
    expect(other.text.value, isNot(contains('b')));

    expect(await leaver.connect(), isTrue);
  }),
  _Scenario('a deletion holds against edits made at the same time',
      (room) async {
    final eraser = await room.join();
    final other = await room.join();
    eraser.write('abcd');
    await room.settle();

    await eraser.goOffline();
    eraser.delete('bc');
    other
      ..write('x', at: 2)
      ..delete('c');
    await room.settle();
    await eraser.goOnline();
  }),
  _Scenario('a message larger than a frame arrives', (room) async {
    final writer = await room.join();
    final reader = await room.join();
    writer.write(_huge);
    await room.settle();
    expect(writer.sent.fragments, isNotEmpty);
    expect(
      reader.received.fragments,
      isNotEmpty,
      reason: 'the reader gets the message',
    );

    final late = await room.join();
    await room.settle();
    late.write(_large);
    await room.settle();
    expect(late.received.fragments, isNotEmpty);
    expect(late.sent.fragments, isNotEmpty);
  }),
  _Scenario('repeated disconnects and connects leave one connection',
      (room) async {
    final restless = await room.join();
    final other = await room.join();
    for (final round in ['ab', 'cd', 'ef', 'gh', 'ij']) {
      unawaited(restless.disconnect());
      restless.write(round[0]);
      unawaited(restless.connect());
      unawaited(restless.disconnect());
      other.write(round[1]);
      expect(await restless.connect(), isTrue);
    }
    await room.settle();
    restless.write('k');
    await room.settle();
    other.write('l');
  }),
  _Scenario('a transaction arrives whole', (room) async {
    final writer = await room.join();
    final other = await room.join();
    writer.document.runInTransaction(() {
      writer
        ..write('ab')
        ..delete('a')
        ..write('c')
        ..title.insert(0, 'title');
    });
    await room.settle();
    expect(other.title.value, 'title');
  }),
  _Scenario('the presence of a client reaches the others', (room) async {
    final first = await room.join();
    final second = await room.join();
    Iterable<Object?> seen() => second.awareness.awareness.states.values
        .map((state) => state.metadata['name'])
        .nonNulls;

    first.awareness.updateLocalState({'name': 'first'});
    await room.settle();
    expect(seen(), ['first']);

    room.close(first);
    await room.settle();
    expect(seen(), isEmpty);
  }),
  _Scenario(
    'a server snapshot loses nothing of who is online, offline or late',
    needsServer: true,
    (room) async {
      final online = await room.join();
      final offline = await room.join();
      online.write('a');
      offline.write('b');
      await room.settle();
      await offline.goOffline();
      offline.write('c');
      online.write('d');
      // The offline client may give up.
      await _wait(60 * 1000);

      await room.server.compact();
      await room.settle();
      expect((await room.server.read()).snapshot, isNotNull);
      online.write('e');
      await room.join();
      await offline.goOnline();
      await room.settle();
      offline.write('f');
    },
  ),
  _Scenario(
    'a client stops when only its snapshot holds what the server lacks',
    needsServer: true,
    needsCompactClient: true,
    (room) async {
      final other = await room.join();
      var writer = room.add()
        ..write('abc')
        ..compact();
      writer = room.reopen(writer)
        ..explains(SyncFaultKind.data)
        ..differs(ConnectionStatus.error, holds: 'abcd');

      await writer.connect();
      await room.settle();
      expect(writer.status, ConnectionStatus.error);
      expect(writer.faults, hasLength(1));

      writer.write('d');
      other.write('e');
    },
  ),
  _Scenario(
    'a stopped client goes on once another brings the changes back',
    needsServer: true,
    needsCompactClient: true,
    (room) async {
      final stopped = await room.join();
      final keeper = await room.join();
      for (final char in ['a', 'b', 'c']) {
        stopped.write(char);
        await room.settle();
      }
      stopped.compact();
      await keeper.goOffline();
      stopped
        ..explains(SyncFaultKind.connection)
        ..explains(SyncFaultKind.data);
      await room.server.restartEmpty();
      await room.settle();
      stopped.write('d');
      await room.settle();
      expect(stopped.status, ConnectionStatus.error);
      expect(await room.server.read().then(_isEmpty), isTrue);

      await keeper.goOnline();
    },
  ),
  _Scenario(
    'a server that does not join fragments gets whole frames',
    server: const ServerSetup(joinsFragments: false),
    (room) async {
      final writer = await room.join();
      final reader = await room.join();
      writer.write(_large);
      await room.settle();
      expect(writer.sent.fragments, isEmpty);
      expect(reader.received.fragments, isEmpty);
    },
  ),
  _Scenario('a ping goes between the fragments of a large message',
      (room) async {
    final writer = await room.join(
      const ClientSetup(
        maxFrameSize: FrameFragmenter.minFrameSize,
        sendDelay: Duration(milliseconds: 2),
        pingInterval: Duration(milliseconds: 10),
      ),
    );
    await room.join();
    writer.write(_large.substring(0, 500));
    await room.settle();
    expect(
      writer.sent.duringFragments.messages(wireCodec).whereType<PingMessage>(),
      isNotEmpty,
    );
  }),
  _Scenario(
    'a message over the limit of the server is refused with a fault',
    server: const ServerSetup(maxMessageSize: 4096),
    (room) async {
      final writer = await room.join();
      final other = await room.join();
      writer
        ..explains(SyncFaultKind.data)
        ..differs(ConnectionStatus.connected, holds: _large)
        ..write(_large);
      other.write('a');
      await room.settle();
      expect(
        writer.faults.map((fault) => fault.error),
        [
          isA<ErrorMessage>().having(
            (error) => error.code,
            'code',
            Protocol.errorMessageTooLarge,
          ),
        ],
      );
    },
  ),
  _Scenario(
    'a first state over the limit of the client stops it',
    needsServer: true,
    (room) async {
      final writer = await room.join();
      writer.write(_large);
      await room.settle();

      final late = room.add(const ClientSetup(maxMessageSize: 4096))
        ..explains(SyncFaultKind.data)
        ..differs(ConnectionStatus.error, lacks: _large);
      expect(await late.connect(), isFalse, reason: 'the state is too large');
      final sent = late.sent.length;
      await room.settle();
      expect(late.sent, hasLength(sent), reason: 'it does not try again');
      expect(late.faults.single.error, isA<FragmentReassemblyException>());
      expect(late.faults.single.reason, contains('maxMessageSize'));
    },
  ),
];

bool _isEmpty(CRDTDocument document) =>
    document.getVersionVector().entries.isEmpty;
