// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/client/status.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/frame_channel.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart'
    show OpeningMessage;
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
  /// - [reportFault]: told of each dropped incoming message.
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
  /// - [maxReconnectAttempts]: `null` for no limit.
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

  Transport? _transport;
  FrameChannel? _channel;
  int _reconnectAttempts = 0;
  bool _isReconnecting = false;
  bool _wantsConnection = false;
  int _connectGeneration = 0;
  Timer? _pingTimer;

  /// The session id the peer assigned on the open, `null` once disconnected.
  String? sessionId;

  /// The decoded incoming messages.
  Stream<Message> get messages => _messages.stream;

  /// Opens a new transport and runs the opening exchange.
  ///
  /// Returns `true` once connected. A failure starts the reconnect loop.
  Future<bool> connect() async {
    _wantsConnection = true;

    if (_status().isConnected) {
      return true;
    }

    // The server has already refused this build. Connecting again would only
    // earn the same refusal.
    if (_isUnsupported()) {
      return false;
    }

    if (_handshake.inProgress) {
      return _handshake.pending!;
    }

    final generation = _connectGeneration;
    try {
      await tryCatchIgnore(() async {
        await _transport?.close();
      });
      if (generation != _connectGeneration) {
        return false;
      }

      final transport = _transportFactory();
      _transport = transport;
      _channel?.close();
      final channel = _channel = FrameChannel(
        onSend: transport.send,
        timeout: _pingTimeout,
        maxBufferSize: _maxBufferSize,
        maxFrameSize: _maxFrameSize,
        maxMessageSize: _maxMessageSize,
        extendsTimeoutOnUpload: true,
      );

      _updateStatus(
        _status().isDisconnected
            ? ConnectionStatus.connecting
            : ConnectionStatus.reconnecting,
      );

      _transport!.incoming.listen(
        _handleIncomingData,
        onError: (dynamic error, _) {
          _handleTransportError(error);
        },
      );

      final connected = await _open();
      // `disconnect` or `dispose` ran during the handshake and closed this
      // transport.
      if (generation != _connectGeneration) {
        return false;
      }
      if (connected) {
        // Seed liveness so a fresh connection is not immediately judged dead.
        channel.touch();
        _startPingTimer();
        _updateStatus(ConnectionStatus.connected);
        _onConnected();
      } else {
        _retryFailedConnect();
      }

      return connected;
    } catch (e) {
      if (generation != _connectGeneration) {
        return false;
      }
      _updateStatus(ConnectionStatus.error);
      _retryFailedConnect();
      return false;
    }
  }

  void _retryFailedConnect() {
    if (_isReconnecting || !_wantsConnection || _isUnsupported()) {
      return;
    }
    unawaited(_attemptReconnect());
  }

  /// Closes the transport and stops the reconnect loop.
  Future<void> disconnect() async {
    _wantsConnection = false;
    _connectGeneration++;
    _stopPingTimer();

    if (_transport == null) {
      // No transport was ever opened, but a failed first connect can have
      // left the status on reconnecting.
      _updateStatus(ConnectionStatus.disconnected);
      return;
    }

    _onConnectionLost?.call();

    await tryCatchIgnore(() async {
      await _transport!.close();
    });
    _transport = null;
    sessionId = null;
    _channel?.close();
    _channel = null;

    _onDisconnected();

    _updateStatus(ConnectionStatus.disconnected);
  }

  /// Encodes [message] and queues it on the transport.
  ///
  /// Throws [StateError] when disconnected, or when the opening exchange is
  /// not done and [message] is neither of the opening type nor a pong. A
  /// failed send is rethrown, after it starts the reconnect loop when
  /// [attemptReconnect] is `true`.
  Future<void> send(
    Message message, {
    required bool attemptReconnect,
  }) async {
    if (_status().isDisconnected || _transport == null) {
      throw StateError('Client not connected');
    }

    final isOpeningOrPong =
        message.type == _openingType || message.type == MessageType.pong;

    if (!isOpeningOrPong && !await _handshake.completed) {
      throw StateError('Handshake not completed');
    }

    final data = _codec.encode(message);

    // ignore: prefer_asserts_with_message assert function
    assert(() {
      if (data == null) {
        throw StateError(
          '[$_name] cannot send a message of type ${message.type}'
          ' that cannot be encoded.'
          ' Have you added the plugin to the client?'
          '\nMessage: $message',
        );
      }
      return true;
    }());

    if (data == null) {
      return;
    }

    final channel = _channel;
    try {
      // Only ping and pong skip the line: every other message keeps the order
      // the protocols rely on.
      await channel!.send(
        data,
        urgent: message.type == MessageType.ping ||
            message.type == MessageType.pong,
      );

      if (await _handshake.completed) {
        _updateStatus(ConnectionStatus.connected);
      }
    } catch (e) {
      // A send on a transport already replaced fails with it, and is no news
      // about the current one.
      if (identical(channel, _channel)) {
        _handleTransportError(
          e,
          attemptReconnect: attemptReconnect,
        );
      }
      rethrow;
    }
  }

  /// Ends [messages].
  void dispose() {
    unawaited(_messages.close());
  }

  void _handleIncomingData(List<int> data) {
    // The client may be disposed (or reconnecting) while a frame is still in
    // flight from the transport. Dropping it is expected teardown behavior,
    // not an error, so bail out before decoding or asserting.
    final channel = _channel;
    if (_messages.isClosed || channel == null) {
      return;
    }

    final List<int>? frame;
    try {
      frame = channel.receive(data);
    } on FragmentReassemblyException catch (e, stackTrace) {
      if (e.tooLarge && _handshake.inProgress) {
        _stopOnOversizedOpening(e, stackTrace);
        return;
      }
      _reportFault(
        SyncFault(
          reason: 'join a fragmented message',
          error: e,
          stackTrace: stackTrace,
        ),
      );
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
    } catch (_) {
      // Undecodable frame: drop it and keep processing later frames.
      return;
    }

    // ignore: prefer_asserts_with_message assert function
    assert(() {
      if (message == null) {
        // Read from the decompressed frame: the type is a JSON field, and a
        // compressed frame hides it exactly when this message is needed.
        final decompressed = _codec.tryFrameOf(frame!);
        final type = Message.getTypeOrNull(decompressed);

        // Quiet for a frame this build was never meant to read: one from a
        // plugin it does not have, or bytes with no type to read at all. The
        // server answers those with silence too — a peer set up differently
        // is not a fault. What is left is a frame of the protocol itself.
        if (type == null || type >= MessageTypeValue.firstPluginValue) {
          return true;
        }

        throw StateError(
          '[$_name] received a message of type $type'
          ' that cannot be decoded.'
          ' Have you added the plugin to the client?'
          '\nFrame: ${decompressed.join(', ')}',
        );
      }
      return true;
    }());

    if (message case final OpeningMessage opening) {
      channel.peerJoinsFragments = opening.acceptsFragments;
    }

    if (message != null) {
      _messages.add(message);
    }
  }

  /// Stops for good: the peer's opening reply is larger than
  /// `maxMessageSize`, and every reconnect would download it again.
  void _stopOnOversizedOpening(
    FragmentReassemblyException error,
    StackTrace stackTrace,
  ) {
    _wantsConnection = false;
    _reportFault(
      SyncFault(
        reason: 'The opening reply of the other side is larger than '
            'maxMessageSize ($_maxMessageSize bytes): raise maxMessageSize',
        error: error,
        stackTrace: stackTrace,
      ),
    );
    _updateStatus(ConnectionStatus.error);
    _channel?.close();
    _handshake.reset();
    final transport = _transport;
    unawaited(tryCatchIgnore(() => transport?.close()));
  }

  void _handleTransportError(
    dynamic error, {
    bool attemptReconnect = true,
  }) {
    if (_handshake.isActive) {
      _handshake.reset();
    }

    _onConnectionLost?.call();
    _channel?.close();

    // on reconnecting if an error occurs do not update the status
    // to error, because the reconnect will handle it.
    if (!_isReconnecting) {
      _updateStatus(ConnectionStatus.error);
    }
    if (attemptReconnect && !_isUnsupported()) {
      unawaited(_attemptReconnect());
    }
  }

  Future<void> _attemptReconnect() async {
    if (_isReconnecting || !_wantsConnection || _isUnsupported()) {
      return;
    }

    _isReconnecting = true;

    final maxAttempts = _maxReconnectAttempts;
    if (maxAttempts != null && _reconnectAttempts >= maxAttempts) {
      _updateStatus(ConnectionStatus.error);
      _isReconnecting = false;
      return;
    }

    final delay = _reconnectDelay(_reconnectAttempts);
    _reconnectAttempts++;
    _updateStatus(ConnectionStatus.reconnecting);

    await Future<void>.delayed(delay);

    // `disconnect` or `dispose` ran while this waited.
    if (!_wantsConnection) {
      _isReconnecting = false;
      return;
    }

    try {
      final success = await _reconnect();
      if (success) {
        _reconnectAttempts = 0;
      }
    } finally {
      _isReconnecting = false;
    }

    if (!_status().isConnected) {
      unawaited(_attemptReconnect());
    }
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
    _pingTimer = null;
  }

  Future<void> _sendPing() async {
    if (_status().isDisconnected) {
      return;
    }

    if (_channel?.isExpired ?? false) {
      _handleTransportError(
        TimeoutException(
          'Nothing received for longer than the ping timeout ($_pingTimeout)',
        ),
      );
      return;
    }

    await tryCatchIgnore(_ping);
  }
}
