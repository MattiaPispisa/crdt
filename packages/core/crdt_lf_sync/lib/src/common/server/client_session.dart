// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/fragment.dart';
import 'package:crdt_lf_sync/src/common/common/liveness.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/plugin/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/server.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:meta/meta.dart';

/// Client session on server
///
/// Shared, protocol-agnostic machinery for a single connected client:
///
/// - Handle incoming messages from the [TransportConnection]
/// - Send messages using the [TransportConnection] through a bounded
///   [OutboundQueue]
/// - Send a large message as fragments to a client whose opening message
///   accepts them, and join the fragments it sends
/// - Monitor client liveness ([Protocol.clientTimeout])
/// - Dispatch messages and lifecycle hooks to the [ServerSyncPlugin]s
///
/// Concrete sessions implement [handleTypedMessage] with the
/// protocol-specific message handling.
abstract class ClientSession {
  /// Base constructor for concrete sessions.
  ///
  /// {@template sync_limits}
  /// `null` limits take the `Protocol` defaults. Throws an [ArgumentError]
  /// for a `maxFrameSize` below 1024 bytes.
  /// {@endtemplate}
  ClientSession.base({
    required this.id,
    required TransportConnection connection,
    Compressor? compressor,
    MessageCodec<Message>? messageCodec,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    List<ServerSyncPlugin> plugins = const [],
  })  : _isClosed = false,
        _connection = connection,
        _plugins = plugins,
        _liveness = Liveness(timeout: Protocol.clientTimeout),
        _fragmenter =
            Fragmenter(maxFrameSize: maxFrameSize ?? Protocol.maxFrameSize),
        _reassembler = FragmentReassembler(
          maxMessageSize: maxMessageSize ?? Protocol.maxMessageSize,
        ),
        _sessionEventController = StreamController<SessionEvent>.broadcast(),
        _messageCodec = CompressedCodec<Message>(
          PluginAwareMessageCodec.fromPlugins(
            plugins: plugins,
            defaultCodec: messageCodec ??
                JsonMessageCodec<Message>(
                  toJson: (message) => message.toJson(),
                  fromJson: Message.fromJson,
                ),
          ),
          compressor: compressor ?? NoCompression.instance,
        ) {
    _outboundQueue = OutboundQueue(
      onSend: _connection.send,
      maxBufferSize: maxBufferSize ?? Protocol.maxBufferSize,
    );
    _connection.incoming.listen(
      _handleData,
      onError: _handleConnectionError,
      onDone: _handleConnectionClosed,
    );

    _startHeartbeatMonitoring();
    for (final plugin in _plugins) {
      plugin.onNewSession(this);
    }
  }

  /// Session ID
  final String id;

  /// The transport for the communication with the client
  final TransportConnection _connection;

  /// The plugins to use for this session
  final List<ServerSyncPlugin> _plugins;

  /// Session event controller
  final StreamController<SessionEvent> _sessionEventController;

  /// Timer for monitoring client heartbeat
  Timer? _heartbeatTimer;

  /// Whether the client is still sending
  final Liveness _liveness;

  /// How often the client liveness is checked
  static const Duration _heartbeatInterval = Duration(seconds: 30);

  /// Whether the session is closed
  bool _isClosed;

  /// Session events stream
  Stream<SessionEvent> get events => _sessionEventController.stream;

  /// The documents the client is subscribed to
  final Set<String> _subscribedDocuments = {};

  /// The documents the client is subscribed to
  List<String> get subscribedDocuments => _subscribedDocuments.toList();

  /// Message codec
  final CompressedCodec<Message> _messageCodec;

  /// Bounded, serialized outbound send queue.
  late final OutboundQueue _outboundQueue;

  final Fragmenter _fragmenter;
  final FragmentReassembler _reassembler;
  bool _peerAcceptsFragments = false;

