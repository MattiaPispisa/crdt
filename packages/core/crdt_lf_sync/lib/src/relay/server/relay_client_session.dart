// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/server/client_session.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:crdt_lf_sync/src/common/server/server_strings.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';
import 'package:crdt_lf_sync/src/relay/server/compaction.dart';
import 'package:crdt_lf_sync/src/relay/server/relay_server_strings.dart';
import 'package:crdt_lf_sync/src/relay/server/relay_session_event.dart';
import 'package:crdt_lf_sync/src/relay/server/snapshot_bounds.dart';
import 'package:crdt_lf_sync/src/relay/server/store.dart';

/// {@template relay_client_session}
/// Relay client session on server.
///
/// Implements the relay protocol on top of [ClientSession]: the session
/// persists pushed change blobs in the [RelayStore] and serves the room
/// state on join, without ever interpreting CRDT data.
///
/// When the store fails to save a push or to read a room, the session reports
/// the error and closes some time later, so that the client connects again.
/// {@endtemplate}
class RelayClientSession extends ClientSession {
  /// {@macro relay_client_session}
  ///
  /// Constructor
  RelayClientSession({
    required super.id,
    required super.connection,
    required RelayStore store,
    required RelayCompactionCoordinator compaction,
    super.compressor,
    MessageCodec<Message>? messageCodec,
    super.maxBufferSize,
    super.maxFrameSize,
    super.maxMessageSize,
    super.plugins,
  })  : _store = store,
        _compaction = compaction,
        super.base(
          messageCodec: messageCodec ??
              JsonMessageCodec<Message>(
                toJson: (message) => message.toJson(),
                fromJson: (json) =>
                    RelayMessage.fromJson(json) ?? Message.fromJson(json),
              ),
        );

  // Keeps a full disk from turning into a tight reconnect loop.
  static const Duration _failureCloseDelay = Duration(seconds: 10);

  /// The relay store
  final RelayStore _store;

  /// The compaction coordinator, shared across the server sessions
  final RelayCompactionCoordinator _compaction;

  /// Client peer ID, from the hello message
  PeerId? _clientAuthor;

  /// The client peer ID, if the client already joined a room.
  PeerId? get clientAuthor => _clientAuthor;

  @override
  Future<void> handleTypedMessage(Message message) async {
    if (message is RelayHelloMessage) {
      return _closeAfterFailure(() => _handleHello(message));
    }
    if (message is RelayPushMessage) {
      return outliveSession(
        () => _closeAfterFailure(() => _handlePush(message)),
      );
    }
    if (message is RelaySnapshotUploadMessage) {
      return _handleSnapshotUpload(message);
    }
    if (message is RelayStateRequestMessage) {
      return _closeAfterFailure(() => _handleStateRequest(message));
    }
    if (message is PingMessage) {
      return _handlePingMessage(message);
    }
  }

  /// Runs [work]; when it fails, reports the error and closes the session
  /// some time later, so that the client connects again.
  Future<void> _closeAfterFailure(Future<void> Function() work) async {
    try {
      await work();
    } catch (e, stackTrace) {
      reportHandleFailure(e, stackTrace);
      closeAfter(_failureCloseDelay, reason: RelayServerStrings.storeFailed);
    }
  }

  @override
  void handleUndecodable(List<int> data) {
    final type = Message.getTypeOrNull(data);

    // Core-protocol frames (below the relay range) reaching a relay server are
    // almost always a CRDT-aware sync client connected to the wrong server.
    // The relay does not decode them (they carry no relay semantics), so they
    // surface here as undecodable — answer with a diagnostic instead of a
    // silent drop. A ping, pong or error here is one of ours, corrupted.
    if (type != null &&
        type < RelayMessageType.relayHello.value &&
        MessageType.values.every((shared) => shared.value != type)) {
      // Logged as well as answered: the operator of the relay is the one who
      // can tell the client it connected to the wrong server, and a reply that
      // leaves no trace here says nothing to them.
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: RelayServerStrings.centralFrameRefused(type),
        ),
      );

