// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/client/central_client_strings.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/common/client/session_client.dart';
import 'package:crdt_lf_sync/src/common/client/snapshot_only_authors.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:meta/meta.dart';

/// {@template central_sync_manager}
/// Keeps a [CRDTDocument] and a [CRDTSessionClient] in step.
///
/// It sends what the document writes locally, and applies what the server
/// sends back.
/// {@endtemplate}
class CentralSyncManager {
  /// {@macro central_sync_manager}
  ///
  /// Subscribes to [CRDTDocument.localChanges] at once; [dispose] ends it.
  CentralSyncManager({
    required this.document,
    required this.client,
  })  : _join = _Join.unconnected(),
        _pruned = VersionVector({}) {
    // Listen to the local changes and send them to the server
    _localChangesSubscription = document.localChanges.listen(sendChange);
  }

  /// The local CRDT document
  final CRDTDocument document;

  /// The client that sends and receives
  final CRDTSessionClient client;

  /// Subscription to the local changes stream
  StreamSubscription<Change>? _localChangesSubscription;

  _Join _join;

  // What the merges pruned: the history left does not tell that something is
  // missing before it.
  final VersionVector _pruned;

  /// Whether the document holds changes that no message can bring to the
  /// server.
  @internal
  bool get isStopped => _join.isStopped;

  /// Starts a new connection, which waits for its first state.
  @internal
  void onOpening() => _join = _Join.opening();

  /// Makes the next state count as the first one.
  @internal
  void onHandshake() => _join.onHandshake();

  /// Asks for a state, since the server lacks something before a change it got.
  ///
  /// Local changes wait for it: one that names nothing before it would hide
  /// what the server lacks.
  @internal
  void onOutOfSync() {
    _join.onOutOfSync();
    unawaited(requestDocumentStatus());
  }

  /// Sends [change] to the server, unless the client is stopped.
  @internal
  Future<void> sendChange(Change change) async {
    if (!_join.canSend) {
      return;
    }
    await tryCatchIgnore(() async {
      await client.sendMessage(
        CentralMessage.change(
          documentId: document.documentId,
          change: change,
        ),
      );
    });
  }

  /// Sends a list of changes to the server
  Future<void> _sendChangesToServer(List<Change> changes) async {
    await tryCatchIgnore(() async {
      await client.sendMessage(
        CentralMessage.changes(
          documentId: document.documentId,
          changes: changes,
        ),
      );
    });
  }

  /// Applies a change
  ///
  /// While a connection waits for its first state, the change is left to that
  /// state.
  ///
  /// {@template sync_manager_apply_failure}
  /// A causal gap is the one failure a resync can close, so it is the only one
  /// answered with [requestDocumentStatus]: re-serving the same document would
  /// fail the same way for any other reason, and asking again is a loop rather
  /// than a recovery.
  ///
  /// Anything else becomes a [SyncFault].
  /// {@macro sync_fault_not_thrown}
  /// {@endtemplate}
  void applyChange(Change change) => applyChanges([change]);

  /// Applies [change], and says whether it left a causal gap.
  ///
  /// {@macro sync_manager_apply_failure}
  bool _applyOne(Change change) {
    // The next state brings it. Its dependencies can be pruned, so it would
    // hide what the document still lacks.
    if (_join.isWaiting) {
      return false;
    }
    if (document.getVersionVector().hasSeen(change.author, change.hlc)) {
      return false;
    }
    try {
      document.applyChange(change);
    } on CausallyNotReadyException {
      return true;
    } catch (error, stackTrace) {
      _reportApplyFailure(change, error, stackTrace);
    }
    return false;
  }

  /// Reports a failure that no resync can fix, naming the change it was on.
  void _reportApplyFailure(Change change, Object error, StackTrace stackTrace) {
    client.reportSyncFault(
      SyncFault(
        reason: CentralClientStrings.applyChange(change.id),
        error: error,
        stackTrace: stackTrace,
      ),
    );
  }

  /// Applies a list of changes.
  ///
  /// Every change is tried, so one the document refuses does not hold back
  /// the ones behind it. One status request covers the whole batch.
  ///
  /// {@macro sync_manager_apply_failure}
  void applyChanges(List<Change> changes) {
    var asks = false;
    for (final change in changes) {
      asks |= _applyOne(change) || _join.lostAuthors.contains(change.author);
    }

    if (asks) {
      _askForState();
    }
  }

