// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

part of 'relay_sync_manager.dart';

/// What one connection told about the room.
///
/// Every connection has a new one. Work that started on an old connection can
/// still hold the old one after an `await`.
class _Room {
  _Room()
      : log = _RoomLog(),
        requests = _StateRequests(),
        _hasState = false,
        _withheld = [],
        _lostAuthors = const {},
        _hasReportedConflict = false;

  final _RoomLog log;
  final _StateRequests requests;

  // Whether a state went in.
  bool _hasState;

  // The changes that wait for a state, `null` when they need none.
  List<RelayChangesMessage>? _withheld;

  // The authors of the changes that only the snapshot of the document holds.
  Set<PeerId> _lostAuthors;

  // Whether the last states, which could not merge, have their fault.
  bool _hasReportedConflict;

  // The entry a requested snapshot covers at most.
  int? _compactThrough;

  /// The last entry of the log prefix the document holds, once a state went in.
  int? get knownSeq => _hasState ? log.prefix : null;

  /// Whether the changes of the document can go to the relay.
  bool get isReady => _hasState && _lostAuthors.isEmpty;

  /// Keeps [message] if a state must go in before it. Returns whether it does.
  bool withhold(RelayChangesMessage message) {
    final withheld = _withheld?..add(message);
    if (withheld != null) {
      requests.want();
    }
    return withheld != null;
  }

  /// The state through [seq] did not go in.
  void onStateFailed(int seq) {
    if (!isReady) {
      // The next state has them too.
      (_withheld ??= []).removeWhere((changes) => changes.seq <= seq);
    }
  }

  /// The snapshot of a state cannot merge. Returns whether to report it.
  bool onConflict() {
    final isFirst = !_hasReportedConflict;
    _hasReportedConflict = true;
    return isFirst;
  }

  /// A state found [authors] lost, or none. Returns whether to report them.
  bool onLostAuthors(Set<PeerId> authors) {
    final isFirst = _lostAuthors.isEmpty && authors.isNotEmpty;
    _lostAuthors = authors;
    return isFirst;
  }

  /// A state went in. Returns the changes that waited for it.
  List<RelayChangesMessage> onStateIn() {
    // What waits asked for this state.
    if (_withheld != null || _lostAuthors.isEmpty) {
      requests.takeWanted();
    }
    _hasState = true;
    _hasReportedConflict = false;
    final withheld = _withheld;
    _withheld = null;
    return withheld ?? const [];
  }

  /// The document took [changes]: one of a lost author can mean that the relay
  /// has more of it now.
  void onImported(List<Change> changes) {
    if (changes.any((change) => _lostAuthors.contains(change.author))) {
      requests.want();
    }
  }

  /// Returns whether to ask for a state now: when it can close a gap, one
  /// request at a time.
  bool takeRequest() {
    if (requests.isAsking) {
      return false;
    }
    final hasNewGaps = log.onGapsAsked();
    return requests.takeWanted() || hasNewGaps;
  }

  /// The relay is at [seq], and [isAsked] tells whether it wants a snapshot.
  void onCompact(int seq, {required bool isAsked}) {
    if (isAsked) {
      _compactThrough = seq;
    }
  }

  /// The entry to compact through, once: `null` while the log has a change the
  /// document lacks.
  int? takeCompaction() {
    if (log.skipped.isNotEmpty) {
      return null;
    }
    final seq = _compactThrough;
    _compactThrough = null;
    return seq;
  }
}

/// The states asked for and received on one connection.
///
/// They are matched by their count: the app can ask for one too.
class _StateRequests {
  _StateRequests()
      : _received = 0,
        _sent = 0,
        _awaited = 0,
        _isWanted = false;

  // The one of the join is received too, but not sent.
  int _received;
  int _sent;

  // The request that a gap waits for, by its count: 0 is the join.
  int _awaited;

  // Whether a change that calls for another state came after the last request.
  bool _isWanted;

  bool get isAsking => _received <= _awaited;

  void onState() => _received++;

  void onSent() => _sent++;

  /// No state answers it.
  void onSendFailed() => _sent--;

  void awaitLast() => _awaited = _sent;

  void want() => _isWanted = true;

  /// Returns whether another state is wanted, and forgets it.
  bool takeWanted() {
    final isWanted = _isWanted;
    _isWanted = false;
    return isWanted;
  }
}

