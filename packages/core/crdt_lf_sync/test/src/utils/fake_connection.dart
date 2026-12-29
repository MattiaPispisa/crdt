// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/common/transporter.dart';

import 'original_fault.dart';

/// A [TransportConnection] with no transport under it.
///
/// Tests push frames in with [receive] and read what the peer was sent out of
/// [sent]. It is the shape a server host is handed by an embedder and the
/// shape a `Transport` gets from its connector, so both ends of the package
/// can be driven with it and no HTTP server anywhere in sight.
class FakeTransportConnection implements TransportConnection {
  /// Constructor. A [sync] connection delivers each frame inside [receive].
  FakeTransportConnection({bool sync = false})
      : _incoming = StreamController<List<int>>.broadcast(sync: sync);

  // Broadcast so a test may listen alongside the code under test. Sessions
  // and transports subscribe as they are built, before the first `receive`,
  // so nothing is dropped for want of a listener.
  final StreamController<List<int>> _incoming;

  /// Every frame the peer was sent, in order.
  final List<List<int>> sent = [];

  final StreamController<List<int>> _sends =
      StreamController<List<int>>.broadcast();

  /// The frames of [sent], as they are sent.
  Stream<List<int>> get sends => _sends.stream;

  /// When set, every send fails with it.
  OriginalFault? sendFault;

  /// When set, every send records its data, then waits for it.
  Completer<void>? gate;

  /// When set, the first [close] waits for it, then ends.
  Completer<void>? firstCloseGate;

  /// A test can clear it, as a transport that ends before [incoming] does.
  @override
  bool isConnected = true;

  /// Whether this connection was closed, on either end.
  bool get isClosed => !isConnected;

  /// Deliver [data] as an incoming frame.
  void receive(List<int> data) {
    if (_incoming.isClosed) {
      return;
    }
    _incoming.add(data);
  }

  /// Fail the incoming stream, the way a broken socket does.
  void receiveError(Object error, [StackTrace? stackTrace]) {
    if (_incoming.isClosed) {
      return;
    }
    _incoming.addError(error, stackTrace);
  }

  /// End the stream the way a peer hanging up does.
  ///
  /// Unlike [close] this is the *other* end letting go, which is why it also
  /// clears [isConnected]: code that checks before reusing a connection has
  /// to see a dead one.
  Future<void> peerCloses() async {
    isConnected = false;
    if (_incoming.isClosed) {
      return;
    }
    await _incoming.close();
  }

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  Future<void> send(List<int> data) async {
    sendFault?.raise();
    if (!isConnected) {
      throw StateError('The fake connection is closed.');
    }
    sent.add(data);
    _sends.add(data);
    if (gate case final gate?) {
      await gate.future;
    }
  }

  @override
  Future<void> close() async {
    isConnected = false;
    if (firstCloseGate case final gate?) {
      firstCloseGate = null;
      await gate.future;
    }
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }
}