  /// Merges a state of the server, then sends what the server lacks.
  ///
  /// Returns whether the state went in. On `false` nothing is sent back: this
  /// peer never took the server's state, so what it holds is not an answer.
  ///
  /// It is also `false`, with one fault per connection, while the snapshot of
  /// [document] holds changes that neither its history nor the server has.
  /// Local changes are not sent until a later state passes this check. After
  /// [onOutOfSync], the fault comes with the second such state.
  ///
  /// A failure becomes a [SyncFault].
  /// {@macro sync_fault_not_thrown}
  bool import({
    required VersionVector serverVersionVector,
    List<Change>? changes,
    Snapshot? snapshot,
  }) {
    final join = _join;
    final owesRequest = join.onStateArrived(
      () => snapshotOnlyAuthors(
        document,
        serverVersion: serverVersionVector,
        pruned: _pruned,
      ),
    );

    switch (_importState(join, snapshot, changes ?? const [])) {
      case _Outcome.joined:
        _sendUnknownChangesToServerSync(
          document.exportChangesNewerThan(serverVersionVector),
        );
        return true;
      case _Outcome.unsure:
        _askForState();
      case _Outcome.lossFound:
        _reportLostAuthors(join.lostAuthors);
      case _Outcome.lossKnown:
      case _Outcome.failed:
        break;
    }
    if (owesRequest) {
      _askForState();
    }
    return false;
  }

  _Outcome _importState(
    _Join join,
    Snapshot? snapshot,
    List<Change> changes,
  ) {
    try {
      _mergeState(snapshot, changes);
    } catch (error, stackTrace) {
      final outcome = join.onMergeFailed(error);
      if (outcome == _Outcome.failed) {
        client.reportSyncFault(
          SyncFault(
            reason: CentralClientStrings.importState,
            error: error,
            stackTrace: stackTrace,
          ),
        );
      }
      return outcome;
    }
    return join.onMerged();
  }

  void _mergeState(Snapshot? snapshot, List<Change> changes) {
    final held = document.snapshot?.versionVector;
    if (snapshot != null &&
        !(held?.isStrictlyNewerOrEqualThan(snapshot.versionVector) ?? false)) {
      try {
        // The merged snapshot covers unsent changes too, so its version is not
        // the one to prune to.
        document
          ..import(snapshot: snapshot, merge: true, pruneHistory: false)
          ..garbageCollect(snapshot.versionVector);
        for (final MapEntry(key: author, value: clock)
            in snapshot.versionVector.entries) {
          _pruned.update(author, clock);
        }
      } on ConcurrentSnapshotException {
        final version = document.getVersionVector();
        if (!version.isStrictlyNewerOrEqualThan(snapshot.versionVector)) {
          rethrow;
        }
      }
    }
    document.import(changes: changes);
  }

  void _reportLostAuthors(Set<PeerId> lostAuthors) {
    client.reportSyncFault(
      SyncFault(
        reason: CentralClientStrings.changesOnlyInSnapshot,
        error: StateError(CentralClientStrings.missingAuthors(lostAuthors)),
        stackTrace: StackTrace.current,
      ),
    );
  }

  /// Send a list of changes that were already exported (synchronous version)
  void _sendUnknownChangesToServerSync(List<Change> changes) {
    if (changes.isEmpty) {
      return;
    }

    // Use unawaited because we can't await in merge (it's not async)
    unawaited(
      _sendChangesToServer(
        // The server applies them one by one.
        [...changes]..sort((a, b) => a.id.compareTo(b.id)),
      ),
    );
  }

  /// Asks for a state; a client that is stopped has one request at a time.
  void _askForState() {
    if (_join.onRequest()) {
      unawaited(requestDocumentStatus());
    }
  }

  /// Requests the document status from the server
  Future<void> requestDocumentStatus() async {
    await tryCatchIgnore(() {
      // Request a snapshot from the server
      return client.sendMessage(
        CentralMessage.documentStatusRequest(
          documentId: document.documentId,
          versionVector: document.getVersionVector(),
        ),
      );
    });
  }