/// What arrived of the log of a room, and what is missing.
class _RoomLog {
  _RoomLog()
      : _tracker = RelaySeqTracker(),
        _version = VersionVector({}),
        _skipped = SplayTreeMap(),
        _skippedIds = {},
        _gaps = {},
        _askedGaps = {},
        _reportedGaps = {};

  final RelaySeqTracker _tracker;
  VersionVector _version;

  // The changes the document refused, by entry of the log.
  final SplayTreeMap<int, Change> _skipped;
  final Set<OperationId> _skippedIds;

  // The dependencies nobody sent, each with the first entry that needs it.
  final Map<OperationId, int> _gaps;

  // The gaps a state was asked for, or that one left open.
  final Set<OperationId> _askedGaps;
  final Set<OperationId> _reportedGaps;

  /// The last entry of the prefix the document holds.
  int get prefix => _tracker.maxContiguous;

  /// How far the changes and the states of the relay got.
  VersionVector get version => _version;

  /// The changes the document refused, in the order of the log.
  Iterable<Change> get skipped => _skipped.values;

  void onSnapshot(Snapshot snapshot) =>
      _version = _version.merged(snapshot.versionVector).mutable();

  /// Records [changes], whose last one is the entry [lastSeq], after a document
  /// now at [held] imported them.
  void onImported(List<Change> changes, int lastSeq, VersionVector held) {
    var seq = lastSeq - changes.length;
    var heldFrom = seq;
    for (final change in changes) {
      seq++;
      _version.update(change.author, change.hlc);
      if (held.hasSeen(change.author, change.hlc)) {
        continue;
      }
      _skip(seq, change, held);
      _tracker.addRange(from: heldFrom, to: seq - 1);
      heldFrom = seq;
    }
    _tracker.addRange(from: heldFrom, to: seq);
  }

  /// A document now at [held] imported [skipped] again.
  void onRetried(VersionVector held) {
    final skipped = Map.of(_skipped);
    _skipped.clear();
    _skippedIds.clear();
    _gaps.clear();
    for (final MapEntry(key: seq, value: change) in skipped.entries) {
      if (held.hasSeen(change.author, change.hlc)) {
        _tracker.addRange(from: seq - 1, to: seq);
      } else {
        _skip(seq, change, held);
      }
    }
  }

  /// Keeps [change], the entry [seq], which a document at [held] refused.
  void _skip(int seq, Change change, VersionVector held) {
    _skipped[seq] = change;
    _skippedIds.add(change.id);
    _gaps.remove(change.id);

    final missing =
        change.deps.where((id) => !held.hasSeen(id.peerId, id.hlc)).toSet();
    // The version cannot tell which one is missing.
    if (missing.isEmpty) {
      missing.add(change.id);
    } else {
      missing.removeAll(_skippedIds);
    }
    for (final id in missing) {
      _gaps.putIfAbsent(id, () => seq);
    }
  }

  /// The document took a state through [seq].
  void onStateIn(int seq) =>
      _tracker.markThrough(min(seq, (_skipped.firstKey() ?? seq + 1) - 1));

  /// The relay has [changes], the push that [message] answers.
  void onAck(RelayAckMessage message, List<Change> changes) {
    _tracker.addRange(from: message.seq - message.count, to: message.seq);
    for (final change in changes) {
      _version.update(change.author, change.hlc);
    }
  }

  bool closesGap(List<Change> changes) =>
      changes.any((change) => _gaps.containsKey(change.id));

  /// A state is asked for. Returns whether a gap waits for one only now.
  bool onGapsAsked() {
    final asked = _askedGaps.length;
    _askedGaps.addAll(_gaps.keys);
    return _askedGaps.length > asked;
  }

  /// The gaps that the state through [seq] should have closed, if one of them
  /// is still to report.
  Set<OperationId> takeUnreportedGaps(int seq, {required bool isAsking}) {
    final left = {
      for (final MapEntry(key: id, value: neededBy) in _gaps.entries)
        if (neededBy <= seq || (_askedGaps.contains(id) && !isAsking)) id,
    };
    _askedGaps.addAll(left);
    if (_reportedGaps.containsAll(left)) {
      return const {};
    }
    _reportedGaps.addAll(left);
    return left;
  }
}
