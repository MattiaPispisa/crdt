// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// What sort of failure a [SyncFault] is.
enum SyncFaultKind {
  /// A connection attempt failed, or a connection timed out or was lost.
  connection,

  /// One side refused the other.
  refusal,

  /// Data or a frame could not be taken in, or a message could not be sent
  /// because it cannot be encoded or is too large.
  data,

  /// A plugin threw.
  plugin,
}

/// A failure of the sync, as a client reports it.
///
/// {@template sync_fault_not_thrown}
/// Faults come on `CRDTSyncClient.faults`: most of them happen in the
/// background, where a `throw` reaches no `catch`.
/// {@endtemplate}
///
/// Sends while the client is offline, a gap that a re-sync fills, a peer that
/// leaves, and what happens after `disconnect` or `dispose` are not faults.
/// A plugin that throws while it is closed is one.
class SyncFault {
  /// Records that [reason] failed with [error].
  const SyncFault({
    required this.reason,
    required this.error,
    this.stackTrace,
    this.kind = SyncFaultKind.data,
  });

  /// What the client was doing, in a few words, ready to log.
  ///
  /// The wording can change in any release: branch on [kind] and [error].
  final String reason;

  /// What was thrown, or the `ErrorMessage` the other side sent.
  final Object error;

  /// Where it was thrown; `null` when there is none, as for an error the other
  /// side sent.
  final StackTrace? stackTrace;

  /// What sort of failure it is.
  final SyncFaultKind kind;

  @override
  String toString() => 'SyncFault(${kind.name}, $reason: $error)';
}
