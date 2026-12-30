// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/snapshot_only_authors.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/protocol.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/relay/client/pending_queue.dart';
import 'package:crdt_lf_sync/src/relay/client/relay_client.dart';
import 'package:crdt_lf_sync/src/relay/client/relay_client_strings.dart';
import 'package:crdt_lf_sync/src/relay/client/seq_tracker.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';

/// {@template relay_sync_manager}
/// Keeps a [CRDTDocument] and a relay client in step.
///
/// It is responsible for:
/// - enqueueing local [document] changes and pushing them to the relay
///   with at-least-once delivery ([RelayPendingQueue])
/// - importing the room state served by the relay (welcome) and the
///   rebroadcast changes of other clients
/// - answering compaction requests with a snapshot upload that never
///   covers log entries this client has not imported ([RelaySeqTracker])
/// {@endtemplate}
class RelaySyncManager {
  /// {@macro relay_sync_manager}
  ///
  /// Subscribes to [CRDTDocument.localChanges] at once; [dispose] ends it.
  ///
  /// A push carries at most about [maxMessageSize] bytes of changes, one
  /// change at least; `null` takes [Protocol.maxMessageSize].
  RelaySyncManager({
    required this.document,
    required this.client,
    int? maxMessageSize,
  })  : _queue = RelayPendingQueue(),
        _room = _Room(),
        _pruned = VersionVector({}),
        _unsentPruned = {},
        _maxPushBytes =
            (maxMessageSize ?? Protocol.maxMessageSize) - _pushHeaderReserve {
    // Listen to the local changes and enqueue them for the relay
    _localChangesSubscription = document.localChanges.listen(enqueue);
    _noteSnapshot(document.snapshot);
    _eventsSubscription = document.events.listen((event) {
      if (event case DocumentHistoryPruned(:final removed)) {
        _notePruned(removed.map((change) => change.id));
      } else if (event case DocumentSnapshotUpdated(:final snapshot)) {
        _noteSnapshot(snapshot);
      }
    });
  }

  /// The local CRDT document
  final CRDTDocument document;

  /// The relay client
  final RelayClient client;

  /// The at-least-once outbound queue
  final RelayPendingQueue _queue;

  /// What is known of the room on the current connection.
  _Room _room;

  // What left the history, or never was in it: a newer snapshot does not tell
  // that something is missing before it.
  final VersionVector _pruned;

  // What left the history before its ack.
  final Set<OperationId> _unsentPruned;

  /// [lastKnownSeq] until the first state of the current connection.
  int _previousSeq = 0;

  // Room for the push fields around the change blobs.
  static const int _pushHeaderReserve = 1024;

  final int _maxPushBytes;

  /// [dispose] has run, so nothing must reach the client any more.
  bool _disposed = false;

  /// Subscription to the local changes stream
  StreamSubscription<Change>? _localChangesSubscription;

  StreamSubscription<CRDTDocumentEvent>? _eventsSubscription;

  /// Number of local change blobs not yet acknowledged by the relay.
  int get pendingChangesCount => _queue.length;

  /// The last relay log sequence number this client knows to have fully
  /// imported (`0` before the first welcome).
  int get lastKnownSeq =>
      _room.hasState ? _room.tracker.maxContiguous : _previousSeq;

  /// Enqueues [change] for the relay and flushes.
  void enqueue(Change change) {
    _queue.add(change);
    unawaited(flush());
  }

