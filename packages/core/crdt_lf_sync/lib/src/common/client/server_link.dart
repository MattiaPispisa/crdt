// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf_sync/src/common/client/client_strings.dart';
import 'package:crdt_lf_sync/src/common/client/connection_lifecycle.dart';
import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/client/plugin_guard.dart';
import 'package:crdt_lf_sync/src/common/client/session_client.dart';
import 'package:crdt_lf_sync/src/common/client/status.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';
import 'package:crdt_lf_sync/src/common/plugin/protocol_codec.dart';

/// The connection of a [CRDTSessionClient] to its server, and what every mode
/// does with the messages that arrive on it.
class ServerLink {
  /// Links [client] to its server.
  ///
  /// The functions of the client, so that a subclass can override them:
  /// - [send], [connect] and [disconnect]: the link opens, pings, answers,
  ///   reconnects and closes through them.
  /// - [updateStatus] and [handleError]: set the status, and act on an error
  ///   of the server.
  ///
  /// The part of the mode:
  /// - [opening]: starts a new connection and builds its first message, of
  ///   type [openingType]. The answer has [handshakeTimeout] to come.
  /// - [ping]: builds one ping.
  /// - [onMessage]: handles what is neither a ping nor an error.
  /// - [ownErrors]: the error codes that [handleError] does not get.
  ///
  /// The rest is for the [ConnectionLifecycle]. A `null` duration or limit
  /// takes the default of [Protocol].
  ServerLink({
    required String name,
    required CRDTSessionClient client,
    required HandshakeGate handshake,
    required Future<void> Function(Message message, {bool attemptReconnect})
        send,
    required Future<bool> Function() connect,
    required Future<void> Function() disconnect,
    required void Function(ConnectionStatus status) updateStatus,
    required void Function(ErrorMessage message) handleError,
    required Transport Function() transportFactory,
    required MessageCodec<Message> codec,
    required Compressor? compressor,
    required MessageTypeValue openingType,
    required Message Function() opening,
    required Message Function() ping,
    required FutureOr<void> Function(Message message) onMessage,
    required Duration Function(int attempts) reconnectDelay,
    required int? maxReconnectAttempts,
    required Duration? pingInterval,
    required Duration? pingTimeout,
    required int? maxBufferSize,
    required int? maxFrameSize,
    required int? maxMessageSize,
    Duration? handshakeTimeout,
    Map<String, void Function()> ownErrors = const {},
    void Function()? onConnectionLost,
  })  : _client = client,
        _handshake = handshake,
        _send = send,
        _disconnect = disconnect,
        _handleError = handleError,
        _onMessage = onMessage,
        _ownErrors = ownErrors {
    lifecycle = ConnectionLifecycle(
      name: name,
      handshake: handshake,
      status: () => client.connectionStatusValue,
      updateStatus: updateStatus,
      isUnsupported: () => client.isUnsupported,
      transportFactory: transportFactory,
      codec: protocolCodec(
        codec,
        plugins: client.plugins,
        compressor: compressor,
      ),
      openingType: openingType,
      open: () {
        final message = opening();
        return handshake.perform(
          // The reconnect loop handles a failed opening.
          send: () => send(message, attemptReconnect: false),
          timeout: handshakeTimeout ?? Protocol.handshakeTimeout,
        );
      },
      reconnect: connect,
      ping: () => send(ping()),
      onConnected: () => _notifyPlugins((plugin) => plugin.onConnected()),
      onDisconnected: () => _notifyPlugins((plugin) => plugin.onDisconnected()),
      reconnectDelay: reconnectDelay,
      maxReconnectAttempts: maxReconnectAttempts,
      pingInterval: pingInterval ?? Protocol.pingInterval,
      pingTimeout: pingTimeout ?? Protocol.pingTimeout,
      maxBufferSize: maxBufferSize ?? Protocol.maxBufferSize,
      maxFrameSize: maxFrameSize ?? Protocol.maxFrameSize,
      maxMessageSize: maxMessageSize ?? Protocol.maxMessageSize,
      reportFault: client.reportSyncFault,
      onConnectionLost: onConnectionLost,
    );
  }

  final CRDTSessionClient _client;
  final HandshakeGate _handshake;
  final Future<void> Function(Message message, {bool attemptReconnect}) _send;
  final Future<void> Function() _disconnect;
  final void Function(ErrorMessage message) _handleError;
  final FutureOr<void> Function(Message message) _onMessage;
  final Map<String, void Function()> _ownErrors;

  /// The connection itself.
  late final ConnectionLifecycle lifecycle;

  /// Handles a [message] of the connection. What a handler throws becomes a
  /// [SyncFault].
  Future<void> receive(Message message) async {
    // Queued before a disconnect.
    if (!lifecycle.wantsConnection) {
      return;
    }
    try {
      await _handle(message);
    } catch (error, stackTrace) {
      if (!lifecycle.wantsConnection) {
        return;
      }
      _client.reportSyncFault(
        SyncFault(
          reason: ClientStrings.handleMessage(message.type),
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  Future<void> _handle(Message message) async {
    final documentId = _client.document.documentId;
    // An error arrives on this connection, so it is about this client's one
    // document whatever the field says. The server may not be able to name it
    // — it answers a frame it could not read — and dropping the answer would
    // leave the client waiting for it.
    if (message is! ErrorMessage && message.documentId != documentId) {
      return;
    }

    _notifyPlugins((plugin) => plugin.onMessage(message));

    if (message is PingMessage) {
      final pong = PongMessage(
        documentId: documentId,
        originalTimestamp: message.timestamp,
        responseTimestamp: clock.now().millisecondsSinceEpoch,
      );
      // A failed send reports its own fault.
      return tryCatchIgnore(() => _send(pong));
    }
    if (message is ErrorMessage) {
      return _handleErrorMessage(message);
    }
    return _onMessage(message);
  }

  void _handleErrorMessage(ErrorMessage message) {
    if (_ownErrors[message.code] case final handle?) {
      return handle();
    }
    if (_handshake.inProgress) {
      lifecycle.markLossExplained();
    }
    _handleError(message);
  }

  void _notifyPlugins(void Function(ClientSyncPlugin plugin) notify) {
    for (final plugin in _client.plugins) {
      guardPlugin(plugin, notify, reportFault: _client.reportSyncFault);
    }
  }

  /// Disconnects, disposes the plugins and ends the connection for good.
  /// [closeStreams] runs once disconnected.
  void dispose({required void Function() closeStreams}) {
    // The plugins hear of the disconnect at its end: a fault of theirs still
    // needs the stream.
    unawaited(_disconnect().whenComplete(closeStreams));

    _notifyPlugins((plugin) => plugin.dispose());

    lifecycle.dispose();
  }
}