      unawaited(
        tryCatchIgnore(
          () => sendMessage(
            Message.error(
              // Names no document: see ClientSession.handleUndecodable.
              documentId: '',
              code: Protocol.errorInvalidMessage,
              message: RelayServerStrings.wrongProtocol,
            ),
          ),
        ),
      );
      return;
    }

    super.handleUndecodable(data);
  }

  /// Handle a join request
  ///
  /// 1. Refuse a client that speaks another protocol version
  /// 1. Register the room subscription (notifying plugins)
  /// 1. Send the persisted room state as a welcome
  Future<void> _handleHello(RelayHelloMessage message) async {
    final documentId = message.documentId;

    final mismatched = await refuseProtocolMismatch(
      documentId: documentId,
      clientVersion: message.protocolVersion,
    );
    if (mismatched || isClosed) {
      return;
    }

    _clientAuthor = message.author;
    registerDocument(documentId);

    if (!await _sendRoomState(documentId)) {
      return;
    }

    addSessionEvent(
      RelaySessionEventJoined(
        sessionId: id,
        message: RelayServerStrings.joined(documentId),
        documentId: documentId,
        author: message.author,
      ),
    );
  }

  /// Handle pushed change blobs
  ///
  /// 1. Persist the blobs (one sequence number per blob)
  /// 1. Emit [RelaySessionEventChangesPushed] so the server rebroadcasts
  ///    the blobs to the other clients in the room
  /// 1. Acknowledge the push
  Future<void> _handlePush(RelayPushMessage message) async {
    final documentId = message.documentId;

    if (!_guardSubscribed(documentId, action: RelayServerStrings.pushChanges)) {
      return;
    }

    if (message.changes.isEmpty) {
      return;
    }

    final seq = await _store.append(documentId, message.changes);

    addSessionEvent(
      RelaySessionEventChangesPushed(
        sessionId: id,
        message: RelayServerStrings.changesPushed(
          documentId,
          message.changes.length,
        ),
        documentId: documentId,
        changes: message.changes,
        seq: seq,
      ),
    );

    final logLength = await _store.logLength(documentId);
    if (isClosed) {
      return;
    }

    await sendMessage(
      RelayAckMessage(
        documentId: documentId,
        seq: seq,
        count: message.changes.length,
        logLength: logLength,
        compact: _compaction.shouldCompact(documentId, logLength),
      ),
    );
  }

  /// Handle a snapshot upload
  ///
  /// 1. Discard a snapshot older than the stored one, or past the last entry
  /// 1. Persist the snapshot, truncating the covered log
  /// 1. Clear the compaction rate limit for the room
  Future<void> _handleSnapshotUpload(
    RelaySnapshotUploadMessage message,
  ) async {
    final documentId = message.documentId;

    if (!_guardSubscribed(
      documentId,
      action: RelayServerStrings.uploadSnapshot,
    )) {
      return;
    }

    if (!acceptsSnapshot(
      upToSeq: message.upToSeq,
      lastSeq: await _store.lastSeq(documentId),
      stored: await _store.getSnapshot(documentId),
    )) {
      return;
    }

    await _store.saveSnapshot(
      documentId,
      RelaySnapshotRecord(
        blob: message.snapshot,
        upToSeq: message.upToSeq,
      ),
    );
    // The room may have changed since the check, and the store has the last
    // word.
    final stored = await _store.getSnapshot(documentId);
    if (stored?.upToSeq != message.upToSeq) {
      return;
    }
    _compaction.reset(documentId);

    addSessionEvent(
      RelaySessionEventSnapshotUploaded(
        sessionId: id,
        message:
            RelayServerStrings.snapshotUploaded(documentId, message.upToSeq),
        documentId: documentId,
        upToSeq: message.upToSeq,
      ),
    );
  }

  /// Handle a state request: reply with the current persisted room state.
  Future<void> _handleStateRequest(RelayStateRequestMessage message) async {
    if (!_guardSubscribed(
      message.documentId,
      action: RelayServerStrings.requestState,
    )) {
      return;
    }

    await _sendRoomState(message.documentId);
  }

  Future<void> _handlePingMessage(PingMessage message) async {
    final pongMessage = Message.pong(
      documentId: message.documentId,
      originalTimestamp: message.timestamp,
      responseTimestamp: clock.now().millisecondsSinceEpoch,
    );
    await sendMessage(pongMessage);

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.pingReceived,
        message: SessionStrings.pingReceived,
      ),
    );
  }

  /// Send the persisted state of [documentId] as a [RelayWelcomeMessage].
  Future<bool> _sendRoomState(String documentId) async {
    final (snapshot, log) = await _readRoom(documentId);
    if (isClosed) {
      return false;
    }

    await sendMessage(
      RelayWelcomeMessage(
        documentId: documentId,
        sessionId: id,
        snapshot: snapshot?.blob,
        changes: log.map((entry) => entry.blob).toList(),
        seq: log.lastOrNull?.seq ?? snapshot?.upToSeq ?? 0,
        logLength: log.length,
        compact: _compaction.shouldCompact(documentId, log.length),
        acceptsFragments: true,
      ),
    );
    return true;
  }

  /// The snapshot of [documentId] and the log after it.
  Future<(RelaySnapshotRecord?, List<RelayLogEntry>)> _readRoom(
    String documentId,
  ) async {
    var snapshot = await _store.getSnapshot(documentId);
    while (true) {
      final log = await _store.readLog(
        documentId,
        afterSeq: snapshot?.upToSeq ?? 0,
      );
      // A snapshot saved in between has truncated the log just read.
      final latest = await _store.getSnapshot(documentId);
      if (latest?.upToSeq == snapshot?.upToSeq) {
        return (snapshot, log);
      }
      snapshot = latest;
    }
  }

  /// Emit an error event (and return `false`) when this session did not
  /// join [documentId].
  bool _guardSubscribed(String documentId, {required String action}) {
    if (isSubscribedTo(documentId)) {
      return true;
    }
    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: RelayServerStrings.notJoined(documentId, action),
      ),
    );
    return false;
  }
}
