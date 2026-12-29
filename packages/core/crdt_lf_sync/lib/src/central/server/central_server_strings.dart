// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// The strings of the server events and error replies of the server-client
/// mode.
@internal
abstract final class CentralServerStrings {
  static const outOfSync = 'Client is out of sync. Please re-sync.';
  static const registryFailed = 'The document registry failed';

  static String documentNotFound(String documentId) =>
      'Document not found: $documentId';

  static String noDocumentForChanges(
    String documentId,
    Iterable<Object> changeIds,
  ) =>
      '${documentNotFound(documentId)}'
      ', cannot apply changes ${changeIds.join(', ')}';

  static String noDocumentForSnapshot(String documentId) =>
      '${documentNotFound(documentId)}, cannot send snapshot';

  static String notSubscribed(
    String documentId,
    Iterable<Object> changeIds,
  ) =>
      'Client is not subscribed to document: $documentId'
      ', cannot apply changes ${changeIds.join(', ')}';

  static String unsupportedClient(Iterable<Object> missing) =>
      'The client cannot read what this document holds: '
      '${missing.join(', ')}.';

  static String handshakeCompleted(String documentId) =>
      'Handshake completed for document $documentId';

  static String changeApplied(String documentId) =>
      'Change received and applied for document $documentId';

  static String applyFailed(Object changeId, Object error) =>
      'Failed to apply change $changeId: $error';

  static String snapshotRequested(String documentId) =>
      'Snapshot request completed for document $documentId';

  static String registrySnapshotsFailed(Object error) =>
      'Error on the snapshots of the document registry: $error';

  static String registryCloseFailed(Object error) =>
      'Error closing the document registry: $error';

  static String snapshotBroadcastFailed(String documentId, Object error) =>
      'Error broadcasting the snapshot of document $documentId: $error';

  static String aligned(String documentId) =>
      'All clients aligned on document $documentId: '
      'snapshot taken and confirmed history pruned';

  static String sessionHandshake(String sessionId, String message) =>
      'Session $sessionId handshake completed: $message';

  static String sessionChangeApplied(String sessionId, String message) =>
      'Session $sessionId change applied: $message';

  static String sessionOutOfSync(String sessionId, String message) =>
      'Session $sessionId out of sync: $message';

  static String sessionStatusRequest(String sessionId, String message) =>
      'Session $sessionId document status request: $message';
}
