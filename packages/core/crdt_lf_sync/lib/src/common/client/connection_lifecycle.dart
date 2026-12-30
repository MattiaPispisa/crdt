// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/client/client_strings.dart';
import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/client/status.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/frame_channel.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart'
    show MessageUrgency, OpeningMessage;
import 'package:crdt_lf_sync/src/common/common/utils.dart';

/// The connection lifecycle of a client: connect, disconnect, send, ping,
/// transport errors and reconnect.
///
/// Each connect builds a new [Transport]. A transport error or a peer silent
/// for too long starts the reconnect loop, which stops on [disconnect].
class ConnectionLifecycle {
  /// Drives one connection.
  ///
  /// Connection:
  /// - [name]: the prefix of the assert texts.
  /// - [transportFactory]: builds the transport of each connect.
  /// - [codec]: encodes and decodes the messages.
  /// - [reportFault]: told of each failure: of the connection, and of a
  ///   message that cannot be read or encoded.
  ///
  /// State:
  /// - [status] and [updateStatus]: read and set the current status.
  /// - [isUnsupported]: `true` once the peer refused this build; it stops
  ///   every connect and reconnect.
  ///
  /// Opening:
  /// - [handshake]: tracks the opening exchange.
  /// - [open]: runs the opening exchange.
  /// - [openingType]: the message type sent, with pongs, before [open]
  ///   completes.
  ///
  /// Reconnect:
  /// - [reconnect]: called by each attempt.
  /// - [reconnectDelay]: the wait before each attempt.
  /// - [maxReconnectAttempts]: `null` for no limit. The count starts again when
  ///   a [connect] succeeds, and on [disconnect].
  ///
  /// Ping:
  /// - [ping]: sends one ping.
  /// - [pingInterval]: the time between two pings.
  /// - [pingTimeout]: the silence after which the connection is lost. A large
  ///   upload extends it.
  ///
  /// Limits, in bytes:
  /// - [maxBufferSize]: the bound of the outbound queue.
  /// - [maxFrameSize]: a larger frame goes as fragments once the peer's
  ///   [OpeningMessage] accepts them. Throws an [ArgumentError] below
  ///   [FrameFragmenter.minFrameSize].
  /// - [maxMessageSize]: a larger fragmented message is dropped. A larger
  ///   opening reply also stops the reconnect loop and sets
  ///   [ConnectionStatus.error].
  ///
  /// Callbacks:
  /// - [onConnected]: a connect succeeded.
  /// - [onDisconnected]: [disconnect] closed the transport.
  /// - [onConnectionLost]: runs on [disconnect] and on every transport error.
  ConnectionLifecycle({
    required String name,
    required HandshakeGate handshake,
    required ConnectionStatus Function() status,
    required void Function(ConnectionStatus status) updateStatus,
    required bool Function() isUnsupported,
    required Transport Function() transportFactory,
    required CompressedCodec<Message> codec,
    required MessageTypeValue openingType,
    required Future<bool> Function() open,
    required Future<bool> Function() reconnect,
    required Future<void> Function() ping,
    required void Function() onConnected,
    required void Function() onDisconnected,
    required Duration Function(int attempts) reconnectDelay,
    required int? maxReconnectAttempts,
    required Duration pingInterval,
    required Duration pingTimeout,
    required int maxBufferSize,
    required int maxFrameSize,
    required int maxMessageSize,
    required void Function(SyncFault fault) reportFault,
    void Function()? onConnectionLost,
  })  : _name = name,
        _handshake = handshake,
        _status = status,
        _updateStatus = updateStatus,
        _isUnsupported = isUnsupported,
        _transportFactory = transportFactory,
        _codec = codec,
        _openingType = openingType,
        _open = open,
        _reconnect = reconnect,
        _ping = ping,
        _onConnected = onConnected,
        _onDisconnected = onDisconnected,
        _reconnectDelay = reconnectDelay,
        _maxReconnectAttempts = maxReconnectAttempts,
        _pingInterval = pingInterval,
        _pingTimeout = pingTimeout,
        _maxBufferSize = maxBufferSize,
        _maxFrameSize = maxFrameSize,
        _maxMessageSize = maxMessageSize,
        _reportFault = reportFault,
        _onConnectionLost = onConnectionLost,
        _messages = StreamController<Message>.broadcast() {
    // Checked here too: inside [connect] it would only start the reconnect
    // loop.
    FrameFragmenter.checkMaxFrameSize(maxFrameSize);
  }

