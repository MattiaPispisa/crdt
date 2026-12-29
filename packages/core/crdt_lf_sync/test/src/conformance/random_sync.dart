// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

part of 'sync_conformance.dart';

/// The first seed, and the seeds of each [RandomProfile].
const _firstSeed = 0;
const _seeds = 20;

/// Enough seeds in a browser, where only the numbers of JavaScript differ.
const _webSeeds = 5;
const _isWeb = bool.fromEnvironment('dart.library.js_interop');

/// Whether to print how the clients ended, and how often each action ran.
const _printsOutcomes = false;

const _steps = 40;
const _maxClients = 4;

/// How many more can join when clients also leave for good.
const _successors = 2;

/// What can go wrong in a random run, so what it must end with.
enum RandomProfile {
  /// The network fails. Nobody takes a snapshot, and the server keeps what it
  /// got. No client has an excuse: each one ends connected, with the same text.
  quiet('random edits and network losses'),

  /// Snapshots, and a server that is slow, fails or loses its data. A client
  /// ends connected with what the server holds, or in error with a fault, and
  /// only when no exchange of messages can bring the two together. In a mode
  /// without a server it is as strict as [quiet].
  hostile('random snapshots and server failures');

  const RandomProfile(this.title);

  final String title;
}

/// Something that can happen in a random run.
class RandomAction {
  const RandomAction(this.name, this.run, {this.weight = 1});

  final String name;

  /// Does it. What it returns completes the [name] in the log of the run.
  final FutureOr<String?> Function() run;

  /// How often it happens, compared with the others.
  final int weight;
}

/// The checks of the random runs, on top of [FinalChecks].
abstract final class RandomChecks {
  static const repeats = 'a seed gives the same run each time';
  static const held = 'no client loses what it held';
  static const deleted = 'no client gets back what it saw deleted';
  static const noSnapshot =
      'nobody takes a snapshot in a quiet run or without a server';
  static const served = 'a connected client holds what the server holds';
  static const fault = 'a client that stops reports a data fault';
  static const excuse = 'a client stops only when it cannot meet the server';

  static const all = [
    repeats,
    held,
    deleted,
    noSnapshot,
    served,
    fault,
    excuse,
  ];
}

/// The random runs of [runSyncConformanceTests] alone, for a broken system.
void runRandomSyncs(
  String mode,
  SyncSystem Function() create, {
  int seeds = _isWeb ? _webSeeds : _seeds,
}) {
  final described = create();
  Future<String> play(
    RandomProfile profile,
    int seed, {
    Map<String, int>? outcomes,
  }) async {
    final log = <String>['${profile.name} run, seed $seed'];
    addTearDown(() => printOnFailure(log.join('\n')));
    await fakeTime(
      (time) => time.complete(
        () => _RandomRun(create(), profile, Random(seed), log, outcomes ?? {})
            .play(),
        limit: const Duration(minutes: 30),
      ),
    );
    // A run never leaves the thread, which the test files share in a browser.
    await pumpEventQueue();
    return log.join('\n');
  }

  for (final profile in RandomProfile.values) {
    group('$mode ${profile.title}', () {
      final outcomes = <String, int>{};
      for (var seed = _firstSeed; seed < _firstSeed + seeds; seed++) {
        test('seed $seed', () => play(profile, seed, outcomes: outcomes));
      }
      test(RandomChecks.repeats, () async {
        expect(
          await play(profile, _firstSeed),
          await play(profile, _firstSeed),
          reason: RandomChecks.repeats,
        );
      });
      if (_printsOutcomes) {
        tearDownAll(() {
          for (final MapEntry(key: outcome, value: count) in outcomes.entries) {
            // For the script that runs many seeds.
            // ignore: avoid_print
            print('OUTCOME ${profile.name} $outcome=$count');
          }
        });
      }
    });
  }

  group('$mode ${RandomProfile.hostile.title}', () {
    for (final (name, part) in [
      ('a client takes a snapshot', described.compactClient),
      ('the server takes a snapshot or loses its data', described.server),
    ]) {
      if (part case Unsupported(:final reason)) {
        test(name, () {}, skip: reason);
      }
    }
  });
}

