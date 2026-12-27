// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/peer/common/common.dart';

/// Keeps a [CRDTDocument] in step with the other peer of a link.
class PeerSyncManager {
  /// Syncs [document] through the functions of the link: [send] a message,
  /// [reportFault], and [refuse] the other peer.
  PeerSyncManager({
    required this.document,
    required Future<void> Function(Message message) send,
    required void Function(
      String reason,
      Object error, [
      StackTrace? stackTrace,
    ]) reportFault,
    required Future<void> Function({
      required String code,
      required String reason,
      SyncFault? cause,
    }) refuse,
  })  : _send = send,
        _reportFault = reportFault,
        _refuse = refuse,
        _oversized = {};

  /// The document to sync.
  final CRDTDocument document;

  final Future<void> Function(Message message) _send;
  final void Function(String reason, Object error, [StackTrace? stackTrace])
      _reportFault;
  final Future<void> Function({
    required String code,
    required String reason,
    SyncFault? cause,
  }) _refuse;

  // The items larger than the other peer's maxMessageSize, already reported.
  final Set<String> _oversized;

  // Room for the JSON fields of a message around its base64 items.
  static const int _headerReserve = 1024;

  StreamSubscription<Change>? _localChanges;
  bool _isOpen = false;
  PeerId? _remotePeer;
  int? _remoteMaxMessageSize;
  bool _stateInFlight = false;

  // Whether a fault told that this document cannot be encoded: each ping would
  // tell it again.
  bool _encodeFaultReported = false;
  String? _sentSnapshotId;

  /// Listens to the local changes; they are sent only after [onOpen].
  void start() {
    _localChanges = document.localChanges.listen(_sendLocalChange);
  }

  /// The link is open: sends what [remotePeer] lacks at [versionVector], then
  /// each local change, in messages up to [maxMessageSize].
  void onOpen({
    required PeerId remotePeer,
    required VersionVector versionVector,
    required int? maxMessageSize,
  }) {
    _isOpen = true;
    _remotePeer = remotePeer;
    _remoteMaxMessageSize = maxMessageSize;
    unawaited(_sendState(versionVector));
  }

  /// Sends what the other peer lacks at the [versionVector] of its ping.
  void onPing(VersionVector versionVector) {
    // An answer still on its way would be sent again.
    if (_stateInFlight) {
      return;
    }
    unawaited(_sendState(versionVector));
  }

  /// Merges the state the other peer sent; a concurrent snapshot refuses the
  /// link.
  Future<void> importState(PeerStateMessage message) async {
    try {
      document.import(
        snapshot: message.snapshot,
        changes: message.changes,
        merge: true,
        pruneHistory: false,
      );
    } on ConcurrentSnapshotException catch (error, stackTrace) {
      // The later changes of the peer would land on missing history.
      await _refuse(
        code: PeerProtocol.errorConcurrentSnapshot,
        reason: 'The snapshots of ${document.peerId} and $_remotePeer are '
            'concurrent.',
        cause: SyncFault(
          reason: 'The peer holds a snapshot concurrent with this one: a '
              'document synced peer to peer must not prune its history',
          error: error,
          stackTrace: stackTrace,
          kind: SyncFaultKind.refusal,
        ),
      );
    } catch (error, stackTrace) {
      _reportFault(
        'Could not import the state the peer sent',
        error,
        stackTrace,
      );
    }
  }

  /// Applies one change of the other peer.
  void applyChange(Change change) {
    try {
      document.applyChange(change);
    } on CausallyNotReadyException {
      // A gap: the next ping shows it and the peer sends what is missing.
    } on MissingDependencyException {
      // Same as above.
    } catch (error, stackTrace) {
      _reportFault(
        'Could not apply change ${change.id} from the peer',
        error,
        stackTrace,
      );
    }
  }

  /// Stops sending the local changes.
  Future<void> dispose() {
    _isOpen = false;
    return _localChanges?.cancel() ?? Future<void>.value();
  }