  final String _name;
  final HandshakeGate _handshake;
  final ConnectionStatus Function() _status;
  final void Function(ConnectionStatus status) _updateStatus;
  final bool Function() _isUnsupported;
  final Transport Function() _transportFactory;
  final CompressedCodec<Message> _codec;
  final MessageTypeValue _openingType;
  final Future<bool> Function() _open;
  final Future<bool> Function() _reconnect;
  final Future<void> Function() _ping;
  final void Function() _onConnected;
  final void Function() _onDisconnected;
  final Duration Function(int attempts) _reconnectDelay;
  final int? _maxReconnectAttempts;
  final Duration _pingInterval;
  final Duration _pingTimeout;
  final int _maxBufferSize;
  final int _maxFrameSize;
  final int _maxMessageSize;
  final void Function(SyncFault fault) _reportFault;
  final void Function()? _onConnectionLost;
  final StreamController<Message> _messages;

  // The connection of the last attempt, kept once lost or abandoned until the
  // next one or a `disconnect` takes its place.
  _Connection? _connection;
  int _reconnectAttempts = 0;
  bool _wantsConnection = false;
  bool _isDisposed = false;

  // The reconnect in progress, from its wait to the end of its attempt.
  _Reconnect? _reconnecting;
  int _connectGeneration = 0;
  Timer? _pingTimer;

  // The last attempt, until it ends. One that finds another here was replaced.
  _Attempt? _attempt;

  // The `disconnect` in progress.
  Future<void>? _disconnecting;

  /// The session id the peer assigned on the open, `null` once disconnected.
  String? sessionId;

  /// The decoded incoming messages.
  Stream<Message> get messages => _messages.stream;

  /// Whether [connect] ran, with no [disconnect] or final refusal after it.
  bool get wantsConnection => _wantsConnection;

  /// Tells that a fault already explains the failure of this transport: the
  /// close or the timeout that follows is not reported.
  void markLossExplained() => _connection?.lossExplained = true;

  /// Runs [import] on a full state the peer served; it returns whether the
  /// state went in.
  ///
  /// When the first one of a connection does not go in, the status is
  /// [ConnectionStatus.error] until a later one does, or until a new
  /// connection.
  ///
  /// With [laterFailureIsError], a later state that does not go in also moves
  /// the status to [ConnectionStatus.error], until a send succeeds.
  ///
  /// When [holdsError] says so, a later one counts as the first.
  ///
  /// With an asynchronous [import], the status can be
  /// [ConnectionStatus.connected] for a moment before the error.
  Future<void> importServedState(
    FutureOr<bool> Function() import, {
    bool laterFailureIsError = false,
    bool Function()? holdsError,
  }) async {
    final connection = _connection;
    if (connection == null) {
      return;
    }
    final isFirst = connection.servedState == _ServedState.none;
    if (isFirst) {
      connection.servedState = _ServedState.served;
    }

    final result = import();
    // No `await` on a plain result: `connect` resumes in the next microtask.
    final imported = result is bool ? result : await result;
    // The import can end after its connection.
    if (!identical(connection, _connection) || !_handshake.isActive) {
      return;
    }

    if (imported) {
      if (connection.servedState == _ServedState.firstNotImported) {
        connection.servedState = _ServedState.served;
        _updateStatus(ConnectionStatus.connected);
      }
    } else if (isFirst || (holdsError?.call() ?? false)) {
      connection.servedState = _ServedState.firstNotImported;
      _updateStatus(ConnectionStatus.error);
    } else if (laterFailureIsError) {
      _updateStatus(ConnectionStatus.error);
    }
  }

  /// Opens a new transport and runs the opening exchange.
  ///
  /// Returns `true` once connected. A failure returns `false` and starts the
  /// reconnect loop. A [disconnect] during the call also gives `false`; one
  /// already in progress is waited for first. Calls that overlap share one
  /// attempt and its result.
  Future<bool> connect() async {
    if (_disconnecting case final disconnecting?) {
      final generation = _connectGeneration;
      await disconnecting;
      if (generation != _connectGeneration) {
        return false;
      }
    }
    if (_isDisposed) {
      return false;
    }

    _wantsConnection = true;

    if (_status().isConnected) {
      return true;
    }

    // The server has already refused this build. Connecting again would only
    // earn the same refusal.
    if (_isUnsupported()) {
      return false;
    }

    final current = _attempt;
    // A lost connection resets the handshake before its attempt ends.
    if (current != null && (!current.isOpening || _handshake.isActive)) {
      return current.result;
    }
    final attempt = _attempt = _Attempt();
    return attempt.result = _openTransport(attempt);
  }

