// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/transport.dart';

/// Opens a connection between two ends of the same kind.
(ReferenceConnection, ReferenceConnection) connectPair(
  ReferenceConnection Function() build,
) {
  final a = build();
  final b = build()..peer = a;
  a.peer = b;
  return (a, b);
}

/// The smallest [TransportConnection] that keeps the contract.
class ReferenceConnection implements TransportConnection {
  ReferenceConnection({
    this.reportedCloseCode,
    this.dropsAfterOwnClose = false,
    this.dropsAfterPeerClose = false,
    this.losesEarlyMessages = false,
  })  : controller = StreamController<List<int>>(),
        connected = true,
        closedHere = false,
        early = losesEarlyMessages ? [] : null;

  final int? reportedCloseCode;
  final bool dropsAfterOwnClose;
  final bool dropsAfterPeerClose;
  final bool losesEarlyMessages;
  final StreamController<List<int>> controller;
  late final ReferenceConnection peer;
  bool connected;
  bool closedHere;

  /// The messages that came before the first turn, which a close loses.
  List<List<int>>? early;

  @override
  Stream<List<int>> get incoming => controller.stream;

  @override
  bool get isConnected => connected;

  @override
  Future<void> send(List<int> data) async {
    if (connected) {
      peer.receive(data);
    } else if (!(closedHere ? dropsAfterOwnClose : dropsAfterPeerClose)) {
      throw StateError('closed');
    }
  }

  @override
  Future<void> close() async {
    if (!connected) {
      return;
    }
    closedHere = true;
    end(null);
    await Future<void>.delayed(Duration.zero);
    peer.end(reportedCloseCode);
  }

  void receive(List<int> data) {
    final early = this.early;
    if (early != null) {
      if (early.isEmpty) {
        Timer(const Duration(milliseconds: 5), _deliverEarly);
      }
      early.add(data);
    } else if (!controller.isClosed) {
      controller.add(data);
    }
  }

  void _deliverEarly() {
    final messages = early!;
    early = null;
    messages.forEach(receive);
  }

  void end(int? code) {
    connected = false;
    if (controller.isClosed) {
      return;
    }
    if (reportedCloseCode != null) {
      controller.addError(TransportClosedException(code: code));
    }
    unawaited(controller.close());
  }
}
