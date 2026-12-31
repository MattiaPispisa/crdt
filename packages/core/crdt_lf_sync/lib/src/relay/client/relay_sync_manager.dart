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

part 'relay_room.dart';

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
        _pruned = _PrunedChanges(),
        _maxPushBytes =
            (maxMessageSize ?? Protocol.maxMessageSize) - _pushHeaderReserve {
    // Listen to the local changes and enqueue them for the relay
    _localChangesSubscription = document.localChanges.listen(enqueue);
    _noteSnapshot(document.snapshot);
    _eventsSubscription = document.events.listen((event) {
      if (event case DocumentHistoryPruned(:final removed)) {
        _pruned.onPruned(removed.map((change) => change.id), _queue.pending);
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

  final _PrunedChanges _pruned;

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
  int get lastKnownSeq => _room.knownSeq ?? _previousSeq;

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
    final room = _room..requests.onState();

    var lostAuthors = const <PeerId>{};
    try {
      final snapshot = message.snapshot != null
          ? Snapshot.fromBytes(base64Decode(message.snapshot!))
          : null;
      final changes = _decode(message.changes);

      if (!room.isReady) {
        lostAuthors = _findLostAuthors(snapshot, changes);
      }
      if (snapshot != null) {
        mergeUnlessHeld(document, snapshot);
      }
      document.importChanges(_distinct(changes));

      if (snapshot != null) {
        room.log.onSnapshot(snapshot);
      }
      room.log.onImported(changes, message.seq, document.getVersionVector());
    } catch (error, stackTrace) {
      room.onStateFailed(message.seq);
      final isConflict = error is ConcurrentSnapshotException;
      if (isConflict && lostAuthors.isNotEmpty) {
        _noteLostAuthors(room, lostAuthors);
      } else if (!isConflict || room.onConflict()) {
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
    room.log.onStateIn(message.seq);
    _noteLostAuthors(room, lostAuthors);
    for (final withheld in room.onStateIn()) {
      _importRebroadcast(room, withheld);
    }
    if (lostAuthors.isNotEmpty) {
      _askForState(room);
      return false;
    }

    _judgeGaps(room, message.seq);
    _askForState(room);

    // All of it: the ack of the push in flight is still to come.
    _queue.addAll(document.exportChangesNewerThan(room.log.version));
    room.onCompact(message.seq, isAsked: message.compact);

    await flush();
    await _compact(room);
    return true;
  }

  /// Notes [lostAuthors], with one fault for as long as there are some.
  void _noteLostAuthors(_Room room, Set<PeerId> lostAuthors) {
    if (room.onLostAuthors(lostAuthors)) {
      client.reportSyncFault(
        snapshotOnlyFault(
          RelayClientStrings.changesOnlyInSnapshot,
          RelayClientStrings.missingAuthors(lostAuthors),
        ),
      );
    }
  }

  Set<PeerId> _findLostAuthors(Snapshot? snapshot, List<Change> changes) {
    final version = snapshot?.versionVector.mutable() ?? VersionVector({});
    for (final change in changes) {
      version.update(change.author, change.hlc);
    }
    return snapshotOnlyAuthors(
      document,
      serverVersion: version,
      pruned: _pruned.version,
      unsent: _queue.pending,
    );
  }

  void _noteSnapshot(Snapshot? snapshot) {
    if (snapshot != null) {
      _pruned.onSnapshot(snapshot, document.exportChanges(), _queue.pending);
    }
  }

  List<Change> _decode(List<String> blobs) =>
      [for (final blob in blobs) Change.fromBytes(base64Decode(blob))];

  // The room log can hold a change twice, and an import refuses that.
  static List<Change> _distinct(Iterable<Change> changes) =>
      {for (final change in changes) change.id: change}.values.toList();

  /// Imports again the changes skipped so far.
  void _retrySkipped(_Room room) {
    document.importChanges(_distinct(room.log.skipped));
    room.log.onRetried(document.getVersionVector());
  }

  /// Reports the gaps that the state through [seq] should have closed.
  void _judgeGaps(_Room room, int seq) {
    final left =
        room.log.takeUnreportedGaps(seq, isAsking: room.requests.isAsking);
    if (left.isNotEmpty) {
      client.reportSyncFault(
        SyncFault(
          reason: RelayClientStrings.gapInRoomState,
          error: StateError(RelayClientStrings.missingChanges(left)),
          stackTrace: StackTrace.current,
        ),
      );
    }
  }

  /// Asks for the state, when [room] needs it.
  void _askForState(_Room room) {
    if (room.takeRequest()) {
      unawaited(requestState());
      room.requests.awaitLast();
    }
  }

  /// Handles the ack of a push: drops the acknowledged blobs and flushes
  /// what queued up in the meantime.
  Future<void> onAck(RelayAckMessage message) async {
    final room = _room;
    final acked = _queue.ack(message.count);
    room.log.onAck(message, acked);
    acked.forEach(_pruned.onAck);
    room.onCompact(message.seq, isAsked: message.compact);

    await flush();
    await _compact(room);
  }

  /// Uploads the snapshot the relay asked for, once nothing is missing here or
  /// there.
  Future<void> _compact(_Room room) async {
    if (!identical(room, _room) || !_queue.isEmpty) {
      return;
    }
    final seq = room.takeCompaction();
    if (seq != null) {
      await uploadSnapshot(seq);
    }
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
    if (room.withhold(message) || _importRebroadcast(room, message)) {
      _askForState(room);
    }
  }

  /// Returns whether [message] could be read.
  bool _importRebroadcast(_Room room, RelayChangesMessage message) {
    try {
      final changes = _decode(message.changes);
      document.importChanges(_distinct(changes));
      room.log.onImported(changes, message.seq, document.getVersionVector());
      if (room.log.closesGap(changes)) {
        _retrySkipped(room);
      }
      room.onImported(changes);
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
    final upToSeq = min(requestedSeq, _room.log.prefix);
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
    final requests = _room.requests..onSent();
    try {
      await client.sendMessage(
        RelayStateRequestMessage(documentId: document.documentId),
      );
    } catch (_) {
      requests.onSendFailed();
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

/// What left the history of a document, or never was in it: a newer snapshot
/// does not tell that something is missing before it.
class _PrunedChanges {
  _PrunedChanges()
      : version = VersionVector({}),
        _unsent = {};

  /// How far it goes, without what still waits for its ack.
  final VersionVector version;

  // What left the history before its ack.
  final Set<OperationId> _unsent;

  /// The document has [snapshot] and the history [held]; [unsent] waits for
  /// its ack.
  void onSnapshot(Snapshot snapshot, List<Change> held, List<Change> unsent) {
    final ids = {
      for (final MapEntry(key: author, value: clock)
          in snapshot.versionVector.entries)
        OperationId(author, clock),
    }..removeAll(held.map((change) => change.id));
    onPruned(ids, unsent);
  }

  void onPruned(Iterable<OperationId> ids, List<Change> unsent) {
    final unsentIds = {for (final change in unsent) change.id};
    for (final id in ids) {
      if (unsentIds.contains(id)) {
        _unsent.add(id);
      } else {
        version.update(id.peerId, id.hlc);
      }
    }
  }

  void onAck(Change change) {
    if (_unsent.remove(change.id)) {
      version.update(change.author, change.hlc);
    }
  }
}