  Future<bool> _openTransport(_Attempt attempt) async {
    _Connection? connection;
    try {
      await tryCatchIgnore(() async {
        await _connection?.transport.close();
      });
      if (!identical(attempt, _attempt)) {
        return false;
      }

      final transport = _transportFactory();
      _connection?.channel.close();
      connection = _connection = _Connection(
        transport: transport,
        channel: FrameChannel(
          onSend: transport.send,
          timeout: _pingTimeout,
          maxBufferSize: _maxBufferSize,
          maxFrameSize: _maxFrameSize,
          maxMessageSize: _maxMessageSize,
          extendsTimeoutOnUpload: true,
        ),
      );

      _updateStatus(
        _status().isDisconnected
            ? ConnectionStatus.connecting
            : ConnectionStatus.reconnecting,
      );

      transport.incoming.listen(
        _handleIncomingData,
        onError: (Object error, StackTrace stackTrace) =>
            _handleTransportError(error, stackTrace, attemptReconnect: true),
      );

      final opening = _open();
      attempt.isOpening = true;
      final connected = await opening;
      // A `disconnect` or another attempt closed this transport.
      if (!identical(attempt, _attempt)) {
        return false;
      }
      // A connection can be lost before this line runs: that is a failed
      // connect, already reported by the loss.
      final opened = connected && _handshake.isActive;
      if (opened) {
        connection.hasConnected = true;
        _cancelReconnect();
        _reconnectAttempts = 0;
        connection.lossExplained = false;
        // Seed liveness so a fresh connection is not immediately judged dead.
        connection.channel.touch();
        _startPingTimer();
        _updateStatus(
          connection.servedState == _ServedState.firstNotImported
              ? ConnectionStatus.error
              : ConnectionStatus.connected,
        );
        _onConnected();
      } else {
        _reportConnectionFault(
          connection,
          TimeoutException(ClientStrings.noOpeningAnswer(_name)),
          StackTrace.current,
        );
        _scheduleReconnect();
      }

      return opened;
    } catch (error, stackTrace) {
      _reportConnectionFault(connection, error, stackTrace);
      _updateStatus(ConnectionStatus.error);
      _scheduleReconnect();
      return false;
    } finally {
      if (identical(attempt, _attempt)) {
        _attempt = null;
      }
    }
  }

  /// Closes the transport and stops the reconnect loop.
  Future<void> disconnect() {
    _wantsConnection = false;
    _connectGeneration++;
    _attempt = null;
    _cancelReconnect();
    _reconnectAttempts = 0;
    _stopPingTimer();
    _handshake.reset();

    return _disconnecting ??=
        _closeTransport().whenComplete(() => _disconnecting = null);
  }

  Future<void> _closeTransport() async {
    final connection = _connection;
    if (connection == null) {
      // No transport was ever opened, but a failed first connect can have
      // left the status on reconnecting.
      _updateStatus(ConnectionStatus.disconnected);
      return;
    }

    _onConnectionLost?.call();

    await tryCatchIgnore(connection.transport.close);
    _connection = null;
    sessionId = null;
    connection.channel.close();

    _onDisconnected();

    _updateStatus(ConnectionStatus.disconnected);
  }