  /// Imports the room state of a welcome, then queues everything the relay
  /// does not hold.
  ///
  /// The state is merged (`merge: true`) into the document: on a reconnect
  /// the document already holds local state that must not be clobbered.
  /// History is kept (`pruneHistory: false`) so this client can later
  /// upload a snapshot covering it.
  ///
  /// A welcome carries the whole room — the snapshot plus the log after it
  /// — so its version vector is exactly what the relay has. Whatever the
  /// document holds beyond that is queued and pushed, whoever wrote it. That
  /// covers three cases with one rule: unacknowledged changes that survived
  /// the reconnect, changes restored from storage after a restart (which
  /// reach the document as imported ones, so nothing else would ever push
  /// them), and changes of another peer the relay lost.
  ///
  /// One limit comes with the version vector: it cannot describe a hole in
  /// the middle of one peer's sequence, only how far that peer got.
  ///
  /// Re-delivering a change the relay already had is harmless: the relay
  /// appends it and every peer discards it as known.
  ///
  /// Returns whether the room state went in; on `false` the join is
  /// abandoned and nothing is pushed.
  ///
  /// It is also `false`, with one fault per connection, while the snapshot of
  /// [document] holds changes that neither its history, the queue nor the
  /// relay has. Nothing is pushed until a later state passes this check.
  ///
  /// A state this client cannot take in becomes a [SyncFault]: one for several
  /// in a row whose snapshot cannot merge.
  /// {@macro sync_fault_not_thrown}
  ///
  /// {@template relay_import_fault}
  /// A relay checks the protocol version and nothing else, so it is this path,
  /// not the CRDT-aware one, that meets unreadable state most often.
  /// {@endtemplate}
  Future<bool> onWelcome(RelayWelcomeMessage message) async {
    final room = _room..states += 1;

    var lostAuthors = const <PeerId>{};
    try {
      final snapshot = message.snapshot != null
          ? Snapshot.fromBytes(base64Decode(message.snapshot!))
          : null;
      final changes = _decode(message.changes);

      if (!room.isReady) {
        lostAuthors = _findLostAuthors(snapshot, changes);
      }
      _import(snapshot, changes);

      if (snapshot != null) {
        room.version = room.version.merged(snapshot.versionVector).mutable();
      }
      _note(room, changes, lastSeq: message.seq);
    } catch (error, stackTrace) {
      if (!room.isReady) {
        room
          ..withholds = true
          // The next state has them too.
          ..withheld.removeWhere((changes) => changes.seq <= message.seq);
      }
      final isConflict = error is ConcurrentSnapshotException;
      if (isConflict && lostAuthors.isNotEmpty) {
        _noteLostAuthors(room, lostAuthors);
      } else if (!isConflict || !room.hasReportedConflict) {
        room.hasReportedConflict |= isConflict;
        client.reportSyncFault(
          SyncFault(
            reason: RelayClientStrings.importRoomState,
            error: error,
            stackTrace: stackTrace,
          ),
        );
      }
      _askForState(room);
      return false;
    }

    _retrySkipped(room);
    room.tracker.markThrough(
      min(message.seq, (room.skipped.firstKey() ?? message.seq + 1) - 1),
    );

    _noteLostAuthors(room, lostAuthors);
    if (room.withholds) {
      // What waits asked for this state.
      room.wantsRecheck = false;
    }
    room
      ..hasState = true
      ..hasReportedConflict = false
      ..withholds = false
      ..withheld.forEach((message) => _importRebroadcast(room, message))
      ..withheld.clear();
    if (lostAuthors.isNotEmpty) {
      _askForState(room);
      return false;
    }

    room.wantsRecheck = false;
    _judgeGaps(room, message.seq);
    _askForState(room);

    // All of it: the ack of the push in flight is still to come.
    _queue.addAll(document.exportChangesNewerThan(room.version));
    if (message.compact) {
      room.compactThrough = message.seq;
    }

    await flush();
    await _compact(room);
    return true;
  }

  /// Notes [lostAuthors], with one fault for as long as there are some.
  void _noteLostAuthors(_Room room, Set<PeerId> lostAuthors) {
    final isFirstLoss = room.lostAuthors.isEmpty;
    room.lostAuthors = lostAuthors;
    if (lostAuthors.isEmpty || !isFirstLoss) {
      return;
    }
    client.reportSyncFault(
      SyncFault(
        reason: RelayClientStrings.changesOnlyInSnapshot,
        error: StateError(RelayClientStrings.missingAuthors(lostAuthors)),
        stackTrace: StackTrace.current,
      ),
    );
  }

  Set<PeerId> _findLostAuthors(Snapshot? snapshot, List<Change> changes) {
    final version = snapshot?.versionVector.mutable() ?? VersionVector({});
    for (final change in changes) {
      version.update(change.author, change.hlc);
    }
    return snapshotOnlyAuthors(
      document,
      serverVersion: version,
      pruned: _pruned,
      unsent: _queue.pending,
    );
  }