  /// Refuses the client with [code] and [reason], and closes the session.
  ///
  /// A refusal is permanent: the client is told why, the server records it,
  /// and the session ends. Nothing here can be retried into a success.
  @protected
  Future<void> refuse({
    required String documentId,
    required String code,
    required String reason,
  }) async {
    await sendMessage(
      Message.error(documentId: documentId, code: code, message: reason),
    );

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: 'Client refused for document $documentId: $reason',
      ),
    );

    await close();
  }

  /// Refuses a client that speaks another [Protocol.protocolVersion], and
  /// says whether it did.
  ///
  /// The first thing a session checks: two peers that do not agree on the
  /// frames cannot agree on anything carried inside them.
  @protected
  Future<bool> refuseProtocolMismatch({
    required String documentId,
    required int clientVersion,
  }) async {
    if (clientVersion == Protocol.protocolVersion) {
      return false;
    }

    await refuse(
      documentId: documentId,
      code: Protocol.errorUnsupportedProtocolVersion,
      reason: 'The client speaks protocol version $clientVersion, '
          'this server speaks ${Protocol.protocolVersion}.',
    );
    return true;
  }

  /// Send a message to the client
  Future<void> sendMessage(Message message) async {
    if (_isClosed) {
      return addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: 'Session is closed',
        ),
      );
    }

    try {
      final data = _messageCodec.encode(message);

      if (data == null) {
        addSessionEvent(
          SessionEventGeneric(
            sessionId: id,
            type: SessionEventType.error,
            message: 'Failed to encode message: $message. '
                'This message is not supported by any plugin.',
          ),
        );
        return;
      }

      await _fragmenter.enqueue(
        _outboundQueue,
        message: message,
        frame: data,
        codec: _messageCodec,
        peerAcceptsFragments: _peerAcceptsFragments,
      );
    } catch (e) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: 'Failed to send message: $e',
        ),
      );

      // If we can't send, assume connection is dead
      unawaited(_closeSession(reason: 'Failed to send message: $e'));
      rethrow;
    }
  }

  /// Close the session
  Future<void> close() => _closeSession(reason: 'Session manually closed');

  /// Handle incoming data from the transport
  void _handleData(List<int> data) {
    _liveness.touch();

    try {
      var frame = data;
      var message = _messageCodec.decode(frame);
      if (message is FragmentMessage) {
        final joined = _reassembler.join(message, _messageCodec);
        if (joined == null) {
          return;
        }
        frame = joined.frame;
        message = joined.message;
      }
      if (message == null) {
        handleUndecodable(_messageCodec.tryFrameOf(frame));
        return;
      }
      if (message case final OpeningMessage opening) {
        _peerAcceptsFragments = opening.acceptsFragments;
      }
      unawaited(_handleMessage(message));
    } on FragmentReassemblyException catch (e) {
      _handleFragmentError(e);
    } catch (e, stackTrace) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: 'Failed to decode message: $e',
          data: {
            'stackTrace': stackTrace,
          },
        ),
      );
      // A frame that throws on the way in is as undecodable as one that
      // decodes to nothing, and the peer is owed the same answer. Without it
      // the client sits on a connection that works and waits for a reply that
      // is never coming.
      handleUndecodable(_messageCodec.tryFrameOf(data));
    }
  }

  /// Drops a fragmented message and tells the client.
  void _handleFragmentError(FragmentReassemblyException error) {
    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: 'Failed to join a fragmented message: $error',
      ),
    );

    unawaited(
      sendMessage(
        Message.error(
          documentId: '',
          code: error.tooLarge
              ? Protocol.errorMessageTooLarge
              : Protocol.errorInvalidMessage,
          message: error.message,
        ),
      ),
    );
  }

  /// Handle connection error
  void _handleConnectionError(dynamic error) {
    if (_isClosed) {
      return;
    }

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: 'Connection error: $error',
      ),
    );

    // Close the session on connection error
    unawaited(_closeSession(reason: 'Connection error: $error'));
  }

  /// Handle connection closed
  void _handleConnectionClosed() {
    if (_isClosed) {
      return;
    }

    unawaited(_closeSession(reason: 'Client disconnected'));
  }

  /// Handle incoming message
  Future<void> _handleMessage(Message message) async {
    if (_isClosed) {
      return;
    }

    for (final plugin in _plugins) {
      plugin.onMessage(this, message);
    }

    try {
      await handleTypedMessage(message);
    } catch (e) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: 'Failed to handle message: $e',
        ),
      );
    }
  }

  /// Handle a protocol [message], after plugin dispatch.
  ///
  /// Implementations should ignore message types they do not handle.
  /// Thrown errors are reported as [SessionEventType.error] events.
  @protected
  Future<void> handleTypedMessage(Message message);

  /// Called for an incoming [data] frame this session could not read.
  ///
  /// Covers a frame no codec claimed and one that threw on the way in. The
  /// default reports a [SessionEventType.error] event **and answers the peer**
  /// with [Protocol.errorInvalidMessage]: a client that hears nothing back
  /// cannot tell a rejected frame from a slow one, and waits for a reply that
  /// is never coming. Sessions may override it to say something more precise
  /// first (a relay session diagnoses a CRDT-aware sync client that connected
  /// to the wrong server).
  @protected
  void handleUndecodable(List<int> data) {
    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: 'Failed to decode message: $data. '
            'This message is not supported by any plugin.',
      ),
    );

    // Only for a frame that belongs to the protocol. A plugin frame this build
    // cannot read means the peer has a plugin this one does not — a difference
    // in configuration, and answering it would turn every frame of a working
    // connection into an error the peer displays.
    final type = Message.getTypeOrNull(data);
    if (type != null && type >= MessageTypeValue.firstPluginValue) {
      return;
    }

    unawaited(
      sendMessage(
        Message.error(
          // Names no document, because this answer is not about one: the frame
          // it answers did not decode, and it is the frame that would have
          // said which. A client takes an error that names none.
          documentId: '',
          code: Protocol.errorInvalidMessage,
          message: 'This frame could not be read.',
        ),
      ),
    );
  }

  /// Mark this session as subscribed to [documentId].
  ///
  /// When [notifyPlugins] is `true`, fires
  /// [ServerSyncPlugin.onDocumentRegistered] for every plugin.
  @protected
  void registerDocument(String documentId, {bool notifyPlugins = true}) {
    _subscribedDocuments.add(documentId);
    if (!notifyPlugins) {
      return;
    }
    for (final plugin in _plugins) {
      plugin.onDocumentRegistered(this, documentId);
    }
  }

  /// Check if the client is subscribed to [documentId]
  bool isSubscribedTo(String documentId) {
    return _subscribedDocuments.contains(documentId);
  }

  /// Start heartbeat monitoring
  ///
  /// Controls that the client is still alive
  /// by checking if the client has sent a message
  /// in the last [Protocol.clientTimeout]
  void _startHeartbeatMonitoring() {
    _stopHeartbeatMonitoring();
    _heartbeatTimer = Timer.periodic(
      _heartbeatInterval,
      (_) => _checkClientHeartbeat(),
    );
  }

  /// Stop heartbeat monitoring
  void _stopHeartbeatMonitoring() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  /// Check if client is still alive based on last activity
  void _checkClientHeartbeat() {
    if (_isClosed || !_liveness.isExpired) {
      return;
    }

    final timeSinceLastActivity =
        clock.now().difference(_liveness.lastActivity);

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: 'Client timeout - no activity for'
            ' ${timeSinceLastActivity.inSeconds}s',
        data: {
          'timeoutThreshold': Protocol.clientTimeout.inSeconds,
          'lastActivity': _liveness.lastActivity.toIso8601String(),
        },
      ),
    );

    unawaited(_closeSession(reason: 'Client timeout'));
  }

  /// Close the session with reason
  /// Ends the session and closes the socket under it. Runs once.
  Future<void> _closeSession({
    required String reason,
  }) async {
    if (_isClosed) {
      return;
    }

    _isClosed = true;
    _stopHeartbeatMonitoring();
    _outboundQueue.close();

    for (final plugin in _plugins) {
      plugin.onSessionClosed(this);
    }

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.disconnected,
        message: reason,
        data: {
          'lastActivity': _liveness.lastActivity.toIso8601String(),
          'sessionDuration':
              clock.now().difference(_liveness.lastActivity).inSeconds,
        },
      ),
    );

    await tryCatchIgnore(_connection.close);
  }

  /// Dispose the session
  void dispose() {
    unawaited(_closeSession(reason: 'Session disposed'));
    unawaited(_sessionEventController.close());
  }

  /// Emit a [SessionEvent] on [events].
  @protected
  void addSessionEvent(SessionEvent event) {
    if (_sessionEventController.isClosed) {
      return;
    }
    _sessionEventController.add(event);
  }
}