class _RandomRun {
  _RandomRun(
    this._system,
    this._profile,
    this._random,
    this._log,
    this._outcomes,
  )   : _held = {},
        _gone = {},
        _changes = {},
        _onlyOfGone = {},
        _characters = 0;

  final SyncSystem _system;
  final RandomProfile _profile;
  final Random _random;

  /// All that happened.
  final List<String> _log;

  /// How often each thing happened, over the runs of a profile.
  final Map<String, int> _outcomes;
  late final Room _room;
  late final List<PeerId> _toJoin;

  /// What each client held, and what it saw deleted.
  final Map<PeerId, Set<String>> _held;
  final Map<PeerId, Set<String>> _gone;

  /// Every change a client made.
  final Map<OperationId, Change> _changes;

  /// The changes that nobody else had when their client left for good.
  final Set<OperationId> _onlyOfGone;
  int _characters;

  Future<void> play() async {
    final own = _system.randomActions(_profile, _random);
    _log.add('$_system');
    await _inRoom(_system, (room) async {
      _room = room;
      final joining = _maxClients + (_hasNoServer ? _successors : 0);
      _toJoin = [for (var i = 1; i <= joining; i++) testPeerId(i)]
        ..shuffle(_random);
      final actions = [
        ..._clientActions,
        if (_profile == RandomProfile.quiet)
          ...own
        else
          // Each run leaves some of them out, so the others go further.
          for (final action in [..._hostileActions, ...own])
            if (_random.nextBool()) action,
      ];
      final choices = [
        for (final action in actions)
          for (var i = 0; i < action.weight; i++) action,
      ];

      _join();
      _join();
      for (var step = 0; step < _steps; step++) {
        final RandomAction(:name, :run) = _pick(choices);
        _count('did "$name"');
        _log.add(name);
        final detail = await run();
        final wait = _pick(const [0, 5, 50, 1000, 4000]);
        _log.last = '$name${detail == null ? '' : ': $detail'}, then $wait ms';
        await _wait(wait);
        _checkClients();
      }
      await _end();
      for (final member in _room._members) {
        _log.add(
          '$member ${member.status.name}, ${member.sent.length} and '
          '${member.received.length} frames, ${member.text.value}',
        );
      }
    });
  }

  void _count(String outcome) =>
      _outcomes.update(outcome, (count) => count + 1, ifAbsent: () => 1);

  /// Whether nobody keeps the document for the clients. Then the clients are
  /// all that a run can check, and they have no excuse in any profile.
  bool get _hasNoServer => _system.server is Unsupported;

  T _pick<T>(List<T> choices) => choices[_random.nextInt(choices.length)];

  Member get _anyone => _pick(_room._members);

  List<RandomAction> get _clientActions => [
        RandomAction('write', weight: 6, () {
          final member = _anyone;
          return '$member ${_write(member)}';
        }),
        RandomAction('delete', weight: 2, () {
          final member = _anyone;
          return '$member ${_delete(member)}';
        }),
        RandomAction('transaction', () {
          final member = _anyone;
          return member.document.runInTransaction(
            () => '$member ${_write(member)} ${_delete(member)} '
                '${_write(member)}',
          );
        }),
        RandomAction('go offline', () {
          final member = _anyone;
          unawaited(member.goOffline());
          return '$member';
        }),
        RandomAction('go online', weight: 2, () {
          final member = _anyone;
          return '$member${_goOnline(member)}';
        }),
        RandomAction('go online and connect', () {
          final member = _anyone;
          unawaited(member.goOnline());
          return '$member';
        }),
        RandomAction('cut', () {
          final member = _anyone;
          unawaited(member.cut());
          return '$member';
        }),
        RandomAction('leave', () {
          final member = _anyone;
          unawaited(member.disconnect());
          return '$member';
        }),
        RandomAction('reopen', () {
          final member = _anyone;
          final setup = _anySetup();
          _start(_room.reopen(member, setup));
          return '$member';
        }),
        RandomAction('join', weight: _hasNoServer ? 2 : 1, () {
          return _toJoin.isEmpty ? null : '${_join()}';
        }),
        if (_hasNoServer) RandomAction('leave for good', _leaveForGood),
      ];