  void _noteSnapshot(Snapshot? snapshot) {
    if (snapshot == null) {
      return;
    }
    final held = {for (final change in document.exportChanges()) change.id};
    _notePruned([
      for (final MapEntry(key: author, value: clock)
          in snapshot.versionVector.entries)
        if (OperationId(author, clock) case final id when !held.contains(id))
          id,
    ]);
  }

  void _notePruned(Iterable<OperationId> ids) {
    final unsent = {for (final change in _queue.pending) change.id};
    for (final id in ids) {
      if (unsent.contains(id)) {
        _unsentPruned.add(id);
      } else {
        _pruned.update(id.peerId, id.hlc);
      }
    }
  }

  /// Merges a state. A snapshot that does not merge is skipped when [document]
  /// already holds all it covers.
  void _import(Snapshot? snapshot, List<Change> changes) {
    if (snapshot != null) {
      try {
        document.mergeSnapshot(snapshot, pruneHistory: false);
      } on ConcurrentSnapshotException {
        final held = document.getVersionVector();
        if (!held.isStrictlyNewerOrEqualThan(snapshot.versionVector)) {
          rethrow;
        }
      }
    }
    document.importChanges(_distinct(changes));
  }

  List<Change> _decode(List<String> blobs) =>
      [for (final blob in blobs) Change.fromBytes(base64Decode(blob))];

  // The room log can hold a change twice, and an import refuses that.
  static List<Change> _distinct(Iterable<Change> changes) =>
      {for (final change in changes) change.id: change}.values.toList();

  /// Records [changes], just imported, whose last one is the entry [lastSeq].
  void _note(_Room room, List<Change> changes, {required int lastSeq}) {
    final held = document.getVersionVector();
    var seq = lastSeq - changes.length;
    var heldFrom = seq;
    for (final change in changes) {
      seq++;
      room.version.update(change.author, change.hlc);
      if (held.hasSeen(change.author, change.hlc)) {
        continue;
      }
      room.skip(seq, change, held);
      room.tracker.addRange(from: heldFrom, to: seq - 1);
      heldFrom = seq;
    }
    room.tracker.addRange(from: heldFrom, to: seq);
  }

  /// Imports again the changes skipped so far.
  void _retrySkipped(_Room room) {
    document.importChanges(_distinct(room.skipped.values));

    final held = document.getVersionVector();
    final skipped = Map.of(room.skipped);
    room.forgetSkipped();
    for (final MapEntry(key: seq, value: change) in skipped.entries) {
      if (held.hasSeen(change.author, change.hlc)) {
        room.tracker.addRange(from: seq - 1, to: seq);
      } else {
        room.skip(seq, change, held);
      }
    }
  }

  /// Reports the gaps that the state through [seq] should have closed.
  void _judgeGaps(_Room room, int seq) {
    final left = room.gaps.entries
        .where(
          (gap) =>
              gap.value <= seq ||
              (room.askedGaps.contains(gap.key) && !room.isAsking),
        )
        .map((gap) => gap.key)
        .toSet();
    room.askedGaps.addAll(left);
    if (left.difference(room.reportedGaps).isEmpty) {
      return;
    }
    room.reportedGaps.addAll(left);
    client.reportSyncFault(
      SyncFault(
        reason: RelayClientStrings.gapInRoomState,
        error: StateError(RelayClientStrings.missingChanges(left)),
        stackTrace: StackTrace.current,
      ),
    );
  }

  /// Asks for the state when it can close a gap, one request at a time.
  void _askForState(_Room room) {
    if (room.states == 0 || room.isAsking) {
      return;
    }
    if (!room.wantsRecheck && room.askedGaps.containsAll(room.gaps.keys)) {
      return;
    }
    room
      ..wantsRecheck = false
      ..askedGaps.addAll(room.gaps.keys);
    unawaited(requestState());
    room.awaitedState = room.requests;
  }