  void _sendLocalChange(Change change) {
    if (!_isOpen) {
      return;
    }
    final budget = _budget;
    if (budget != null) {
      final int size;
      try {
        size = _base64Length(change.toBytes().length);
      } catch (error, stackTrace) {
        _encodeFaultReported = true;
        _reportFault(
          'Could not encode change ${change.id} for the peer',
          error,
          stackTrace,
        );
        return;
      }
      if (size > budget) {
        return _reportOversized('change ${change.id}', size);
      }
    }
    unawaited(
      _send(
        PeerChangeMessage(documentId: document.documentId, change: change),
      ),
    );
  }

  /// Sends what a peer at [remote] lacks, if anything.
  Future<void> _sendState(VersionVector remote) async {
    final List<PeerStateMessage> messages;
    try {
      messages = _missingState(remote);
      _encodeFaultReported = false;
    } catch (error, stackTrace) {
      if (!_encodeFaultReported) {
        _encodeFaultReported = true;
        _reportFault(
          'Could not prepare the state for the peer',
          error,
          stackTrace,
        );
      }
      return;
    }
    if (messages.isEmpty) {
      return;
    }
    _sentSnapshotId = messages.first.snapshot?.id ?? _sentSnapshotId;

    _stateInFlight = true;
    try {
      for (final message in messages) {
        await _send(message);
      }
    } finally {
      _stateInFlight = false;
    }
  }

  /// The messages that bring a peer at [remote] up to date.
  List<PeerStateMessage> _missingState(VersionVector remote) {
    final changes = document.exportChangesNewerThan(remote);
    var snapshot = _snapshotFor(remote);
    // A snapshot the peer could not merge would fail again: once per link.
    if (snapshot != null && snapshot.id == _sentSnapshotId) {
      snapshot = null;
    }
    if (snapshot == null && changes.isEmpty) {
      return const [];
    }
    return _stateMessages(snapshot, changes);
  }

  /// [snapshot] and [changes] in messages under the other peer's
  /// maxMessageSize, in order, up to the first item larger than it.
  List<PeerStateMessage> _stateMessages(
    Snapshot? snapshot,
    List<Change> changes,
  ) {
    PeerStateMessage message(Snapshot? snapshot, List<Change> changes) =>
        PeerStateMessage(
          documentId: document.documentId,
          snapshot: snapshot,
          changes: changes,
        );

    final budget = _budget;
    if (budget == null) {
      return [message(snapshot, changes)];
    }

    final messages = <PeerStateMessage>[];
    var batchSnapshot = snapshot;
    var batch = <Change>[];
    var bytes = 0;
    if (snapshot != null) {
      bytes = _base64Length(snapshot.toBytes().length);
      if (bytes > budget) {
        _reportOversized('snapshot ${snapshot.id}', bytes);
        return messages;
      }
    }
    for (final change in changes) {
      final size = _base64Length(change.toBytes().length) + 3;
      if (size > budget) {
        // The changes after it may depend on it.
        _reportOversized('change ${change.id}', size);
        break;
      }
      if (bytes + size > budget) {
        messages.add(message(batchSnapshot, batch));
        batchSnapshot = null;
        batch = [];
        bytes = 0;
      }
      batch.add(change);
      bytes += size;
    }
    if (batchSnapshot != null || batch.isNotEmpty) {
      messages.add(message(batchSnapshot, batch));
    }
    return messages;
  }

  /// The bytes of base64 items a message to the other peer may carry, `null`
  /// while it did not say.
  int? get _budget {
    final max = _remoteMaxMessageSize;
    if (max == null) {
      return null;
    }
    return max - _headerReserve - document.documentId.length;
  }

  static int _base64Length(int bytes) => (bytes + 2) ~/ 3 * 4;

  void _reportOversized(String item, int size) {
    if (!_oversized.add(item)) {
      return;
    }
    _reportFault(
      'The peer takes messages up to $_remoteMaxMessageSize bytes: raise its '
      'maxMessageSize',
      StateError('[PeerSyncManager] $item needs $size bytes'),
      StackTrace.current,
    );
  }

  /// The snapshot, when a peer at [remote] lacks changes it covers.
  Snapshot? _snapshotFor(VersionVector remote) {
    // Sent even when the log may still hold those changes: that cannot be
    // told, since a change written after a prune has no deps on the pruned
    // ones.
    final snapshot = document.snapshot;
    if (snapshot == null ||
        remote.isStrictlyNewerOrEqualThan(snapshot.versionVector)) {
      return null;
    }
    return snapshot;
  }
}
