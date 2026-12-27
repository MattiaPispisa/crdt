// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart' show PeerId;
import 'package:crdt_lf_sync/peer.dart'
    show
        IncomingPeerConnection,
        PeerConnector,
        PeerProtocol,
        SignalingChannel,
        SignalingPayload,
        SyncFault,
        SyncFaultKind,
        TransportConnection;
import 'package:crdt_webrtc_sync/src/data_channel_connection.dart';
import 'package:crdt_webrtc_sync/src/webrtc_signal.dart';
import 'package:webrtc_interface/webrtc_interface.dart'
    show
        RTCDataChannel,
        RTCDataChannelInit,
        RTCIceCandidate,
        RTCPeerConnection,
        RTCPeerConnectionState,
        RTCSessionDescription;

/// Creates an [RTCPeerConnection] from an RTC configuration map, like
/// `createPeerConnection` of `dart_webrtc` or `flutter_webrtc`.
typedef CreatePeerConnection = Future<RTCPeerConnection> Function(
  Map<String, dynamic> configuration,
);

/// One peer connection with one data channel, to or from [peer].
class _Session {
  _Session({required this.peer, required this.id, required this.dialer})
      : result = Completer<DataChannelConnection>(),
        remoteCandidates = [],
        localCandidates = [];

  final PeerId peer;
  final String id;
  final bool dialer;
  final Completer<DataChannelConnection> result;

  // Held until the remote description is set.
  final List<RTCIceCandidate> remoteCandidates;

  // Held until the offer or the answer is sent: the other side drops the
  // signals of a session it does not know yet.
  final List<RTCIceCandidate> localCandidates;
  RTCPeerConnection? peerConnection;
  DataChannelConnection? connection;
  Timer? timeout;
  Future<void>? closing;
  bool remoteDescriptionSet = false;
  bool descriptionSent = false;
  bool answered = false;

  // Whether the other side knows the session: it sent the offer, or this
  // side started to send it.
  bool known = false;

  String get key => sessionKey(peer, id);

  static String sessionKey(PeerId peer, String id) => '$peer/$id';
}

/// A [PeerConnector] on WebRTC: one peer connection with one data channel
/// per connection, negotiated through a [SignalingChannel].
///
/// The offers, answers and ICE candidates travel as signaling payloads.
/// `WebRtcPeerClient` builds one on the WebSocket signaling; build one
/// yourself to put a `TransportPeerClient` on another [SignalingChannel].
class WebRtcPeerConnector implements PeerConnector {
  /// Negotiates through [signaling], and creates the peer connections with
  /// [createPeerConnection] and [configuration].
  ///
  /// [signaling] stays open when this connector closes. A connection that
  /// does not open within [dialTimeout] fails. The other parameters go to
  /// each [DataChannelConnection].
  WebRtcPeerConnector({
    required SignalingChannel signaling,
    required CreatePeerConnection createPeerConnection,
    Map<String, dynamic> configuration = defaultConfiguration,
    Duration dialTimeout = PeerProtocol.dialTimeout,
    int maxBufferedAmount = DataChannelConnection.defaultMaxBufferedAmount,
    int bufferedAmountLowThreshold =
        DataChannelConnection.defaultBufferedAmountLowThreshold,
    Duration closeTimeout = DataChannelConnection.defaultCloseTimeout,
  })  : _signaling = signaling,
        _createPeerConnection = createPeerConnection,
        _configuration = configuration,
        _dialTimeout = dialTimeout,
        _maxBufferedAmount = maxBufferedAmount,
        _bufferedAmountLowThreshold = bufferedAmountLowThreshold,
        _closeTimeout = closeTimeout,
        _zone = Zone.current,
        _random = Random.secure(),
        _sessions = {},
        _incoming = StreamController<IncomingPeerConnection>(),
        _faults = StreamController<SyncFault>.broadcast() {
    checkBufferThresholds(
      high: maxBufferedAmount,
      low: bufferedAmountLowThreshold,
    );
    _incoming.onListen = _listen;
  }

