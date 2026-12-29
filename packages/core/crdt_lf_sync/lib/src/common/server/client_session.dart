// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/frame_channel.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart'
    show MessageUrgency, OpeningMessage;
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/plugin/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/server.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:crdt_lf_sync/src/common/server/server_strings.dart';
import 'package:meta/meta.dart';

/// Client session on server
///
/// Shared, protocol-agnostic machinery for a single connected client:
///
/// - Handle incoming messages from the [TransportConnection]
/// - Send messages using the [TransportConnection] through a bounded
///   outbound buffer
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
        _undecodableReported = false,
        _isDisposed = false,
        _workInProgress = 0,
        _connection = connection,
        _plugins = plugins,
        _channel = FrameChannel(
          onSend: connection.send,
          timeout: Protocol.clientTimeout,
          maxBufferSize: maxBufferSize ?? Protocol.maxBufferSize,
          maxFrameSize: maxFrameSize ?? Protocol.maxFrameSize,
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
    _connection.incoming.listen(
      _handleData,
      onError: _handleConnectionError,
      onDone: _handleConnectionClosed,
    );

    _startHeartbeatMonitoring();
    _notifyPlugins(
      'onNewSession',
      (plugin) => plugin.onNewSession(this),
      // Nobody listens to [events] yet.
      report: (event) => scheduleMicrotask(() => addSessionEvent(event)),
    );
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

  /// Sends and receives whole frames, and tells whether the client is alive
  final FrameChannel _channel;

  /// How often the client liveness is checked
  static const Duration _heartbeatInterval = Duration(seconds: 30);

  // Keeps a full disk from turning into a tight reconnect loop.
  static const Duration _failureCloseDelay = Duration(seconds: 10);

  /// Whether the session is closed
  bool _isClosed;

  bool _isDisposed;

  /// How many calls of [outliveSession] are running
  int _workInProgress;

  Timer? _closeTimer;

  /// Whether the session is closed
  @internal
  bool get isClosed => _isClosed;

  /// Whether the frame [handleUndecodable] gets already has its error event
  bool _undecodableReported;

  /// Session events stream
  Stream<SessionEvent> get events => _sessionEventController.stream;

  /// The documents the client is subscribed to
  final Set<String> _subscribedDocuments = {};

  /// The documents the client is subscribed to
  List<String> get subscribedDocuments => _subscribedDocuments.toList();

  /// Message codec
  final CompressedCodec<Message> _messageCodec;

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
        message: SessionStrings.refused(documentId, reason),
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
      reason: SessionStrings.protocolMismatch(clientVersion),
    );
    return true;
  }

  /// Like [sendMessage], and says whether the client got the message.
  @internal
  Future<bool> deliver(Message message) => _send(message);

  /// Send a message to the client
  Future<void> sendMessage(Message message) async {
    await _send(message);
  }

  Future<bool> _send(Message message) async {
    if (_isClosed) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: SessionStrings.alreadyClosed,
        ),
      );
      return false;
    }

    try {
      final data = _messageCodec.encode(message);

      if (data == null) {
        addSessionEvent(
          SessionEventGeneric(
            sessionId: id,
            type: SessionEventType.error,
            message: SessionStrings.cannotEncode(message.type.value),
          ),
        );
        return false;
      }

      return await _channel.send(
        data,
        urgent: message.isUrgent,
      );
    } catch (e, stackTrace) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: SessionStrings.sendFailed(e),
          error: e,
          stackTrace: stackTrace,
        ),
      );

      // If we can't send, assume connection is dead
      unawaited(_closeSession(reason: SessionStrings.sendFailed(e)));
      rethrow;
    }
  }

  /// Runs [work], and keeps [events] open until it ends, also after a
  /// [dispose].
  @internal
  Future<void> outliveSession(Future<void> Function() work) async {
    _workInProgress++;
    try {
      await work();
    } finally {
      _workInProgress--;
      _closeEventsWhenDone();
    }
  }

  void _closeEventsWhenDone() {
    if (_isDisposed && _workInProgress == 0) {
      unawaited(_sessionEventController.close());
    }
  }

  /// Runs [work]; when it fails, reports the error and calls
  /// [closeAfterFailure] with [reason].
  @internal
  Future<void> closeWhenFailed(
    Future<void> Function() work, {
    required String reason,
  }) async {
    try {
      await work();
    } catch (e, stackTrace) {
      reportHandleFailure(e, stackTrace);
      closeAfterFailure(reason: reason);
    }
  }

  /// Closes the session with [reason] some time later, unless it ends first,
  /// so that the client connects again.
  ///
  /// Does nothing when a close is already planned.
  @internal
  void closeAfterFailure({required String reason}) {
    if (_isClosed) {
      return;
    }
    _closeTimer ??= Timer(
      _failureCloseDelay,
      () => unawaited(_closeSession(reason: reason)),
    );
  }

  /// Close the session
  Future<void> close() => _closeSession(reason: SessionStrings.manuallyClosed);

  /// Handle incoming data from the transport
  void _handleData(List<int> data) {
    final List<int>? frame;
    try {
      frame = _channel.receive(data);
    } on FragmentReassemblyException catch (e, stackTrace) {
      _handleFragmentError(e, stackTrace);
      return;
    }
    if (frame == null) {
      return;
    }

    final Message? message;
    try {
      message = _messageCodec.decode(frame);
    } catch (e, stackTrace) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: SessionStrings.decodeFailed(e),
          data: {
            'stackTrace': stackTrace,
          },
          error: e,
          stackTrace: stackTrace,
        ),
      );
      // A frame that throws on the way in is as undecodable as one that
      // decodes to nothing, and the peer is owed the same answer. Without it
      // the client sits on a connection that works and waits for a reply that
      // is never coming.
      _undecodableReported = true;
      _handleUndecodable(frame);
      _undecodableReported = false;
      return;
    }

    if (message == null) {
      _handleUndecodable(frame);
      return;
    }
    if (message case final OpeningMessage opening) {
      _channel.peerJoinsFragments = opening.acceptsFragments;
    }
    unawaited(_handleMessage(message));
  }

  /// Runs [handleUndecodable]; what it throws becomes an event.
  void _handleUndecodable(List<int> frame) {
    try {
      handleUndecodable(_messageCodec.tryFrameOf(frame));
    } catch (e, stackTrace) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: SessionStrings.undecodableFailed(e),
          error: e,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  /// Drops a fragmented message and tells the client.
  void _handleFragmentError(
    FragmentReassemblyException error,
    StackTrace stackTrace,
  ) {
    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: SessionStrings.joinFailed(error),
        error: error,
        stackTrace: stackTrace,
      ),
    );

    unawaited(
      tryCatchIgnore(
        () => sendMessage(
          Message.error(
            documentId: '',
            code: error.tooLarge
                ? Protocol.errorMessageTooLarge
                : Protocol.errorInvalidMessage,
            message: error.message,
          ),
        ),
      ),
    );
  }

  /// Handle connection error
  void _handleConnectionError(Object error, StackTrace stackTrace) {
    if (_isClosed) {
      return;
    }

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: SessionStrings.connectionError(error),
        error: error,
        stackTrace: stackTrace,
      ),
    );

    // Close the session on connection error
    unawaited(_closeSession(reason: SessionStrings.connectionError(error)));
  }

  /// Handle connection closed
  void _handleConnectionClosed() {
    unawaited(_closeSession(reason: SessionStrings.clientDisconnected));
  }

  /// Handle incoming message
  Future<void> _handleMessage(Message message) async {
    if (_isClosed) {
      return;
    }

    _notifyPlugins('onMessage', (plugin) => plugin.onMessage(this, message));

    try {
      await handleTypedMessage(message);
    } catch (e, stackTrace) {
      reportHandleFailure(e, stackTrace);
    }
  }

  /// Emits the event of a message whose handling failed with [error].
  @internal
  void reportHandleFailure(Object error, StackTrace stackTrace) {
    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: SessionStrings.handleFailed(error),
        error: error,
        stackTrace: stackTrace,
      ),
    );
  }

  /// Runs [notify] on every plugin; what one throws in [hook] goes to
  /// [report], [addSessionEvent] by default.
  void _notifyPlugins(
    String hook,
    void Function(ServerSyncPlugin plugin) notify, {
    void Function(SessionEvent event)? report,
  }) {
    for (final plugin in _plugins) {
      try {
        notify(plugin);
      } catch (e, stackTrace) {
        (report ?? addSessionEvent)(
          SessionEventGeneric(
            sessionId: id,
            type: SessionEventType.error,
            message: SessionStrings.pluginFailed(plugin.name, hook, e),
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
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
  /// latter already has its error event; for the former the default reports
  /// one, with the type and the size of the frame.
  ///
  /// The default also **answers the peer** with
  /// [Protocol.errorInvalidMessage], unless the frame belongs to a plugin: a
  /// client that hears nothing back waits for a reply that is never coming.
  /// Sessions may override it to say something more precise first. What it
  /// throws becomes an error event.
  @protected
  void handleUndecodable(List<int> data) {
    final type = Message.getTypeOrNull(data);

    if (!_undecodableReported) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: SessionStrings.undecodable(type: type, bytes: data.length),
        ),
      );
    }

    // Only for a frame that belongs to the protocol. A plugin frame this build
    // cannot read means the peer has a plugin this one does not — a difference
    // in configuration, and answering it would turn every frame of a working
    // connection into an error the peer displays.
    if (type != null && type >= MessageTypeValue.firstPluginValue) {
      return;
    }

    unawaited(
      tryCatchIgnore(
        () => sendMessage(
          Message.error(
            // Names no document, because this answer is not about one: the
            // frame it answers did not decode, and it is the frame that would
            // have said which. A client takes an error that names none.
            documentId: '',
            code: Protocol.errorInvalidMessage,
            message: SessionStrings.unreadableFrame,
          ),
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
    _notifyPlugins(
      'onDocumentRegistered',
      (plugin) => plugin.onDocumentRegistered(this, documentId),
    );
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
    _heartbeatTimer = Timer.periodic(
      _heartbeatInterval,
      (_) => _checkClientHeartbeat(),
    );
  }

  /// Check if client is still alive based on last activity
  void _checkClientHeartbeat() {
    if (_isClosed || !_channel.isExpired) {
      return;
    }

    final timeSinceLastActivity = clock.now().difference(_channel.lastActivity);

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.error,
        message: SessionStrings.inactive(timeSinceLastActivity.inSeconds),
        data: {
          'timeoutThreshold': Protocol.clientTimeout.inSeconds,
          'lastActivity': _channel.lastActivity.toIso8601String(),
        },
        error: TimeoutException(
          SessionStrings.silent,
          Protocol.clientTimeout,
        ),
        stackTrace: StackTrace.current,
      ),
    );

    unawaited(_closeSession(reason: SessionStrings.clientTimeout));
  }

  /// Close the session with reason
  /// Ends the session and closes its connection. Runs once.
  Future<void> _closeSession({
    required String reason,
  }) async {
    if (_isClosed) {
      return;
    }

    _isClosed = true;
    _heartbeatTimer?.cancel();
    _closeTimer?.cancel();
    _channel.close();

    _notifyPlugins('onSessionClosed', (plugin) => plugin.onSessionClosed(this));

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.disconnected,
        message: reason,
        data: {
          'lastActivity': _channel.lastActivity.toIso8601String(),
          'sessionDuration':
              clock.now().difference(_channel.lastActivity).inSeconds,
        },
      ),
    );

    await tryCatchIgnore(_connection.close);
  }

  /// Dispose the session
  void dispose() {
    unawaited(_closeSession(reason: SessionStrings.disposed));
    _isDisposed = true;
    _closeEventsWhenDone();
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