  /// Dispose the resources
  void dispose() {
    unawaited(_localChangesSubscription?.cancel());
  }
}

/// What a [CentralSyncManager] may do with the changes.
enum _Phase {
  /// No connection told anything yet.
  unknown,

  /// The document lacks what the server holds.
  waiting,

  /// The server lacks what only the snapshot of the document holds.
  stopped,

  joined,
}

/// How far the client is in finding out what the server lacks, after the server
/// refused a change.
enum _Recheck { none, asked, askedAgain }

/// How the import of a state ended.
enum _Outcome {
  /// The state went in, and the server can get what it lacks.
  joined,

  /// The server seems to lack something, but the state can be too old to tell.
  unsure,

  /// The client is stopped, and no fault told it on this connection.
  lossFound,

  /// The client is stopped, as a fault already told.
  lossKnown,

  /// The state did not go in, for a reason that is not the loss.
  failed,
}

/// What became of the states of one connection.
///
/// Each method takes one fact, and says what its caller has to do.
class _Join {
  /// Before any connection.
  _Join.unconnected() : this._(_Phase.unknown);

  /// A new connection, which waits for its first state.
  _Join.opening() : this._(_Phase.waiting);

  _Join._(this._phase)
      : _isChecked = false,
        _recheck = _Recheck.none,
        _lostAuthors = const {},
        _hasReportedLoss = false,
        _isAsking = false,
        _wantsState = false;

  _Phase _phase;

  // Whether the snapshot of the document passed against a state.
  bool _isChecked;
  _Recheck _recheck;
  Set<PeerId> _lostAuthors;
  bool _hasReportedLoss;

  // Whether a state was asked for, and whether to ask again after it.
  bool _isAsking;
  bool _wantsState;

  /// The authors of the changes that only the snapshot of the document holds.
  Set<PeerId> get lostAuthors => _lostAuthors;

  bool get isStopped => _lostAuthors.isNotEmpty;

  bool get isWaiting => _phase == _Phase.waiting;

  bool get canSend =>
      _recheck == _Recheck.none &&
      (_phase == _Phase.unknown || _phase == _Phase.joined);

  /// The next state counts as the first one.
  void onHandshake() => _isChecked = false;

  /// The server refused a change.
  void onOutOfSync() {
    if (!isStopped) {
      _isChecked = false;
      _recheck = _Recheck.asked;
    }
  }

  /// A state is wanted. Returns whether to ask for it now.
  bool onRequest() {
    if (!isStopped) {
      return true;
    }
    if (_isAsking) {
      _wantsState = true;
      return false;
    }
    _isAsking = true;
    return true;
  }

  /// A state arrived, and is not merged yet. Returns whether to ask for
  /// another one if it does not go in.
  bool onStateArrived(Set<PeerId> Function() findLostAuthors) {
    final wantsState = _wantsState;
    _isAsking = false;
    _wantsState = false;
    if (!_isChecked) {
      _lostAuthors = findLostAuthors();
    }
    return wantsState;
  }

  /// The document took the state.
  _Outcome onMerged() {
    if (isStopped && _recheck == _Recheck.asked) {
      // The state can be older than the last changes sent.
      _recheck = _Recheck.askedAgain;
      _lostAuthors = const {};
      return _Outcome.unsure;
    }
    _recheck = _Recheck.none;
    if (isStopped) {
      _phase = _Phase.stopped;
      return _loss();
    }
    _phase = _Phase.joined;
    _isChecked = true;
    return _Outcome.joined;
  }

  /// The document refused the state with [error].
  _Outcome onMergeFailed(Object error) {
    _recheck = _Recheck.none;
    if (_phase == _Phase.joined && !isStopped) {
      _isChecked = true;
    } else {
      _phase = _Phase.waiting;
    }
    return isStopped && error is ConcurrentSnapshotException
        ? _loss()
        : _Outcome.failed;
  }

  _Outcome _loss() {
    if (_hasReportedLoss) {
      return _Outcome.lossKnown;
    }
    _hasReportedLoss = true;
    return _Outcome.lossFound;
  }
}
