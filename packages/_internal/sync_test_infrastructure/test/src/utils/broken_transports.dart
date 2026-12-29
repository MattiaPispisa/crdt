// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Transports that break one clause of the contract each.
///
/// **These tests are meant to fail.** The file has no `_test` suffix:
/// `transport_conformance_test.dart` runs it in a subprocess.
library;

import 'dart:async';

import 'package:crdt_lf_sync/transport.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';

import 'reference_transport.dart';

void main() {
  broken('is never connected', _NeverConnected.new);
  broken('loses the empty messages it sends', _SendsNoEmpty.new);
  broken('loses the empty messages it receives', _ReceivesNoEmpty.new);
  broken('sends text', _SendsText.new);
  broken('receives text', _ReceivesText.new);
  broken('cuts a large message it sends', _SendsAtMost64KiB.new);
  broken('cuts a large message it receives', _ReceivesAtMost64KiB.new);
  broken('splits what it sends', _SendsChunks.new);
  broken('glues what it receives', _ReceivesGlued.new);
  broken('sends the last message first', _SendsReversed.new);
  broken('does not tell the peer it closes', _SilentClose.new);
  broken('closes before its messages leave', _ForgetsBuffered.new);
  broken('stays connected after its close', _ConnectedAfterClose.new);
  broken('keeps incoming open after its close', _OpenAfterClose.new);
  broken('reports its own close', _ReportsOwnClose.new);
  broken('does not see the peer close', _MissesPeerClose.new);
  broken('drops what came before the peer closed', _DropsLastMessages.new);
  broken('stays connected after the peer closed', _ConnectedAfterEnd.new);
  broken('does not report the close code', _ReportsNoCode.new, code: 1000);
  broken('reports no close', ReferenceConnection.new, code: 1000);
  broken('refuses a second close', _ClosesOnce.new);
  broken('waits forever on a second close', _HangsOnSecondClose.new);
  broken('refuses to close after the peer', _NoCloseAfterPeer.new);
  broken('sends after its close', _SendsAfterClose.new);
  broken('drops a send after its close', _DropsAfterOwnClose.new);
  broken('drops a send after the peer closed', _DropsAfterPeerClose.new);
  broken(
    'loses the messages of an early close',
    () => ReferenceConnection(losesEarlyMessages: true),
  );
  broken(
    'fails a send after a close',
    ReferenceConnection.new,
    sendAfterCloseFails: false,
  );
}

/// Runs the suite on the connection [build] makes, with a sound peer.
void broken(
  String name,
  ReferenceConnection Function() build, {
  int? code,
  bool sendAfterCloseFails = true,
}) {
  runTransportConnectionConformanceTests(
    name: name,
    reportedCloseCode: code,
    sendAfterOwnCloseFails: sendAfterCloseFails,
    sendAfterPeerCloseFails: sendAfterCloseFails,
    limit: const Duration(seconds: 1),
    connect: () async {
      final connection = build();
      final peer = ReferenceConnection()..peer = connection;
      connection.peer = peer;
      return (connection, peer);
    },
  );
}

class _NeverConnected extends ReferenceConnection {
  @override
  bool get isConnected => false;
}

class _SendsNoEmpty extends ReferenceConnection {
  @override
  Future<void> send(List<int> data) async =>
      data.isEmpty ? null : await super.send(data);
}

class _ReceivesNoEmpty extends ReferenceConnection {
  @override
  void receive(List<int> data) => data.isEmpty ? null : super.receive(data);
}

List<int> _asText(List<int> data) => String.fromCharCodes(data)
    .replaceAll(RegExp('[^\x00-\x7f]'), '?')
    .codeUnits;

class _SendsText extends ReferenceConnection {
  @override
  Future<void> send(List<int> data) => super.send(_asText(data));
}

class _ReceivesText extends ReferenceConnection {
  @override
  void receive(List<int> data) => super.receive(_asText(data));
}

