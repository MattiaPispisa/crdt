// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';

import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/plugin/server.dart';
import 'package:crdt_lf_sync/src/common/server/client_session.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:crdt_lf_sync/src/common/server/event.dart';
import 'package:crdt_lf_sync/src/common/server/server_strings.dart';
import 'package:crdt_lf_sync/src/common/server/sync_server.dart';
import 'package:meta/meta.dart';

/// The lifecycle of a [SessionHostServer].
///
/// `idle` and `stopped` differ only in history: both refuse connections, but
/// `stopped` says the host ran once. `disposed` is terminal.
enum SessionHostState {
  /// Built, never started. Refuses connections unless the host can start
  /// itself (see [SessionHostServer.ownsTransport]).
  idle,

  /// Accepting connections.
  running,

  /// Stopped, and startable again.
  stopped,

  /// Disposed. Terminal: the event stream is closed and nothing restarts.
  disposed,
}

/// {@template session_host_server}
/// A [CRDTSyncServer] that owns **sessions**, not a transport.
///
/// Everything a server does once a peer is connected — keeping the session
/// map, broadcasting, reporting [ServerEvent]s, tearing sessions down — lives
/// here, and none of it mentions a transport. A concrete host supplies the
/// sessions ([createSession]) and the handling of its own protocol's session
/// events ([handleSessionEvent]).
///
/// Connections arrive through [acceptConnection], which is the seam every
/// transport shares: `dart:io` hosts call it after upgrading an `HttpRequest`,
/// and an embedder (another runtime, a test) calls it with whatever
/// [TransportConnection] it already holds.
///
/// ## Plugins are per host
///
/// A [ServerSyncPlugin] binds to the host it is given to, once. Handing the
/// same plugin instance to two hosts throws a `LateInitializationError` far
/// from the line that caused it — build a fresh plugin per host.
/// {@endtemplate}
abstract class SessionHostServer<S extends ClientSession>
    extends CRDTSyncServer {
  /// {@macro session_host_server}
  ///
  /// {@macro sync_limits}
  SessionHostServer({
    Compressor? compressor,
    this.messageCodec,
    this.maxBufferSize,
    this.maxFrameSize,
    this.maxMessageSize,
    super.plugins,
  })  : compressor = compressor ?? NoCompression.instance,
        _serverEventController = StreamController<ServerEvent>.broadcast() {
    final maxFrameSize = this.maxFrameSize;
    if (maxFrameSize != null) {
      FrameFragmenter.checkMaxFrameSize(maxFrameSize);
    }
  }

  /// Compressor handed to every session this host creates.
  @protected
  final Compressor compressor;

  /// Message codec handed to every session this host creates.
  ///
  /// `null` lets the session pick the default codec for its mode.
  @protected
  final MessageCodec<Message>? messageCodec;

  /// Maximum outbound buffer size per client session (bytes).
  @protected
  final int? maxBufferSize;

  /// The largest frame a session sends whole (bytes); `null` for
  /// [Protocol.maxFrameSize].
  @protected
  final int? maxFrameSize;

  /// The cap on the fragmented messages a session joins (bytes); `null` for
  /// [Protocol.maxMessageSize].
  @protected
  final int? maxMessageSize;

  final Map<String, S> _sessions = {};

  final StreamController<ServerEvent> _serverEventController;

  SessionHostState _state = SessionHostState.idle;

  // The latest `start` or `stop` still running: at most one of the two is set.
  Future<bool>? _starting;
  Future<void>? _stopping;

  Future<void>? _disposing;

  bool get _disposeCalled => _disposing != null;

  /// Where this host is in its lifecycle.
  SessionHostState get state => _state;

  /// Whether this host accepts sessions and does its background work.
  ///
  /// A host embedded in another server has no transport of its own, and can
  /// still be running.
  bool get isRunning => _state == SessionHostState.running;

  // A getter, not a constructor parameter: a parameter would need an explicit
  // `super(...)` call in every subclass, and Dart forbids mixing that with
  // the `super.plugins` parameter the public constructors already use.
  /// Whether this host owns the transport it serves on.
  ///
  /// `false` (the default) means something else accepts the connections and
  /// hands them over — so [start] binds nothing, and the first
  /// [acceptConnection] starts the host implicitly. `true` means [start] and
  /// [stop] drive the transport through [onStart], [onStarted] and [onStop].
  @protected
  bool get ownsTransport => false;

  /// Active sessions, by id.
  @protected
  Map<String, S> get sessions => UnmodifiableMapView(_sessions);

  /// The session with [id], if this host still holds it.
  @protected
  S? sessionById(String id) => _sessions[id];

  @override
  Stream<ServerEvent> get serverEvents => _serverEventController.stream;

  /// Name of the concrete host, used in diagnostics.
  @protected
  String get debugLabel;

  /// Message of the [ServerEventType.started] event.
  @protected
  String get startedMessage => SessionHostStrings.started;

  /// Message of the [ServerEventType.stopped] event.
  @protected
  String get stoppedMessage => SessionHostStrings.stopped;

  /// Message of the [ServerEventType.error] event reported when [start] fails.
  @protected
  String startFailureMessage(Object error) =>
      SessionHostStrings.startFailed(error);

  /// Create the session for a newly accepted [connection].
  @protected
  S createSession({
    required String id,
    required TransportConnection connection,
  });

  /// Handle a [SessionEvent] from one of this host's sessions.
  ///
  /// The base handles the events every mode shares ([SessionEventType]).
  /// Overrides deal with their own protocol's events first and forward the
  /// rest with `super.handleSessionEvent(event)`. What it throws becomes an
  /// error event.
  @protected
  // `async` lets one switch return both void and Future handlers.
  // ignore: unnecessary_async
  FutureOr<void> handleSessionEvent(SessionEvent event) async {
    if (event is SessionEventGeneric) {
      switch (event.type) {
        case SessionEventType.error:
          return handleSessionEventError(event);

        case SessionEventType.pingReceived:
          return handleSessionEventPingReceived(event);

        case SessionEventType.disconnected:
          return handleSessionEventDisconnected(event);
      }
    }
  }

  /// Bring up the transport this host owns. Only called when [ownsTransport].
  ///
  /// Runs before the [ServerEventType.started] event, so anything the event's
  /// message reports (a host and port, say) is already known.
  ///
  /// Throws [UnimplementedError] unless overridden: a host that claims its
  /// transport must also drive it.
  ///
  /// {@template session_host_hook}
  /// Do not await [start], [stop] or [dispose] here: they can wait for this
  /// hook.
  /// {@endtemplate}
  @protected
  Future<void> onStart() async => throw _missingHook('onStart');

  /// Start serving requests. Only called when [ownsTransport].
  ///
  /// Runs after the host is [isRunning], so a connection accepted
  /// synchronously finds a host that is already up.
  ///
  /// Throws [UnimplementedError] unless overridden.
  ///
  /// {@macro session_host_hook}
  @protected
  Future<void> onStarted() async => throw _missingHook('onStarted');

  /// Tear down the transport this host owns. Only called when [ownsTransport].
  ///
  /// Throws [UnimplementedError] unless overridden.
  ///
  /// {@macro session_host_hook}
  @protected
  Future<void> onStop() async => throw _missingHook('onStop');

  UnimplementedError _missingHook(String hook) {
    return UnimplementedError(
      '[$debugLabel] ownsTransport is true but $hook() is not overridden. '
      'Override onStart(), onStarted() and '
      'onStop() to drive the transport this host owns',
    );
  }

  /// Runs each time this host becomes [isRunning]: on [start], or on the
  /// first [acceptConnection] of a host that does not own its transport.
  @protected
  void onRunning() {}

  /// Release what this host holds beyond its sessions and plugins.
  ///
  /// Runs while the event stream is still open, so a failure here can still
  /// be reported. Do not await [dispose] here: it waits for this hook.
  @protected
  Future<void> onDispose() async {}

  /// Register [connection] as a new session and return it.
  ///
  /// Returns `null` — after closing [connection] — when this host cannot take
  /// it: [dispose] was called, it was stopped, or [sessionId] is taken.
  /// Closing is the point: the caller handed over a live connection, and a
  /// refusal that left it open would leak it for the lifetime of the process.
  ///
  /// [sessionId] overrides the generated identifier. Only pass one that is
  /// unguessable — it is echoed to the client and used as a broadcast
  /// identity, so a predictable id lets a peer impersonate another.
  S? acceptConnection(
    TransportConnection connection, {
    String? sessionId,
  }) {
    if (_disposeCalled) {
      // Refused without an event: there may be nobody left to tell. Closing
      // the connection is the part that matters — the caller handed over a
      // live connection.
      unawaited(tryCatchIgnore(connection.close));
      return null;
    }

    if (_state == SessionHostState.stopped) {
      return _refuseConnection(
        connection,
        SessionHostStrings.hostStopped,
      );
    }

    if (_state == SessionHostState.idle) {
      if (ownsTransport) {
        // A host that owns its transport cannot be handed a connection before
        // it has started: something is accepting on its behalf.
        return _refuseConnection(connection, SessionHostStrings.hostNotStarted);
      }
      // Embedded in another server: the connection is the start signal.
      _markRunning();
    }

    final id = sessionId ?? generateSessionId();

    if (_sessions.containsKey(id)) {
      return _refuseConnection(
        connection,
        SessionHostStrings.idInUse(id),
      );
    }

    final session = createSession(id: id, connection: connection);
    _sessions[id] = session;

    addServerEvent(
      ServerEvent(
        type: ServerEventType.clientConnected,
        message: SessionHostStrings.clientConnected(id),
        data: {
          'clientId': id,
        },
      ),
    );

    session.events.listen(
      _runSessionEvent,
      onDone: () {
        // A new session may hold the id by now: leave that one alone.
        final current = _sessions[id];
        if (current == null || identical(current, session)) {
          handleSessionClosed(id);
        }
      },
      onError: (dynamic error) => handleSessionError(id, error),
    );

    return session;
  }

  /// Runs [handleSessionEvent]; what it throws becomes an event.
  Future<void> _runSessionEvent(SessionEvent event) async {
    try {
      await handleSessionEvent(event);
    } catch (e, stackTrace) {
      reportServerError(
        SessionHostStrings.eventFailed(event.sessionId, e),
        e,
        stackTrace,
        data: {
          'clientId': event.sessionId,
        },
      );
    }
  }

  /// Closes [connection] and reports the refusal.
  S? _refuseConnection(TransportConnection connection, String reason) {
    unawaited(tryCatchIgnore(connection.close));

    addServerEvent(
      ServerEvent(
        type: ServerEventType.error,
        message: SessionHostStrings.connectionRefused(reason),
      ),
    );

    return null;
  }

  @override
  Future<bool> start() {
    if (_disposeCalled) {
      // Terminal, and silent for the same reason as a refused connection:
      // there may be nobody left to tell.
      return Future.value(false);
    }

    final stopping = _stopping;
    _stopping = null;

    // Nothing to share: this host is running before `start` returns.
    if (!ownsTransport) {
      return _start(null);
    }

    final pending = _starting;
    if (pending != null) {
      return pending;
    }

    late final Future<bool> starting;
    starting = _start(stopping).whenComplete(() {
      if (identical(_starting, starting)) {
        _starting = null;
      }
    });
    return _starting = starting;
  }

  Future<bool> _start(Future<void>? stopping) async {
    if (stopping != null) {
      await tryCatchIgnore(() => stopping);
      if (_disposeCalled) {
        return false;
      }
    }

    if (_state == SessionHostState.running) {
      return true;
    }

    try {
      final previous = _state;

      if (ownsTransport) {
        await onStart();
        if (_disposeCalled) {
          await onStop();
          return false;
        }
      }

      _markRunning();

      if (ownsTransport) {
        try {
          await onStarted();
        } catch (_) {
          // Not running after all, so that the next `start` tries again.
          _state = previous;
          await closeAllSessions();
          await tryCatchIgnore(onStop);
          rethrow;
        }
      }

      return !_disposeCalled;
    } on Exception catch (e, stackTrace) {
      // Only exceptions: a failed bind is reported as an event, a programming
      // error (a missing transport hook, say) must surface.
      reportServerError(startFailureMessage(e), e, stackTrace);
      return false;
    }
  }

  @override
  Future<void> stop() {
    final pending = _stopping;
    if (pending != null) {
      return pending;
    }

    final starting = _starting;
    _starting = null;

    final completer = Completer<void>();
    final stopping = _stopping = completer.future;
    completer.complete(
      _stop(starting).whenComplete(() {
        if (identical(_stopping, stopping)) {
          _stopping = null;
        }
      }),
    );
    return stopping;
  }

  Future<void> _stop(Future<bool>? starting) async {
    // With no start under way, the state changes before `stop` returns.
    if (starting != null) {
      await tryCatchIgnore(() => starting);
    }

    if (_state != SessionHostState.running) {
      return;
    }

    _state = SessionHostState.stopped;

    await closeAllSessions();

    if (ownsTransport) {
      await onStop();
    }

    _addLateEvent(
      ServerEvent(
        type: ServerEventType.stopped,
        message: stoppedMessage,
      ),
    );
  }

  @override
  Future<void> dispose() {
    if (_disposing case final disposing?) {
      return disposing;
    }

    final completer = Completer<void>();
    final disposing = _disposing = completer.future;
    completer.complete(_dispose());
    return disposing;
  }

  Future<void> _dispose() async {
    try {
      await stop();
    } catch (e, stackTrace) {
      reportServerError(SessionHostStrings.stopFailed(e), e, stackTrace);
    }

    for (final plugin in plugins) {
      try {
        plugin.dispose();
      } catch (e, stackTrace) {
        reportServerError(
          SessionStrings.pluginFailed(plugin.name, 'dispose', e),
          e,
          stackTrace,
        );
      }
    }

    // Before the event controller, so a failure to release what the host
    // holds — a registry with writes still waiting, say — still reaches a
    // listener.
    try {
      await onDispose();
    } catch (e, stackTrace) {
      reportServerError(SessionHostStrings.disposeFailed(e), e, stackTrace);
    }

    _state = SessionHostState.disposed;

    unawaited(_serverEventController.close());
  }

  @override
  Future<void> sendMessageToClient(String clientId, Message message) async {
    final session = _sessions[clientId];
    if (session != null) {
      await session.sendMessage(message);
      _addLateEvent(
        ServerEvent(
          type: ServerEventType.messageSent,
          message: SessionHostStrings.messageSent(clientId),
          data: {
            'clientId': clientId,
          },
        ),
      );
    }
  }

  @override
  Future<void> broadcastMessage(
    Message message, {
    List<String>? excludeClientIds,
  }) async {
    final documentId = message.documentId;
    final receivers = _sessions.values
        .where(
          (session) =>
              !(excludeClientIds?.contains(session.id) ?? false) &&
              session.isSubscribedTo(documentId),
        )
        .toList();

    final sent = await Future.wait([
      for (final session in receivers) _sendBroadcast(session, message),
    ]);
    final sessionsReached = sent.nonNulls.toList();

    if (sessionsReached.isNotEmpty) {
      _addLateEvent(
        ServerEvent(
          type: ServerEventType.messageBroadcasted,
          message: SessionHostStrings.broadcasted(sessionsReached.length),
          data: {
            'documentId': documentId,
            'sessionsReached': sessionsReached,
            'message': message.toJson(),
          },
        ),
      );
    }
  }

  Future<String?> _sendBroadcast(S session, Message message) async {
    try {
      return await session.deliver(message) ? session.id : null;
    } catch (e, stackTrace) {
      // A failing client must not prevent the broadcast from reaching the
      // remaining healthy clients. `sendMessage` already closed the failing
      // session; just record the error.
      reportServerError(
        SessionHostStrings.broadcastFailed(session.id, e),
        e,
        stackTrace,
        data: {
          'clientId': session.id,
          'documentId': message.documentId,
        },
      );
      return null;
    }
  }

  /// Gracefully close every session the host holds when this is called.
  ///
  /// Each close is guarded so one failing session does not prevent the others
  /// (and the transport under them) from being torn down.
  @protected
  Future<void> closeAllSessions() async {
    final closing = Set.of(_sessions.values);

    await Future.wait([
      for (final session in closing) tryCatchIgnore(session.close),
    ]);

    // Not `clear`: an embedded host may have started again in the meantime.
    _sessions.removeWhere((_, session) => closing.contains(session));
  }

  /// Report a session-level error.
  @protected
  void handleSessionEventError(SessionEventGeneric event) {
    addServerEvent(
      ServerEvent(
        type: ServerEventType.error,
        message:
            SessionHostStrings.sessionError(event.sessionId, event.message),
        data: event.data,
        error: event.error,
        stackTrace: event.stackTrace,
      ),
    );
  }

  /// Report a ping from a client.
  @protected
  FutureOr<void> handleSessionEventPingReceived(SessionEventGeneric event) {
    addServerEvent(
      ServerEvent(
        type: ServerEventType.clientPingRequest,
        message: SessionHostStrings.sessionPing(event.sessionId, event.message),
      ),
    );
  }

  /// Report a disconnect and drop the session.
  @protected
  void handleSessionEventDisconnected(SessionEventGeneric event) {
    addServerEvent(
      ServerEvent(
        type: ServerEventType.clientDisconnected,
        message: SessionHostStrings.sessionDisconnected(
          event.sessionId,
          event.message,
        ),
      ),
    );
    final session = _sessions[event.sessionId];
    if (session == null) {
      return;
    }

    session.dispose();
    _sessions.remove(event.sessionId);
  }

  /// Drop a session whose event stream ended.
  @protected
  void handleSessionClosed(String sessionId) {
    final session = _sessions.remove(sessionId);
    if (session == null) {
      return;
    }

    session.dispose();

    addServerEvent(
      ServerEvent(
        type: ServerEventType.clientDisconnected,
        message: SessionHostStrings.clientDisconnected(sessionId),
        data: {
          'clientId': sessionId,
        },
      ),
    );
  }

  /// Report an error on a session's event stream.
  @protected
  void handleSessionError(String sessionId, dynamic error) {
    addServerEvent(
      ServerEvent(
        type: ServerEventType.error,
        message: SessionHostStrings.sessionError(sessionId, error),
        data: {
          'clientId': sessionId,
        },
        error: error,
      ),
    );
  }

  /// Emit a [ServerEvent] on [serverEvents].
  @protected
  void addServerEvent(ServerEvent event) {
    assert(
      !_serverEventController.isClosed,
      '[$debugLabel] Cannot add new server events'
      ' after the server has been disposed',
    );
    if (_serverEventController.isClosed) {
      return;
    }
    _serverEventController.add(event);
  }

  /// Emits [event], or drops it once the host is disposed.
  void _addLateEvent(ServerEvent event) {
    if (!_serverEventController.isClosed) {
      addServerEvent(event);
    }
  }

  /// Emits a [ServerEventType.error] event that carries [error] and
  /// [stackTrace]; does nothing once the host is disposed.
  @protected
  void reportServerError(
    String message,
    Object error,
    StackTrace stackTrace, {
    Map<String, dynamic>? data,
  }) {
    _addLateEvent(
      ServerEvent(
        type: ServerEventType.error,
        message: message,
        data: data,
        error: error,
        stackTrace: stackTrace,
      ),
    );
  }

  void _markRunning() {
    addServerEvent(
      ServerEvent(
        type: ServerEventType.started,
        message: startedMessage,
      ),
    );
    _state = SessionHostState.running;
    onRunning();
  }
}