  /// Handles the ack of a push: drops the acknowledged blobs and flushes
  /// what queued up in the meantime.
  Future<void> onAck(RelayAckMessage message) async {
    final room = _room;
    room.tracker.addRange(from: message.seq - message.count, to: message.seq);
    for (final change in _queue.ack(message.count)) {
      room.version.update(change.author, change.hlc);
      if (_unsentPruned.remove(change.id)) {
        _pruned.update(change.author, change.hlc);
      }
    }
    if (message.compact) {
      room.compactThrough = message.seq;
    }

    await flush();
    await _compact(room);
  }

  /// Uploads the snapshot the relay asked for, once nothing is missing here or
  /// there.
  Future<void> _compact(_Room room) async {
    final seq = room.compactThrough;
    if (seq == null ||
        !identical(room, _room) ||
        !_queue.isEmpty ||
        room.skipped.isNotEmpty) {
      return;
    }
    room.compactThrough = null;
    await uploadSnapshot(seq);
  }

  /// Imports change blobs rebroadcast by the relay.
  ///
  /// [CRDTDocument.importChanges] de-duplicates, so re-delivered blobs are
  /// harmless. A change that lacks a dependency makes it ask for the state of
  /// the room.
  ///
  /// A change waits until a first state of the connection goes in, and while a
  /// client that stopped pushing could not import the last state. Once a state
  /// has arrived, a change that waits asks for another, one request at a time.
  ///
  /// A blob this client cannot read becomes a [SyncFault].
  /// {@macro sync_fault_not_thrown}
  ///
  /// {@macro relay_import_fault}
  void onChanges(RelayChangesMessage message) {
    final room = _room;
    // It can come after others that only the state holds. Once it is in, the
    // version of the document hides them.
    if (room.withholds) {
      room
        ..withheld.add(message)
        ..wantsRecheck = true;
      _askForState(room);
      return;
    }

    if (_importRebroadcast(room, message)) {
      _askForState(room);
    }
  }

  /// Returns whether [message] could be read.
  bool _importRebroadcast(_Room room, RelayChangesMessage message) {
    try {
      final changes = _decode(message.changes);
      document.importChanges(_distinct(changes));
      _note(room, changes, lastSeq: message.seq);
      if (changes.any((change) => room.gaps.containsKey(change.id))) {
        _retrySkipped(room);
      }
      room.wantsRecheck |=
          changes.any((change) => room.lostAuthors.contains(change.author));
      return true;
    } catch (error, stackTrace) {
      client.reportSyncFault(
        SyncFault(
          reason: RelayClientStrings.importChanges(message.changes.length),
          error: error,
          stackTrace: stackTrace,
        ),
      );
      return false;
    }
  }

  /// Marks the connection as lost.
  ///
  /// The queue keeps the unacknowledged blobs (in-flight included): they are
  /// re-pushed after the next welcome.
  void onConnectionLost() {
    _previousSeq = lastKnownSeq;
    _room = _Room();
    _queue.resetInFlight();
  }

  /// Pushes the oldest queued blobs, if allowed.
  ///
  /// A push is sent only when a welcome was received on the current
  /// connection and no other push is in flight (acks pair with pushes
  /// one-to-one). The next [onAck] pushes the blobs that did not fit.
  Future<void> flush() async {
    if (_disposed || !_room.isReady || _queue.hasInFlight || _queue.isEmpty) {
      return;
    }

    final blobs = <String>[];
    var bytes = 0;
    try {
      for (final change in _queue.pending) {
        final blob = base64Encode(change.toBytes());
        bytes += blob.length + 3;
        if (blobs.isNotEmpty && bytes > _maxPushBytes) {
          break;
        }
        blobs.add(blob);
      }
    } catch (error, stackTrace) {
      client.reportSyncFault(
        SyncFault(
          reason: RelayClientStrings.encodeChanges,
          error: error,
          stackTrace: stackTrace,
        ),
      );
      return;
    }

    _queue.takeInFlight(blobs.length);
    try {
      await client.sendMessage(
        RelayPushMessage(
          documentId: document.documentId,
          changes: blobs,
        ),
      );
    } catch (_) {
      // The push did not go out: return the window to the pending state so
      // the blobs are re-pushed after the reconnect welcome.
      _queue.resetInFlight();
    }
  }