  /// Encodes [message] and queues it on the transport.
  ///
  /// Throws [StateError] when disconnected, or when the opening exchange is
  /// not done and [message] is neither of the opening type nor a pong. A
  /// failed send is reported as a fault and rethrown, after it starts the
  /// reconnect loop when [attemptReconnect] is `true`.
  ///
  /// A message that cannot be encoded is reported too. It is dropped and fails
  /// an assert; what its codec throws is rethrown.
  Future<void> send(
    Message message, {
    required bool attemptReconnect,
  }) async {
    if (_connection == null) {
      throw StateError('Client not connected');
    }

    final isOpeningOrPong =
        message.type == _openingType || message.type == MessageType.pong;

    if (!isOpeningOrPong && !await _handshake.completed) {
      throw StateError('Handshake not completed');
    }

    final List<int>? data;
    try {
      data = _codec.encode(message);
    } catch (error, stackTrace) {
      _reportEncodeFault(message, error, stackTrace);
      rethrow;
    }

    if (data == null) {
      final error = StateError(
        ClientStrings.cannotEncode(_name, message.type),
      );
      _reportEncodeFault(message, error, StackTrace.current);

      // ignore: prefer_asserts_with_message assert function
      assert(() {
        throw error;
      }());
      return;
    }

    final connection = _connection;
    try {
      await connection!.channel.send(
        data,
        urgent: message.isUrgent,
      );

      // Clears the error status an error message left on a connection that
      // works. This connection can be lost or replaced by now.
      if (await _handshake.completed &&
          _handshake.isActive &&
          identical(connection, _connection) &&
          connection.servedState != _ServedState.firstNotImported) {
        _updateStatus(ConnectionStatus.connected);
      }
    } catch (error, stackTrace) {
      // A send on a transport already replaced fails with it, and is no news
      // about the current one.
      if (identical(connection, _connection)) {
        _handleTransportError(
          error,
          stackTrace,
          attemptReconnect: attemptReconnect,
        );
      }
      rethrow;
    }
  }

  /// Ends [messages], and every later [connect] with `false`.
  void dispose() {
    _isDisposed = true;
    unawaited(_messages.close());
  }

  void _handleIncomingData(List<int> data) {
    // The client may be disposed (or reconnecting) while a frame is still in
    // flight from the transport. Dropping it is expected teardown behavior,
    // not an error, so bail out before decoding or asserting.
    final channel = _connection?.channel;
    if (_messages.isClosed || channel == null || !_wantsConnection) {
      return;
    }

    final List<int>? frame;
    try {
      frame = channel.receive(data);
    } on FragmentReassemblyException catch (error, stackTrace) {
      if (error.tooLarge && _handshake.inProgress) {
        _stopOnOversizedOpening(error, stackTrace);
        return;
      }
      _reportDataFault(ClientStrings.joinFragments, error, stackTrace);
      return;
    }
    if (frame == null) {
      // A long transfer must not trip the handshake timeout when it carries
      // the opening reply.
      _handshake.progress();
      return;
    }

    final Message? message;
    try {
      message = _codec.decode(frame);
    } catch (error, stackTrace) {
      // Undecodable frame: drop it and keep processing later frames.
      _reportDataFault(ClientStrings.readFrame, error, stackTrace);
      return;
    }

    if (message == null) {
      // Read from the decompressed frame: a compressed one hides the type.
      final type = Message.getTypeOrNull(_codec.tryFrameOf(frame));
      if (type != null && type >= MessageTypeValue.firstPluginValue) {
        // From a plugin this client does not have: a difference in setup.
        return;
      }
      _reportDataFault(
        ClientStrings.readFrame,
        StateError(ClientStrings.unknownType(_name, type)),
        StackTrace.current,
      );
      return;
    }

    if (message case final OpeningMessage opening) {
      channel.peerJoinsFragments = opening.acceptsFragments;
    }

    _messages.add(message);
  }

  /// Stops for good: the peer's opening reply is larger than
  /// `maxMessageSize`, and every reconnect would download it again.
  void _stopOnOversizedOpening(
    FragmentReassemblyException error,
    StackTrace stackTrace,
  ) {
    _wantsConnection = false;
    _cancelReconnect();
    _reportFault(
      SyncFault(
        reason: ClientStrings.openingTooLarge(_maxMessageSize),
        error: error,
        stackTrace: stackTrace,
      ),
    );
    _updateStatus(ConnectionStatus.error);
    _abandonTransport();
  }

  /// Closes the transport but leaves the status, and [_connection], to the
  /// next [connect] or [disconnect].
  void _abandonTransport() {
    final connection = _connection;
    connection?.channel.close();
    _handshake.reset();
    unawaited(tryCatchIgnore(() => connection?.transport.close()));
  }

  /// Reports the first failure of [connection], `null` when its transport
  /// could not be built; the later ones are its consequences.
  void _reportConnectionFault(
    _Connection? connection,
    Object error,
    StackTrace stackTrace,
  ) {
    if ((connection?.lossExplained ?? false) || !_wantsConnection) {
      return;
    }
    connection?.lossExplained = true;
    _reportFault(
      SyncFault(
        reason: connection?.hasConnected ?? false
            ? ClientStrings.connectionLost
            : ClientStrings.connectionFailed,
        error: error,
        stackTrace: stackTrace,
        kind: SyncFaultKind.connection,
      ),
    );
  }

