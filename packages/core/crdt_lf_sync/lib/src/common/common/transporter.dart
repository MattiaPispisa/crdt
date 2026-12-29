// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/common/utils.dart';

/// An interface for transporting messages,
/// define the methods necessary to send and receive messages,
/// independently from the underlying transport mechanism.
abstract class Transport {
  /// Create a new transport
  factory Transport.create(TransportConnector connector) {
    return _TransportImpl(connector);
  }

  /// Stream of incoming messages
  Stream<List<int>> get incoming;

  /// Send a message
  ///
  /// The first send opens the connection. A transport opens only one: once it
  /// is lost, a send throws a [StateError].
  Future<void> send(List<int> data);

  /// Close the connection
  Future<void> close();

  /// Whether the connection is active
  bool get isConnected;
}

/// An interface for the transport connection
abstract class TransportConnector {
  /// Create a connection
  Future<TransportConnection> connect();
}

/// An interface for transporting messages,
/// define the methods necessary to send and receive messages,
/// independently from the underlying transport mechanism.
///
/// ## Messages, not bytes
///
/// The transport has to keep the message boundaries: one [send] must reach
/// the peer as exactly one event on its [incoming]. Every frame is decoded on
/// its own, so a frame that arrives split in two, or glued to the next one,
/// does not decode and is reported as undecodable instead of being buffered.
///
/// A WebSocket, an isolate port or an in-memory pipe give this for free. A
/// raw TCP socket does not — it delivers whatever chunks it pleases, so it
/// needs a framing layer of its own underneath.
///
/// Send the data as binary.
abstract class TransportConnection {
  /// Stream of incoming data, one event per message sent by the peer.
  ///
  /// An error says why the connection fails. It ends when the connection
  /// does, also after a [close] of this side.
  Stream<List<int>> get incoming;

  /// Send [data] as a single message.
  ///
  /// After a close, of this side or of the peer, it fails with a [StateError]
  /// or drops [data].
  Future<void> send(List<int> data);

  /// Close the connection
  ///
  /// Safe to call again, and after the peer closed.
  Future<void> close();

  /// Whether the connection is active
  bool get isConnected;
}

/// The connection closed.
class TransportClosedException implements Exception {
  /// Records a close, with what the transport tells about it.
  const TransportClosedException({this.code, this.reason});

  /// The close code of the transport, such as a WebSocket close code; `null`
  /// when unknown.
  final int? code;

  /// The close reason; `null` when unknown.
  final String? reason;

  @override
  String toString() {
    final details = [
      if (code != null) 'code: $code',
      if (reason?.isNotEmpty ?? false) 'reason: $reason',
    ];
    return details.isEmpty
        ? 'TransportClosedException: the connection was closed'
        : 'TransportClosedException(${details.join(', ')})';
  }
}

/// Internal implementation of the transport
class _TransportImpl implements Transport {
  _TransportImpl(this._connector) : _isClosing = false;

  final TransportConnector _connector;
  TransportConnection? _connection;
  StreamSubscription<List<int>>? _incomingSubscription;
  bool _closeReported = false;
  bool _isClosing;

  final _incomingController = StreamController<List<int>>.broadcast();

  @override
  Stream<List<int>> get incoming => _incomingController.stream;

  @override
  Future<void> send(List<int> data) async {
    if (_incomingController.isClosed) {
      throw StateError(
        'This transport is done: the peer closed the connection, or close() '
        'ran. Open a new one instead of sending on it.',
      );
    }

    if (_connection == null) {
      await _connect();
    } else if (!_connection!.isConnected) {
      throw StateError('The connection of this transport is no longer active.');
    }

    await _connection!.send(data);
  }

  @override
  Future<void> close() async {
    _isClosing = true;
    await _incomingSubscription?.cancel();
    await _connection?.close();
    _connection = null;
    await _incomingController.close();
  }

  @override
  bool get isConnected => _connection?.isConnected ?? false;

  Future<void> _connect() async {
    final connection = await _connector.connect();
    if (_isClosing) {
      // [close] ran during the dial: this connection is not wanted.
      await tryCatchIgnore(connection.close);
      throw StateError('This transport was closed while it was connecting.');
    }
    _connection = connection;

    // Forward incoming messages to the controller
    _incomingSubscription = connection.incoming.listen(
      _incomingController.add,
      onError: (Object error, StackTrace stackTrace) {
        _closeReported |= error is TransportClosedException;
        _incomingController.addError(error, stackTrace);
      },
      onDone: _handlePeerClosed,
    );
  }

  /// Ends this transport, reporting the close on [incoming] as an error.
  void _handlePeerClosed() {
    _connection = null;
    if (_incomingController.isClosed) {
      return;
    }

    // An error, because a consumer of [incoming] gets no onDone of its own:
    // without it the peer's close is silent.
    if (!_closeReported) {
      _incomingController.addError(
        const TransportClosedException(),
        StackTrace.current,
      );
    }
    unawaited(_incomingController.close());
  }
}