  /// Uploads a snapshot to compact the room log.
  ///
  /// [requestedSeq] is the log position the relay asked to compact. The
  /// upload covers at most [lastKnownSeq]: covering log entries this client
  /// has not imported would lose them for future joiners once the relay
  /// truncates the log.
  Future<void> uploadSnapshot(int requestedSeq) async {
    final upToSeq = min(requestedSeq, _room.tracker.maxContiguous);
    if (_disposed || upToSeq <= 0) {
      return;
    }

    final String snapshot;
    try {
      snapshot = base64Encode(
        document.takeSnapshot(pruneHistory: false).toBytes(),
      );
    } catch (error, stackTrace) {
      client.reportSyncFault(
        SyncFault(
          reason: RelayClientStrings.takeSnapshot,
          error: error,
          stackTrace: stackTrace,
        ),
      );
      return;
    }

    await tryCatchIgnore(
      () => client.sendMessage(
        RelaySnapshotUploadMessage(
          documentId: document.documentId,
          snapshot: snapshot,
          upToSeq: upToSeq,
        ),
      ),
    );
  }

  /// Sends a state request; the relay answers with a welcome carrying the
  /// current persisted room state.
  Future<void> requestState() async {
    if (_disposed) {
      return;
    }
    final room = _room..requests += 1;
    try {
      await client.sendMessage(
        RelayStateRequestMessage(documentId: document.documentId),
      );
    } catch (_) {
      // No state answers it.
      room.requests--;
    }
  }

  /// Dispose the resources
  ///
  /// Marks the manager as gone before it lets the subscription go, so a
  /// [flush] already in flight does not write to a client that is closing.
  Future<void> dispose() async {
    _disposed = true;
    await _localChangesSubscription?.cancel();
    await _eventsSubscription?.cancel();
  }
}

/// What one connection told about the room.
class _Room {
  _Room()
      : tracker = RelaySeqTracker(),
        version = VersionVector({}),
        skipped = SplayTreeMap(),
        _skippedIds = {},
        gaps = {},
        askedGaps = {},
        reportedGaps = {},
        withheld = [],
        lostAuthors = const {};

  /// Which prefix of the room log the document holds.
  final RelaySeqTracker tracker;

  /// How far the changes and the states of the relay got.
  VersionVector version;

  // Whether a state went in.
  bool hasState = false;

  // The changes the document refused, by entry of the log.
  final SplayTreeMap<int, Change> skipped;
  final Set<OperationId> _skippedIds;

  // The dependencies nobody sent, each with the first entry that needs it.
  final Map<OperationId, int> gaps;

  // The gaps a state was asked for, or that one left open.
  final Set<OperationId> askedGaps;
  final Set<OperationId> reportedGaps;

  // Whether the last states, which could not merge, have their fault.
  bool hasReportedConflict = false;

  // Whether a state must go in before the changes do, and those that wait.
  bool withholds = true;
  final List<RelayChangesMessage> withheld;

  // The authors of the changes that only the snapshot of the document holds.
  Set<PeerId> lostAuthors;

  // Whether a change that calls for another state came after the last request.
  bool wantsRecheck = false;

  // The states received, the one of the join included, and those asked for.
  int states = 0;
  int requests = 0;

  // The request that a gap waits for, by its count.
  int awaitedState = 0;

  // The entry a requested snapshot covers at most.
  int? compactThrough;

  /// Whether the changes of the document can go to the relay.
  bool get isReady => hasState && lostAuthors.isEmpty;

  bool get isAsking => states <= awaitedState;

  /// Keeps [change], the entry [seq], which a document at [held] refused.
  void skip(int seq, Change change, VersionVector held) {
    skipped[seq] = change;
    _skippedIds.add(change.id);
    gaps.remove(change.id);

    final missing =
        change.deps.where((id) => !held.hasSeen(id.peerId, id.hlc)).toSet();
    // The version cannot tell which one is missing.
    if (missing.isEmpty) {
      missing.add(change.id);
    } else {
      missing.removeAll(_skippedIds);
    }
    for (final id in missing) {
      gaps.putIfAbsent(id, () => seq);
    }
  }

  void forgetSkipped() {
    skipped.clear();
    _skippedIds.clear();
    gaps.clear();
  }
}