  void _reportDataFault(String reason, Object error, StackTrace stackTrace) {
    if (!_wantsConnection) {
      return;
    }
    _reportFault(
      SyncFault(reason: reason, error: error, stackTrace: stackTrace),
    );
  }

  void _reportEncodeFault(
    Message message,
    Object error,
    StackTrace stackTrace,
  ) {
    if (message.type == _openingType) {
      markLossExplained();
    }
    _reportDataFault(
      ClientStrings.encodeMessage(message.type),
      error,
      stackTrace,
    );
  }

  void _handleTransportError(
    Object error,
    StackTrace stackTrace, {
    required bool attemptReconnect,
  }) {
    // The disconnect does the rest, and has told of the loss.
    if (_disconnecting != null) {
      return;
    }
    // A `connect` is replacing this connection, so its end is no loss. An
    // opening message can fail before `isOpening` is set: that is a loss.
    final attempt = _attempt;
    if (attempt != null && !attempt.isOpening && !_handshake.inProgress) {
      return;
    }
    _reportConnectionFault(_connection, error, stackTrace);

    _handshake.reset();
    _stopPingTimer();
    _onConnectionLost?.call();
    _connection?.channel.close();

    // on reconnecting if an error occurs do not update the status
    // to error, because the reconnect will handle it.
    if (_reconnecting == null) {
      _updateStatus(ConnectionStatus.error);
    }
    if (attemptReconnect) {
      _scheduleReconnect();
    }
  }

  /// Starts the wait of the next reconnect, unless one is in progress.
  void _scheduleReconnect() {
    if (_reconnecting != null || !_wantsConnection || _isUnsupported()) {
      return;
    }

    final maxAttempts = _maxReconnectAttempts;
    if (maxAttempts != null && _reconnectAttempts >= maxAttempts) {
      _updateStatus(ConnectionStatus.error);
      _abandonTransport();
      return;
    }

    final reconnect = _reconnecting = _Reconnect();
    reconnect.timer = Timer(
      _reconnectDelay(_reconnectAttempts),
      () => unawaited(_runReconnect(reconnect)),
    );
    _reconnectAttempts++;
    _updateStatus(ConnectionStatus.reconnecting);
  }

  Future<void> _runReconnect(_Reconnect reconnect) async {
    var isCurrent = false;
    try {
      await _reconnect();
    } finally {
      // Cancelled by a connection that opened, or by a disconnect.
      isCurrent = identical(reconnect, _reconnecting);
      if (isCurrent) {
        _reconnecting = null;
      }
    }

    // An attempt still in progress schedules its own reconnect.
    if (isCurrent && _attempt == null) {
      _scheduleReconnect();
    }
  }

  void _cancelReconnect() {
    _reconnecting?.timer?.cancel();
    _reconnecting = null;
  }

  void _startPingTimer() {
    _stopPingTimer();
    _pingTimer = Timer.periodic(
      _pingInterval,
      (_) => _sendPing(),
    );
  }

  void _stopPingTimer() {
    _pingTimer?.cancel();
  }

  Future<void> _sendPing() async {
    if (_connection?.channel.isExpired ?? false) {
      _handleTransportError(
        TimeoutException(
          ClientStrings.silent(_pingTimeout),
        ),
        StackTrace.current,
        attemptReconnect: true,
      );
      return;
    }

    await tryCatchIgnore(_ping);
  }
}

/// One transport and what is known about it, from its build to its
/// replacement or to a [ConnectionLifecycle.disconnect].
class _Connection {
  _Connection({required this.transport, required this.channel})
      : hasConnected = false,
        lossExplained = false,
        servedState = _ServedState.none;

  final Transport transport;
  final FrameChannel channel;

  // Whether its opening exchange succeeded.
  bool hasConnected;

  // Whether a fault already told why it fails.
  bool lossExplained;

  _ServedState servedState;
}

/// What became of the full states the peer served on a [_Connection].
enum _ServedState {
  none,
  served,

  // The first one was not imported, and no later one was. The status stays on
  // error meanwhile.
  firstNotImported,
}

/// One run of [ConnectionLifecycle.connect], known by its identity. It ends
/// when its [_Connection] opens or fails.
class _Attempt {
  late final Future<bool> result;

  // Whether its opening exchange has started.
  bool isOpening = false;
}

/// One reconnect, known by its identity.
class _Reconnect {
  Timer? timer;
}
