// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// {@template crdt_exception}
/// Base exception for all CRDT-related errors.
/// {@endtemplate}
class CrdtException implements Exception {
  /// {@macro crdt_exception}
  const CrdtException(this.message);

  /// The message of the exception
  final String message;

  @override
  String toString() => 'CrdtException: $message';
}

/// {@template causally_not_ready_exception}
/// Thrown when a change cannot be applied because its causal dependencies
/// (previous changes) are not yet present in the document's history.
///
/// Apply the missing changes first, or use `CRDTDocument.importChanges`, which
/// skips the changes it cannot apply.
/// {@endtemplate}
class CausallyNotReadyException extends CrdtException {
  /// {@macro causally_not_ready_exception}
  const CausallyNotReadyException(super.message);
}

/// {@template changes_cycle_exception}
/// Thrown when a cycle is detected in the dependency graph of changes,
/// which would violate the causal ordering of operations.
/// {@endtemplate}
class ChangesCycleException extends CrdtException {
  /// {@macro changes_cycle_exception}
  const ChangesCycleException(super.message);
}

/// {@template duplicate_node_exception}
/// Thrown when attempting to add a node (e.g., a change or an element)
/// to a data structure that already contains a node with the same identifier.
/// {@endtemplate}
class DuplicateNodeException extends CrdtException {
  /// {@macro duplicate_node_exception}
  const DuplicateNodeException(super.message);
}

/// {@template missing_dependency_exception}
/// Thrown when a change references a dependency that does not exist
/// in the document's history (the DAG).
/// {@endtemplate}
class MissingDependencyException extends CrdtException {
  /// {@macro missing_dependency_exception}
  const MissingDependencyException(super.message);
}

/// {@template unknown_operation_kind_exception}
/// Thrown when a change **addressed to this handler** carries an operation kind
/// this build cannot decode.
///
/// The change comes from a newer peer: update the app. A sync layer can refuse
/// such peers before they send data, see
/// `CRDTDocument.describeBuildCapabilities`.
/// {@endtemplate}
class UnknownOperationKindException extends CrdtException {
  /// {@macro unknown_operation_kind_exception}
  const UnknownOperationKindException({
    required this.handlerType,
    required this.handlerId,
    required this.kind,
  }) : super('Handler $handlerType($handlerId) cannot decode operation '
            'kind $kind. The change comes from a newer peer.');

  /// The handler type tag carried by the envelope.
  final String handlerType;

  /// The handler instance id carried by the envelope.
  final String handlerId;

  /// The kind byte this build does not know how to decode.
  final int kind;
}

/// {@template handler_already_registered_exception}
/// Thrown when a handler or its kind clashes with one the document already has:
///
/// - a handler constructor runs for an id that is already open;
/// - `CRDTDocument.handler` finds the id open as another kind;
/// - a constructor, `CRDTDocument.handler` or `CRDTDocument.register` brings
///   other formats for a type tag the document already knows.
///
/// Open a handler once and keep it, or use `CRDTDocument.handler`, which
/// returns the open one. Give each format its own tag: for example one per
/// counter scale, and one per aggregate version.
/// {@endtemplate}
class HandlerAlreadyRegisteredException extends CrdtException {
  /// {@macro handler_already_registered_exception}
  const HandlerAlreadyRegisteredException(super.message);
}

/// {@template read_only_document_exception}
/// Thrown when attempting to execute a method on a read-only document, such as
/// a write on the copy that `CRDTDocument.toTimeTravel` returns.
///
/// Write on the live document instead.
/// {@endtemplate}
class ReadOnlyDocumentException extends CrdtException {
  /// {@macro read_only_document_exception}
  const ReadOnlyDocumentException(String methodInvoked)
      : super('Impossible to execute $methodInvoked. '
            'The document is in time travel mode (Read-Only).');
}

/// {@template document_disposed_exception}
/// Thrown when attempting to execute a method on a disposed document.
///
/// After `dispose`, stop using the document and the handlers built on it.
/// {@endtemplate}
class DocumentDisposedException extends CrdtException {
  /// {@macro document_disposed_exception}
  const DocumentDisposedException(String methodInvoked)
      : super('Cannot execute $methodInvoked.'
            ' The document has been disposed.');
}

/// {@template concurrent_snapshot_exception}
/// Thrown when two snapshots of concurrent histories hold the same handler with
/// different bytes, on `CRDTDocument.mergeSnapshot` or on `CRDTDocument.import`
/// with `merge: true`.
///
/// The document stays as it was. Between concurrent histories, exchange changes
/// instead of snapshots.
/// {@endtemplate}
class ConcurrentSnapshotException extends CrdtException {
  /// {@macro concurrent_snapshot_exception}
  const ConcurrentSnapshotException({
    required this.currentId,
    required this.incomingId,
  }) : super('Cannot merge snapshot $incomingId into $currentId: their '
            'versions are concurrent.');

  /// The id of the snapshot the document holds.
  final String currentId;

  /// The id of the snapshot that was refused.
  final String incomingId;
}

/// {@template handler_deleted_exception}
/// Thrown when writing to, opening or building a handler that was deleted with
/// `CRDTDocument.deleteHandler`.
///
/// Check `CRDTDocument.isDeleted` before you open an id again.
/// {@endtemplate}
class HandlerDeletedException extends CrdtException {
  /// {@macro handler_deleted_exception}
  const HandlerDeletedException(this.handlerId)
      : super('Handler $handlerId has been deleted.');

  /// The id of the deleted handler.
  final String handlerId;
}
