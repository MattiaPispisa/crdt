// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/server/client_session.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:crdt_lf_sync/src/common/server/event.dart';
import 'package:crdt_lf_sync/src/common/server/server_strings.dart';
import 'package:crdt_lf_sync/src/common/server/session_host.dart';
import 'package:crdt_lf_sync/src/peer/signaling/common/common.dart';
import 'package:crdt_lf_sync/src/peer/signaling/server/signaling_server_strings.dart';
import 'package:meta/meta.dart';

/// Decides whether [peerId] may join [room] with [token]; `false`, or a
/// throw, refuses the join.
///
/// The newer connection of a peer id replaces the older one in the room. To
/// stop a member from taking another member's peer id, bind the token to the
/// `peerId`: accept a token only with the peer id it was issued for.
typedef SignalingAuthorize = FutureOr<bool> Function(
  String room,
  PeerId peerId,
  String? token,
);

/// The signaling host: rooms, presence and forwarding of opaque payloads,
/// with no transport of its own.
///
/// Feed it connections with [SessionHostServer.acceptConnection].
class SignalingHost extends SessionHostServer<SignalingSession> {
  /// Holds up to [maxPeers] peers per room; [authorize] runs on each join
  /// (see [SignalingAuthorize] for a token bound to the peer id). A signal
  /// payload longer than [maxPayloadSize] characters is refused.
  ///
  /// Throws an [ArgumentError] for a [maxPeers] or a [maxPayloadSize] below
  /// 1.
  SignalingHost({
    this.maxPeers = SignalingProtocol.defaultMaxPeers,
    this.maxPayloadSize = SignalingProtocol.defaultMaxPayloadSize,
    SignalingAuthorize? authorize,
    super.compressor,
    super.maxBufferSize,
  })  : _authorize = authorize,
        _rooms = {},
        _accepted = 0 {
    if (maxPeers < 1) {
      throw ArgumentError.value(
        maxPeers,
        'maxPeers',
        '[SignalingHost] must be at least 1',
      );
    }
    if (maxPayloadSize < 1) {
      throw ArgumentError.value(
        maxPayloadSize,
        'maxPayloadSize',
        '[SignalingHost] must be at least 1',
      );
    }
  }

  /// The largest number of peers in one room.
  final int maxPeers;

  /// The longest signal payload forwarded, in characters (not bytes).
  ///
  /// A fragmented frame is refused past twice this, in bytes: signaling
  /// frames are sent whole.
  final int maxPayloadSize;

  final SignalingAuthorize? _authorize;
  final Map<String, Map<PeerId, SignalingSession>> _rooms;

  // How many connections became a session so far.
  int _accepted;

  /// The rooms with at least one peer.
  Set<String> get rooms => Set.unmodifiable(_rooms.keys);

  /// The peers in [room].
  Set<PeerId> peersIn(String room) =>
      Set.unmodifiable(_rooms[room]?.keys ?? const <PeerId>[]);

  @protected
  @override
  String get debugLabel => 'SignalingHost';

  @protected
  @override
  String get startedMessage => SignalingServerStrings.started;

  @protected
  @override
  String get stoppedMessage => SignalingServerStrings.stopped;

  @protected
  @override
  String startFailureMessage(Object error) =>
      SignalingServerStrings.startFailed(error);

  @protected
  @override
  SignalingSession createSession({
    required String id,
    required TransportConnection connection,
  }) {
    return SignalingSession._(
      id: id,
      connection: connection,
      host: this,
      order: _accepted++,
      compressor: compressor,
      maxBufferSize: maxBufferSize,
    );
  }

  @protected
  @override
  Future<void> closeAllSessions() {
    // The peers all go: no leave is worth sending.
    _rooms.clear();
    return super.closeAllSessions();
  }

  @protected
  @override
  void handleSessionEventDisconnected(SessionEventGeneric event) {
    final session = sessionById(event.sessionId);
    if (session != null) {
      _leave(session);
    }
    super.handleSessionEventDisconnected(event);
  }

