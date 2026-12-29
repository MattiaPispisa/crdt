// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_lf_sync/signaling.dart';

import 'fake_connection.dart';
import 'null_codec.dart';
import 'wire.dart';

/// Reads and writes the messages of every sync mode.
final wireCodec = JsonMessageCodec<Message>(
  toJson: (message) => message.toJson(),
  fromJson: (json) =>
      CentralMessage.fromJson(json) ??
      RelayMessage.fromJson(json) ??
      PeerMessage.fromJson(json) ??
      SignalingMessage.fromJson(json) ??
      Message.fromJson(json),
);

/// A [TransportConnector] whose server is [answer]: it gets each message and
/// the connection to answer on.
class ScriptedConnector implements TransportConnector {
  ScriptedConnector(this.answer) : opened = [];

  final void Function(Message message, ScriptedConnection connection) answer;

  /// Runs before each dial: it can wait, or throw to fail the dial.
  Future<void> Function()? onDial;

  final List<ScriptedConnection> opened;

  ScriptedConnection get lastOpened => opened.last;

  @override
  Future<TransportConnection> connect() async {
    await onDial?.call();
    final connection = ScriptedConnection._(answer);
    opened.add(connection);
    return connection;
  }
}

class ScriptedConnection extends FakeTransportConnection {
  ScriptedConnection._(this._answer);

  final void Function(Message message, ScriptedConnection connection) _answer;

  /// Every message the client sent whole, in order.
  Iterable<Message> get sentMessages => sent.messages(wireCodec);

  void push(Message message) => receive(wireCodec.encode(message)!);

  @override
  Future<void> send(List<int> data) async {
    await super.send(data);
    final message = wireCodec.decode(data);
    if (message != null) {
      _answer(message, this);
    }
  }
}

/// Loses [connection] after [turns] turns of the microtask queue.
Future<void> loseAfter(int turns, ScriptedConnection connection) async {
  for (var i = 0; i < turns; i++) {
    await Future<void>.microtask(() {});
  }
  connection.receiveError(StateError('broken'));
}

/// A plugin that throws [error] from every callback, or from
/// [onDisconnected] alone.
class ThrowingPlugin extends ClientSyncPlugin {
  ThrowingPlugin({this.onlyOnDisconnected = false})
      : error = StateError('plugin');

  final Error error;
  final bool onlyOnDisconnected;

  void _fail() {
    if (!onlyOnDisconnected) {
      throw error;
    }
  }

  @override
  String get name => 'throwing';

  @override
  MessageCodec<Message> get messageCodec => const NullCodec();

  @override
  void onMessage(Message message) => _fail();

  @override
  void onConnected() => _fail();

  @override
  void onDisconnected() => throw error;

  @override
  void dispose() => _fail();
}
