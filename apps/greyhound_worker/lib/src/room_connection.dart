// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:crdt_lf_sync/transport.dart';
import 'package:greyhound_worker/src/worker_socket.dart';

/// One socket of a room.
///
/// What it knows survives hibernation, in the attachment of the socket.
class RoomConnection implements TransportConnection {
  /// Connects [socket] to [room].
  ///
  /// Nothing is sent while [isMuted] returns `true`. [onEnded] runs once, when
  /// the connection ends.
  RoomConnection({
    required WorkerSocket socket,
    required String sessionId,
    required String room,
    required bool Function() isMuted,
    required void Function() onEnded,
    String? address,
  }) : this._(
          socket: socket,
          sessionId: sessionId,
          room: room,
          isMuted: isMuted,
          onEnded: onEnded,
          address: address,
          lastMessageAt: clock.now(),
          data: {},
        );

  RoomConnection._({
    required WorkerSocket socket,
    required this.sessionId,
    required this.room,
    required bool Function() isMuted,
    required void Function() onEnded,
    required this.address,
    required this.lastMessageAt,
    required Map<String, Object?> data,
    this.opening,
    this.presence,
  })  : _socket = socket,
        _isMuted = isMuted,
        _onEnded = onEnded,
        _data = data,
        _incoming = StreamController<List<int>>(),
        _isOpen = true;

  /// Throws when [attachment] is not one that [save] wrote.
  factory RoomConnection.restored({
    required WorkerSocket socket,
    required String attachment,
    required bool Function() isMuted,
    required void Function() onEnded,
  }) {
    final json = jsonDecode(attachment) as Map<String, dynamic>;
    return RoomConnection._(
      socket: socket,
      sessionId: json['id'] as String,
      room: json['room'] as String,
      isMuted: isMuted,
      onEnded: onEnded,
      address: json['address'] as String?,
      lastMessageAt: DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
      data: json['data'] as Map<String, dynamic>? ?? {},
      opening: json['opening'] as Map<String, dynamic>?,
      presence: json['presence'] as Map<String, dynamic>?,
    );
  }

  final WorkerSocket _socket;
  final bool Function() _isMuted;
  final void Function() _onEnded;
  final StreamController<List<int>> _incoming;
  final Map<String, Object?> _data;
  bool _isOpen;

  /// The id of the session on the host.
  final String sessionId;

  /// The room id, from the path.
  final String room;

  /// The IP address of the client; `null` when it is not kept.
  final String? address;

  /// When the last message arrived.
  DateTime lastMessageAt;

  /// The saved opening frame; `null` while the session is not open.
  Map<String, dynamic>? opening;

  /// The saved presence frame; `null` for none.
  Map<String, dynamic>? presence;

  /// Values of the app, saved with the connection.
  Map<String, Object?> get data => Map.unmodifiable(_data);

  /// Saves [value], a JSON value, under [key] of [data].
  void putData(String key, Object? value) {
    _data[key] = value;
    save();
  }

  /// Writes the attachment.
  ///
  /// When the socket refuses it, the [presence] is dropped. When it still
  /// refuses it, the connection closes.
  void save() {
    if (!_isOpen || _write()) {
      return;
    }
    presence = null;
    if (!_write()) {
      unawaited(close());
    }
  }

  bool _write() {
    final attachment = jsonEncode({
      'id': sessionId,
      'room': room,
      'at': lastMessageAt.millisecondsSinceEpoch,
      if (address != null) 'address': address,
      if (opening != null) 'opening': opening,
      if (presence != null) 'presence': presence,
      if (_data.isNotEmpty) 'data': _data,
    });
    try {
      _socket.attachment = attachment;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Hands [bytes] to the host.
  void receive(List<int> bytes) {
    if (_isOpen) {
      _incoming.add(bytes);
    }
  }

  /// Ends this side after the socket closed.
  void end() {
    if (!_isOpen) {
      return;
    }
    _isOpen = false;
    _socket.discard();
    unawaited(_incoming.close());
    _onEnded();
  }

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  bool get isConnected => _isOpen;

  @override
  Future<void> send(List<int> data) async {
    if (!_isOpen || _isMuted()) {
      return;
    }
    _socket.send(data is Uint8List ? data : Uint8List.fromList(data));
  }

  @override
  Future<void> close() async {
    if (_isOpen) {
      end();
      _socket.closeQuietly();
    }
  }
}

/// Ends a socket that may be gone already.
extension WorkerSocketEnd on WorkerSocket {
  /// A closing socket can stay in `getWebSockets()`: without an attachment, a
  /// restore leaves it out.
  void discard() {
    try {
      attachment = null;
    } catch (_) {
      // The socket is gone.
    }
  }

  /// Closes the socket, and ignores a failure.
  void closeQuietly() {
    try {
      close();
    } catch (_) {
      // The socket is gone.
    }
  }
}