  Future<void> _join(
    SignalingSession session,
    SignalingJoinMessage message,
  ) async {
    final room = message.documentId;
    final peerId = message.peerId;

    if (session._hasAskedToJoin) {
      return session._reject(
        room,
        Protocol.errorInvalidMessage,
        SignalingServerStrings.alreadyJoined,
      );
    }

    // Set before the first await: a second join frame may already be
    // waiting.
    session._hasAskedToJoin = true;
    if (await session._refuseProtocolMismatch(
      room,
      message.protocolVersion,
    )) {
      return;
    }
    final allowed = await _isAuthorized(room, peerId, message.token);

    // Stopped, or the session closed, while authorize ran.
    if (!isRunning || !identical(sessionById(session.id), session)) {
      return;
    }

    if (!allowed) {
      return session._refuse(
        room,
        SignalingProtocol.errorJoinRefused,
        SignalingServerStrings.joinRefused(room, peerId),
      );
    }

    final peers = _rooms[room] ?? <PeerId, SignalingSession>{};
    final replaced = peers[peerId];
    if (replaced == null && peers.length >= maxPeers) {
      return session._refuse(
        room,
        SignalingProtocol.errorRoomFull,
        SignalingServerStrings.roomFull(room, maxPeers),
      );
    }

    if (replaced != null && replaced._order > session._order) {
      // The join of an older connection can arrive, or be authorized, later.
      return session._refuse(
        room,
        SignalingProtocol.errorPeerReplaced,
        SignalingServerStrings.replaced(room, peerId),
      );
    }

    if (replaced != null) {
      _leave(replaced);
      unawaited(
        tryCatchIgnore(
          () => replaced._refuse(
            room,
            SignalingProtocol.errorPeerReplaced,
            SignalingServerStrings.replaced(room, peerId),
          ),
        ),
      );
    }

    final others = List.of(peers.values);
    peers[peerId] = session;
    _rooms[room] = peers;
    session
      .._room = room
      .._peerId = peerId;

    // Queued before any payload another peer may now send to it.
    _send(
      session,
      SignalingJoinedMessage(
        documentId: room,
        peers: [...others.map((other) => other._peerId!)],
      ),
    );
    for (final other in others) {
      _send(
        other,
        SignalingPeerJoinedMessage(documentId: room, peerId: peerId),
      );
    }

    addServerEvent(
      ServerEvent(
        type: ServerEventType.clientHandshake,
        message: SignalingServerStrings.joined(session.id, room, peerId),
        data: {
          'clientId': session.id,
          'documentId': room,
          'peerId': peerId.toString(),
        },
      ),
    );
  }

  Future<bool> _isAuthorized(String room, PeerId peerId, String? token) async {
    final authorize = _authorize;
    if (authorize == null) {
      return true;
    }
    try {
      return await authorize(room, peerId, token);
    } catch (e, stackTrace) {
      reportServerError(
        SignalingServerStrings.authorizeFailed(room, peerId, e),
        e,
        stackTrace,
      );
      return false;
    }
  }

  /// Takes [session] out of its room and tells the peers left there.
  void _leave(SignalingSession session) {
    final room = session._room;
    final peerId = session._peerId;
    session
      .._room = null
      .._peerId = null;
    if (room == null || peerId == null) {
      return;
    }

    final peers = _rooms[room];
    if (peers == null || !identical(peers[peerId], session)) {
      return;
    }
    peers.remove(peerId);
    if (peers.isEmpty) {
      _rooms.remove(room);
    }

    for (final other in peers.values) {
      _send(
        other,
        SignalingPeerLeftMessage(documentId: room, peerId: peerId),
      );
    }
  }