  List<RandomAction> get _hostileActions => [
        if (_system.compactClient is Supported)
          RandomAction('client snapshot', () {
            final member = _anyone;
            final whyNot = _system.whyNoSnapshotOf(member._client);
            if (whyNot != null) {
              return '$member ${_leaveOut('client snapshot', whyNot)}';
            }
            member.compact();
            return '$member';
          }),
        if (_system.server case Supported(value: final server)) ...[
          RandomAction('server snapshot', () async {
            try {
              await server.compact();
            } on PlannedFailure {
              return 'failed';
            }
            return null;
          }),
          RandomAction('server restarts empty', () async {
            await server.restartEmpty();
            return null;
          }),
        ],
      ];

  /// Gets the network of [member] back. The client must connect by itself: the
  /// app only connects one that it disconnected, or that gave up.
  String _goOnline(Member member) {
    final Member(_client: client) = member;
    if (client.isWanted && !_system.hasGivenUp(client)) {
      _system.goOnline(client);
      return '';
    }
    _count('connected by the app: it ${client.isWanted ? 'gave up' : 'left'}');
    unawaited(member.goOnline());
    return ', and connect';
  }

  String _leaveOut(String action, String whyNot) {
    _count('left out "$action": $whyNot');
    return 'left out, $whyNot';
  }

  String? _leaveForGood() {
    if (_room._members.length <= 2) {
      return null;
    }
    final member = _anyone;
    _room.close(member);
    final others = [
      for (final other in _room._members) other.document.getVersionVector(),
    ];
    final last = [
      for (final change in member.document.exportChanges())
        if (!others.any((other) => other.hasSeen(change.author, change.hlc)))
          change.id,
    ];
    _onlyOfGone.addAll(last);
    return '$member, with ${last.length} changes of its own';
  }

  Member _join() => _start(
        _room._add(
          _toJoin.removeLast(),
          _anySetup(),
          clock: _random.nextInt(3),
        ),
      );

  Member _start(Member member) {
    member.explains(SyncFaultKind.connection);
    if (_profile == RandomProfile.hostile && !_hasNoServer) {
      member.explains(SyncFaultKind.data);
    }
    member.document.localChanges.listen(
      (change) => _changes[change.id] = change,
    );
    unawaited(member.connect());
    return member;
  }

  ClientSetup _anySetup() => ClientSetup(
        sendDelay: Duration(milliseconds: _random.nextInt(30)),
        pingInterval: const Duration(seconds: 2),
        maxFrameSize:
            _random.nextInt(4) == 0 ? FrameFragmenter.minFrameSize : null,
      );

  String _write(Member member) {
    const letters = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final chars = String.fromCharCodes([
      for (var i = _random.nextInt(3); i >= 0; i--)
        if (_characters++ case final n)
          if (n < letters.length) letters.codeUnitAt(n) else 0x4e00 + n,
    ]);
    final at = _random.nextInt(member.text.length + 1);
    member.write(chars, at: at);
    return '+$chars@$at';
  }

  String _delete(Member member) {
    final text = member.text.value;
    if (text.isEmpty) {
      return '-';
    }
    final char = text[_random.nextInt(text.length)];
    member.delete(char);
    return '-$char';
  }

  /// Holds at every moment, whatever the messages did so far.
  void _checkClients() {
    _room._checkFrames();
    for (final member in _room._members) {
      final peer = member.document.peerId;
      final held = _held.putIfAbsent(peer, () => {});
      final gone = _gone.putIfAbsent(peer, () => {});
      final now = Room._charsOf(member.text.value);
      expect(
        member.text.value,
        hasLength(now.length),
        reason: '${FinalChecks.edits}: $member, twice',
      );
      expect(
        now.intersection(gone),
        isEmpty,
        reason: '${RandomChecks.deleted}: $member',
      );
      gone.addAll(held.difference(now));
      expect(
        gone.difference(_room._deleted),
        isEmpty,
        reason: '${RandomChecks.held}: $member',
      );
      held.addAll(now);
    }
  }