  /// The default RTC configuration: Google's public STUN server.
  static const Map<String, dynamic> defaultConfiguration = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
    ],
  };

  /// The label of the data channel.
  static const String channelLabel = 'crdt_lf';

  final SignalingChannel _signaling;
  final CreatePeerConnection _createPeerConnection;
  final Map<String, dynamic> _configuration;
  final Duration _dialTimeout;
  final int _maxBufferedAmount;
  final int _bufferedAmountLowThreshold;
  final Duration _closeTimeout;
  final Zone _zone;
  final Random _random;
  final Map<String, _Session> _sessions;
  final StreamController<IncomingPeerConnection> _incoming;
  final StreamController<SyncFault> _faults;
  StreamSubscription<SignalingPayload>? _payloads;
  bool _closed = false;

  @override
  Stream<IncomingPeerConnection> get incoming => _incoming.stream;

  @override
  Stream<SyncFault> get faults => _faults.stream;

  /// Opens a peer connection to [peerId] and returns once its data channel
  /// is open.
  @override
  Future<TransportConnection> dial(PeerId peerId) {
    if (_closed) {
      return Future.error(StateError('[WebRtcPeerConnector] is closed.'));
    }
    _listen();
    final session = _open(peerId, _newSessionId(), dialer: true);
    unawaited(_offer(session));
    return session.result.future;
  }

  /// Closes every connection, then ends [incoming] and [faults]. The signaling
  /// channel stays open.
  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    await _payloads?.cancel();
    final sessions = [..._sessions.values];
    for (final session in sessions) {
      _fail(
        session,
        StateError('[WebRtcPeerConnector] is closed.'),
        StackTrace.current,
      );
    }
    await Future.wait(sessions.map(_close));
    // Not awaited: it completes only once a listener takes the done event.
    unawaited(_incoming.close());
    unawaited(_faults.close());
  }

  void _listen() {
    if (_closed) {
      return;
    }
    _payloads ??= _signaling.payloads.listen(_onPayload);
  }

  String _newSessionId() {
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(_random.nextInt(16).toRadixString(16));
    }
    return buffer.toString();
  }

  _Session _open(PeerId peer, String id, {required bool dialer}) {
    final session = _Session(peer: peer, id: id, dialer: dialer);
    _sessions[session.key] = session;
    session.result.future.ignore();
    session.timeout = Timer(_dialTimeout, () {
      _fail(
        session,
        TimeoutException(
          '[WebRtcPeerConnector] the connection with $peer did not open',
          _dialTimeout,
        ),
        StackTrace.current,
      );
    });
    return session;
  }

  void _onPayload(SignalingPayload payload) {
    final signal = WebRtcSignal.decode(payload.payload);
    if (signal == null) {
      if (!WebRtcSignal.isUnknownType(payload.payload)) {
        _reportFault(
          'read a signal of the peer ${payload.from}',
          StateError(
            '[WebRtcPeerConnector] the payload of ${payload.payload.length} '
            'characters is not a WebRTC signal',
          ),
          StackTrace.current,
          SyncFaultKind.data,
        );
      }
      return;
    }
    final session =
        _sessions[_Session.sessionKey(payload.from, signal.session)];
    switch (signal.type) {
      case WebRtcSignalType.offer:
        // A repeated offer, or an offer after close.
        if (session != null || _closed) {
          return;
        }
        _replacePendingAccept(payload.from);
        unawaited(_accept(payload.from, signal));
      case WebRtcSignalType.answer:
        if (session != null && session.dialer && !session.answered) {
          session.answered = true;
          unawaited(_onAnswer(session, signal.sdp!));
        }
      case WebRtcSignalType.candidate:
        if (session != null) {
          _onRemoteCandidate(session, signal.candidate!);
        }
      case WebRtcSignalType.bye:
        if (session != null) {
          _fail(
            session,
            StateError('[WebRtcPeerConnector] ${session.peer} dropped the '
                'connection.'),
            StackTrace.current,
            bye: false,
          );
        }
    }
  }

  // At most one accepted session per peer waits to open: a peer that floods
  // offers cannot pile up peer connections.
  void _replacePendingAccept(PeerId peer) {
    final pending = _sessions.values.where(
      (session) =>
          session.peer == peer &&
          !session.dialer &&
          !session.result.isCompleted,
    );
    for (final session in [...pending]) {
      _fail(
        session,
        StateError('[WebRtcPeerConnector] a newer offer from $peer replaced '
            'this connection.'),
        StackTrace.current,
        report: false,
      );
    }
  }

  Future<void> _offer(_Session session) async {
    try {
      final peerConnection = await _newPeerConnection(session);
      final channel = await peerConnection.createDataChannel(
        channelLabel,
        RTCDataChannelInit()
          ..ordered = true
          ..binaryType = 'binary',
      );
      _attach(session, channel);
      _checkOpen(session);
      final offer = await peerConnection.createOffer();
      await peerConnection.setLocalDescription(offer);
      _checkOpen(session);
      await _sendDescription(
        session,
        WebRtcSignal.offer(session.id, offer.sdp!),
      );
    } catch (error, stackTrace) {
      _fail(session, error, stackTrace);
    }
  }

  Future<void> _accept(PeerId peer, WebRtcSignal offer) async {
    final session = _open(peer, offer.session, dialer: false)..known = true;
    unawaited(
      session.result.future.then(
        (connection) {
          if (!_incoming.isClosed) {
            _incoming.add(
              IncomingPeerConnection(peerId: peer, connection: connection),
            );
          }
        },
        // `_fail` reported it.
        onError: (Object _) {},
      ),
    );
    try {
      final peerConnection = await _newPeerConnection(session);
      peerConnection.onDataChannel = _zone.bindUnaryCallbackGuarded(
        (RTCDataChannel channel) => _attach(session, channel),
      );
      await _setRemoteDescription(
        session,
        RTCSessionDescription(offer.sdp, 'offer'),
      );
      final answer = await peerConnection.createAnswer();
      await peerConnection.setLocalDescription(answer);
      _checkOpen(session);
      await _sendDescription(
        session,
        WebRtcSignal.answer(session.id, answer.sdp!),
      );
    } catch (error, stackTrace) {
      _fail(session, error, stackTrace);
    }
  }

  Future<void> _onAnswer(_Session session, String sdp) async {
    try {
      await _setRemoteDescription(
        session,
        RTCSessionDescription(sdp, 'answer'),
      );
    } catch (error, stackTrace) {
      _fail(session, error, stackTrace);
    }
  }

  Future<RTCPeerConnection> _newPeerConnection(_Session session) async {
    final peerConnection = await _createPeerConnection(
      Map<String, dynamic>.of(_configuration),
    );
    // Closed meanwhile: `_closeSession` does not see this peer connection.
    if (session.closing != null) {
      await _closePeerConnection(peerConnection);
      _checkOpen(session);
    }
    session.peerConnection = peerConnection;
    peerConnection
      ..onIceCandidate = _zone.bindUnaryCallbackGuarded(
        (RTCIceCandidate candidate) => _onLocalCandidate(session, candidate),
      )
      ..onConnectionState = _zone.bindUnaryCallbackGuarded(
        (RTCPeerConnectionState state) {
          final failed =
              state == RTCPeerConnectionState.RTCPeerConnectionStateFailed;
          if (!failed &&
              state != RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
            return;
          }
          final error = StateError('[WebRtcPeerConnector] the peer connection '
              'with ${session.peer} is ${state.name}.');
          final stackTrace = StackTrace.current;
          if (failed && session.result.isCompleted && session.closing == null) {
            // Open: whoever reads the connection learns why it ends.
            session.connection?.reportError(error, stackTrace);
          }
          _fail(session, error, stackTrace);
        },
      );
    return peerConnection;
  }

  void _attach(_Session session, RTCDataChannel channel) {
    // A second channel, or one that arrives after the session closed.
    if (session.connection != null || session.closing != null) {
      unawaited(_ignoreErrors(channel.close));
      return;
    }
    final connection = DataChannelConnection(
      channel,
      maxBufferedAmount: _maxBufferedAmount,
      bufferedAmountLowThreshold: _bufferedAmountLowThreshold,
      closeTimeout: _closeTimeout,
    )..start();
    session.connection = connection;
    unawaited(
      connection.opened.then(
        (_) {
          if (session.closing != null) {
            return;
          }
          session.timeout?.cancel();
          session.result.complete(connection);
        },
        onError: (Object error, StackTrace stackTrace) =>
            _fail(session, error, stackTrace),
      ),
    );
    // The other side closed the channel, or the connection was closed.
    unawaited(
      connection.done.then(
        (_) => _fail(
          session,
          StateError('[WebRtcPeerConnector] the channel with '
              '${session.peer} closed.'),
          StackTrace.current,
        ),
      ),
    );
  }

  Future<void> _setRemoteDescription(
    _Session session,
    RTCSessionDescription description,
  ) async {
    await session.peerConnection!.setRemoteDescription(description);
    session.remoteDescriptionSet = true;
    final pending = [...session.remoteCandidates];
    session.remoteCandidates.clear();
    for (final candidate in pending) {
      _addCandidate(session, candidate);
    }
  }

  void _onRemoteCandidate(_Session session, RTCIceCandidate candidate) {
    if (session.remoteDescriptionSet) {
      _addCandidate(session, candidate);
    } else {
      session.remoteCandidates.add(candidate);
    }
  }

  void _addCandidate(_Session session, RTCIceCandidate candidate) {
    final peerConnection = session.peerConnection;
    if (peerConnection == null || session.closing != null) {
      return;
    }
    // A candidate the platform refuses leaves the others to connect.
    unawaited(
      Future.sync(() => peerConnection.addCandidate(candidate)).then(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          if (session.closing == null) {
            _reportFault(
              'An ICE candidate of the peer ${session.peer} was refused',
              error,
              stackTrace,
            );
          }
        },
      ),
    );
  }

  Future<void> _sendDescription(_Session session, WebRtcSignal signal) async {
    session.known = true;
    await _send(session, signal);
    session.descriptionSent = true;
    final pending = [...session.localCandidates];
    session.localCandidates.clear();
    for (final candidate in pending) {
      _sendCandidate(session, candidate);
    }
  }

  void _onLocalCandidate(_Session session, RTCIceCandidate candidate) {
    if (session.closing != null || candidate.candidate == null) {
      return;
    }
    if (session.descriptionSent) {
      _sendCandidate(session, candidate);
    } else {
      session.localCandidates.add(candidate);
    }
  }

  void _sendCandidate(_Session session, RTCIceCandidate candidate) {
    // A lost candidate leaves the others to connect.
    unawaited(
      _ignoreErrors(
        () => _send(session, WebRtcSignal.candidate(session.id, candidate)),
      ),
    );
  }

  Future<void> _send(_Session session, WebRtcSignal signal) =>
      Future.sync(() => _signaling.send(session.peer, signal.encode()));

  void _checkOpen(_Session session) {
    if (session.closing != null) {
      throw StateError('[WebRtcPeerConnector] the connection with '
          '${session.peer} is closed.');
    }
  }

  /// Fails [session] with [error] if it is not open yet, then closes it;
  /// tells the other side when [bye] and it knows the session. With [report],
  /// a failed accept is a fault: a failed dial reaches its caller.
  void _fail(
    _Session session,
    Object error,
    StackTrace stackTrace, {
    bool bye = true,
    bool report = true,
  }) {
    if (session.closing != null) {
      return;
    }
    if (!session.result.isCompleted) {
      session.result.completeError(error, stackTrace);
      // With the signaling down, it reports the cause itself.
      if (report &&
          !session.dialer &&
          _signaling.connectionStatusValue.isConnected) {
        _reportFault(
          'The connection from the peer ${session.peer} did not open',
          error,
          stackTrace,
        );
      }
      if (bye && session.known) {
        unawaited(
          _ignoreErrors(() => _send(session, WebRtcSignal.bye(session.id))),
        );
      }
    }
    unawaited(_close(session));
  }

  void _reportFault(
    String reason,
    Object error,
    StackTrace stackTrace, [
    SyncFaultKind kind = SyncFaultKind.connection,
  ]) {
    if (!_closed) {
      _faults.add(
        SyncFault(
          reason: reason,
          error: error,
          stackTrace: stackTrace,
          kind: kind,
        ),
      );
    }
  }

  /// Closes the data channel, waits for it to close, then closes the peer
  /// connection. Runs after [_fail].
  Future<void> _close(_Session session) =>
      session.closing ??= _closeSession(session);

  Future<void> _closeSession(_Session session) async {
    session.timeout?.cancel();
    if (identical(_sessions[session.key], session)) {
      _sessions.remove(session.key);
    }
    await session.connection?.close();
    final peerConnection = session.peerConnection;
    session.peerConnection = null;
    if (peerConnection != null) {
      await _closePeerConnection(peerConnection);
    }
  }

  Future<void> _closePeerConnection(RTCPeerConnection peerConnection) async {
    peerConnection
      ..onIceCandidate = null
      ..onConnectionState = null
      ..onDataChannel = null;
    await _ignoreErrors(peerConnection.close);
    await _ignoreErrors(peerConnection.dispose);
  }
}

Future<void> _ignoreErrors(FutureOr<void> Function() action) async {
  try {
    await action();
  } catch (_) {
    // Best effort.
  }
}