  void _forward(SignalingSession session, SignalingSignalMessage message) {
    final room = session._room;
    final from = session._peerId;
    if (room == null || from == null || room != message.documentId) {
      return session._reject(
        message.documentId,
        Protocol.errorInvalidMessage,
        SignalingServerStrings.notJoined(message.documentId),
      );
    }

    if (message.payload.length > maxPayloadSize) {
      return session._reject(
        room,
        Protocol.errorMessageTooLarge,
        SignalingServerStrings.payloadTooLarge(maxPayloadSize),
      );
    }

    final target = _rooms[room]?[message.to];
    if (target == null) {
      return session._reject(
        room,
        SignalingProtocol.errorPeerNotFound,
        SignalingServerStrings.notInRoom(room, message.to),
      );
    }

    final forwarded = SignalingSignalMessage(
      documentId: room,
      to: message.to,
      from: from,
      payload: message.payload,
    );
    if (!target._forward(forwarded)) {
      return session._reject(
        room,
        SignalingProtocol.errorPeerBusy,
        SignalingServerStrings.notReading(message.to),
      );
    }
  }

  /// Queues [message] on [session]; a failed send closes that session.
  void _send(SignalingSession session, Message message) {
    unawaited(_sendOrDrop(session, message));
  }
}

Future<void> _sendOrDrop(SignalingSession session, Message message) async {
  try {
    await session.sendMessage(message);
  } catch (_) {
    // sendMessage already reported the failure and closed the session.
  }
}

final _signalingCodec = JsonMessageCodec<Message>(
  toJson: (message) => message.toJson(),
  fromJson: (json) => SignalingMessage.fromJson(json) ?? Message.fromJson(json),
);

/// The session of one connection to a [SignalingHost].
class SignalingSession extends ClientSession {
  SignalingSession._({
    required super.id,
    required super.connection,
    required SignalingHost host,
    required int order,
    super.compressor,
    super.maxBufferSize,
  })  : _host = host,
        _order = order,
        _forwardBudget = (maxBufferSize ?? Protocol.maxBufferSize) ~/ 2,
        super.base(
          messageCodec: _signalingCodec,
          maxMessageSize: 2 * host.maxPayloadSize,
        );

  final SignalingHost _host;

  // A connection accepted later has a greater one.
  final int _order;

  // Forwarded signals hold at most half of the outbound buffer, so the
  // signals of other peers can never overflow it and close this session.
  final int _forwardBudget;
  int _forwardedBytes = 0;
  String? _room;
  PeerId? _peerId;
  bool _hasAskedToJoin = false;

  /// The room this connection joined, `null` while none.
  String? get room => _room;

  /// The peer id of this connection in [room].
  PeerId? get peerId => _peerId;

  @override
  Future<void> handleTypedMessage(Message message) async {
    if (message is SignalingJoinMessage) {
      return _host._join(this, message);
    }
    if (message is SignalingSignalMessage) {
      return _host._forward(this, message);
    }
    if (message is PingMessage) {
      return _handlePing(message);
    }
  }

  Future<void> _handlePing(PingMessage message) async {
    await sendMessage(
      Message.pong(
        documentId: message.documentId,
        originalTimestamp: message.timestamp,
        responseTimestamp: clock.now().millisecondsSinceEpoch,
      ),
    );

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.pingReceived,
        message: SessionStrings.pingReceived,
      ),
    );
  }

  /// Queues [message], a signal of another peer; `false` when this session
  /// has no room for it.
  bool _forward(SignalingSignalMessage message) {
    final size = _signalingCodec.encode(message)!.length;
    if (_forwardedBytes + size > _forwardBudget) {
      return false;
    }
    _forwardedBytes += size;
    unawaited(
      _sendOrDrop(this, message).whenComplete(() => _forwardedBytes -= size),
    );
    return true;
  }

  Future<bool> _refuseProtocolMismatch(String room, int version) {
    return refuseProtocolMismatch(documentId: room, clientVersion: version);
  }

  /// Answers [code] and closes the session.
  Future<void> _refuse(String room, String code, String reason) {
    return refuse(documentId: room, code: code, reason: reason);
  }

  /// Answers [code] and records it; the connection stays up.
  void _reject(String room, String code, String reason) {
    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: reason,
      ),
    );
    unawaited(
      _sendOrDrop(
        this,
        Message.error(documentId: room, code: code, message: reason),
      ),
    );
  }
}