List<int> _cut(List<int> data) => data.take(64 * 1024).toList();

class _SendsAtMost64KiB extends ReferenceConnection {
  @override
  Future<void> send(List<int> data) => super.send(_cut(data));
}

class _ReceivesAtMost64KiB extends ReferenceConnection {
  @override
  void receive(List<int> data) => super.receive(_cut(data));
}

class _SendsChunks extends ReferenceConnection {
  static const _chunk = 1024;

  @override
  Future<void> send(List<int> data) async {
    await super.send(data.take(_chunk).toList());
    for (var i = _chunk; i < data.length; i += _chunk) {
      await super.send(data.skip(i).take(_chunk).toList());
    }
  }
}

class _ReceivesGlued extends ReferenceConnection {
  List<int>? _waiting;

  @override
  void receive(List<int> data) {
    final waiting = _waiting;
    if (waiting != null) {
      _waiting = [...waiting, ...data];
      return;
    }
    _waiting = data;
    scheduleMicrotask(() {
      super.receive(_waiting!);
      _waiting = null;
    });
  }
}

class _SendsReversed extends ReferenceConnection {
  final List<List<int>> _waiting = [];

  @override
  Future<void> send(List<int> data) async {
    _waiting.add(data);
    await Future<void>.microtask(() {});
    await super.send(_waiting.removeLast());
  }
}

class _SilentClose extends ReferenceConnection {
  @override
  Future<void> close() async {
    closedHere = true;
    end(null);
  }
}

class _ForgetsBuffered extends ReferenceConnection {
  @override
  Future<void> send(List<int> data) async {
    if (!connected) {
      return super.send(data);
    }
    Timer.run(() => connected ? peer.receive(data) : null);
  }
}

class _ConnectedAfterClose extends ReferenceConnection {
  @override
  bool get isConnected => connected || closedHere;
}

class _OpenAfterClose extends ReferenceConnection {
  @override
  void end(int? code) => closedHere ? connected = false : super.end(code);
}

class _ReportsOwnClose extends ReferenceConnection {
  @override
  void end(int? code) {
    if (closedHere) {
      controller.addError(const TransportClosedException());
    }
    super.end(code);
  }
}

class _MissesPeerClose extends ReferenceConnection {
  @override
  void end(int? code) => closedHere ? super.end(code) : null;
}

class _DropsLastMessages extends ReferenceConnection {
  final List<List<int>> _waiting = [];

  @override
  void receive(List<int> data) {
    _waiting.add(data);
    Timer(const Duration(milliseconds: 20), () {
      if (connected) {
        super.receive(_waiting.removeAt(0));
      }
    });
  }
}

class _ConnectedAfterEnd extends ReferenceConnection {
  @override
  bool get isConnected => connected || !closedHere;
}

class _ReportsNoCode extends ReferenceConnection {
  _ReportsNoCode() : super(reportedCloseCode: 1000);

  @override
  void end(int? code) => super.end(null);
}

class _ClosesOnce extends ReferenceConnection {
  @override
  Future<void> close() async {
    if (closedHere) {
      throw StateError('closed');
    }
    await super.close();
  }
}

class _HangsOnSecondClose extends ReferenceConnection {
  @override
  Future<void> close() => closedHere ? Completer<void>().future : super.close();
}

class _NoCloseAfterPeer extends ReferenceConnection {
  @override
  Future<void> close() async {
    if (!connected && !closedHere) {
      throw StateError('closed');
    }
    await super.close();
  }
}

class _SendsAfterClose extends ReferenceConnection {
  @override
  Future<void> send(List<int> data) async =>
      closedHere ? peer.receive(data) : await super.send(data);
}

class _DropsAfterOwnClose extends ReferenceConnection {
  _DropsAfterOwnClose() : super(dropsAfterOwnClose: true);
}

class _DropsAfterPeerClose extends ReferenceConnection {
  _DropsAfterPeerClose() : super(dropsAfterPeerClose: true);
}