  Future<void> _end() async {
    if (_profile == RandomProfile.hostile || _hasNoServer) {
      await _system.recover();
    }
    _room._members.forEach(_goOnline);
    for (var i = 0; i < 5; i++) {
      await _room.settle();
    }
    _checkClients();
    for (final member in _room._members) {
      _count('ended ${member.status.name}');
    }

    if (_profile == RandomProfile.quiet || _hasNoServer) {
      expect(
        [
          for (final member in _room._members)
            if (member.document.snapshot != null) member,
        ],
        isEmpty,
        reason: RandomChecks.noSnapshot,
      );
    }
    switch (_system.server) {
      case Supported(value: final server)
          when _profile == RandomProfile.hostile:
        await _checkAgainst(await server.read());
      case _:
        _allowLostChanges();
        await _room._check();
    }
  }

  /// A client can leave before anyone gets its last changes. The others can
  /// lack these, but only all together.
  void _allowLostChanges() {
    final versions = [
      for (final member in _room._members) member.document.getVersionVector(),
    ];
    final lost = {
      for (final id in _onlyOfGone)
        if (!versions.any((version) => version.hasSeen(id.peerId, id.hlc))) id,
    };
    if (lost.isEmpty) {
      return;
    }
    _count('lost what a client did before it left');
    _room._expectOnly([
      for (final MapEntry(key: id, value: change) in _changes.entries)
        if (!lost.contains(id)) change,
    ]);
  }

  Future<void> _checkAgainst(CRDTDocument served) async {
    final text = Member._textOf(served);
    for (final member in _room._members) {
      member._checkFaults();
      if (member.status == ConnectionStatus.connected) {
        Room._expectChars(
          member.text.value,
          Room._charsOf(text),
          reason: '${RandomChecks.served}: $member, ${member.faults}',
        );
        expect(
          Room._sameVersion(member.document, served),
          isTrue,
          reason: '${RandomChecks.served}: $member, version',
        );
        continue;
      }
      expect(
        member.status,
        ConnectionStatus.error,
        reason: '${RandomChecks.fault}: $member',
      );
      expect(
        member.faults.map((fault) => fault.kind),
        contains(SyncFaultKind.data),
        reason: '${RandomChecks.fault}: $member',
      );
      final excuse = _excuseOf(
        member.document,
        served,
        finalSnapshot: _system.finalSnapshotFor(member._client),
      );
      expect(
        excuse,
        isNotNull,
        reason: '${RandomChecks.excuse}: $member, ${member.faults}',
      );
      _count('excused by $excuse');
    }
    _room._checkExtras();
  }

  /// What keeps [client] and [served] apart for good, or `null` when an
  /// exchange of messages can bring them together. A client sends its changes,
  /// never its snapshot. [finalSnapshot] is what [client] got last, if nothing
  /// made it ask again.
  String? _excuseOf(
    CRDTDocument client,
    CRDTDocument served, {
    required Snapshot? finalSnapshot,
  }) {
    final sent = {for (final change in client.exportChanges()) change.id};
    final (known, stored) =
        (client.getVersionVector(), served.getVersionVector());
    for (final id in _changes.keys.toSet().difference(sent)) {
      if (known.hasSeen(id.peerId, id.hlc) &&
          !stored.hasSeen(id.peerId, id.hlc)) {
        return 'a change only in the snapshot of the client';
      }
    }

    if (_isConcurrent(client, served.snapshot)) {
      return 'concurrent snapshots';
    }
    return _isConcurrent(client, finalSnapshot)
        ? 'concurrent snapshots in the last state it got'
        : null;
  }

  /// Whether [snapshot] has something that [client] lacks, and cannot merge.
  static bool _isConcurrent(CRDTDocument client, Snapshot? snapshot) {
    if (snapshot == null ||
        client
            .getVersionVector()
            .isStrictlyNewerOrEqualThan(snapshot.versionVector)) {
      return false;
    }
    try {
      CRDTDocument()
        ..import(snapshot: client.snapshot, changes: client.exportChanges())
        ..import(snapshot: snapshot, merge: true, pruneHistory: false);
    } on ConcurrentSnapshotException {
      return true;
    }
    return false;
  }
}
