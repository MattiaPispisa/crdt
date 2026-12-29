// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/plugins.dart';
import 'package:crdt_lf_sync/session_host.dart';
import 'package:greyhound_worker/src/room_connection.dart';
import 'package:greyhound_worker/src/worker_room.dart';
import 'package:greyhound_worker/src/worker_socket.dart';

/// The frame that opened a session.
class Opening {
  /// Creates the opening that [peerId] sent.
  Opening(this.message, this.peerId);

  /// What a restore replays: leave out what must not be saved.
  final Message message;

  /// The peer that opened the session.
  final PeerId peerId;
}

/// Creates the host that serves [room].
typedef CreateHost = SessionHostServer<ClientSession> Function(
  HibernatingRoom room,
);

/// `null`, or a throw, means that the frame is unreadable.
typedef RebuildOpening = Opening? Function(Map<String, dynamic> json);

/// Receives what the room catches.
typedef OnRoomError = void Function(Object error, StackTrace stackTrace);

/// A [WorkerRoom] that serves a session host and survives hibernation.
///
/// During a restore, the host must answer an opening without timers or I/O.
class HibernatingRoom implements WorkerRoom {
  /// Creates a room served by the host of [createHost].
  ///
  /// A frame of type [openingType] opens a session, and [rebuildOpening] reads
  /// it. The last frame of type [presenceType] is saved too. An opening closes
  /// the other connections silent for longer than [silenceLimit].
  /// [savesAddress] keeps the IP address of each connection. [onError] receives
  /// what the room catches.
  HibernatingRoom({
    required CreateHost createHost,
    required int openingType,
    required RebuildOpening rebuildOpening,
    required Duration silenceLimit,
    required OnRoomError onError,
    int? presenceType,
    bool savesAddress = false,
  })  : _createHost = createHost,
        _openingType = openingType,
        _rebuildOpening = rebuildOpening,
        _silenceLimit = silenceLimit,
        _onError = onError,
        _presenceType = presenceType,
        _savesAddress = savesAddress,
        _connections = {},
        _openings = {},
        _replayed = {},
        _isRestoring = false {
    // One error zone for the whole room: a future that fails never reaches a
    // listener in another one.
    _zone = Zone.current.fork(
      specification: ZoneSpecification(
        handleUncaughtError: (_, __, ___, error, stackTrace) =>
            _report(error, stackTrace),
      ),
    );
  }

  static const _fragmentWait = Duration(seconds: 60);
  static const _connectionKey = #greyhoundWorkerConnection;

  final CreateHost _createHost;
  final int _openingType;
  final RebuildOpening _rebuildOpening;
  final Duration _silenceLimit;
  final OnRoomError _onError;
  final int? _presenceType;
  final bool _savesAddress;

  late final Zone _zone;
  late final SessionHostServer<ClientSession> _host = _startHost();
  final Map<WorkerSocket, RoomConnection> _connections;

  /// The openings of a session that the host has not accepted yet.
  final Map<String, List<Opening>> _openings;

  /// The sessions whose replayed opening the host accepted.
  final Set<String> _replayed;
  bool _isRestoring;
  Timer? _fragmentTimer;

  /// Whether a [restore] is running.
  bool get isRestoring => _isRestoring;

  /// The open connections.
  List<RoomConnection> get connections =>
      List.unmodifiable(_connections.values);

  /// The connection whose message or timer runs now.
  RoomConnection? get currentConnection =>
      Zone.current[_connectionKey] as RoomConnection?;

  @override
  Future<void> restore(List<WorkerSocket> sockets) => _zone.run(() async {
        // Sends are muted: the clients got these answers before the sleep.
        _isRestoring = true;
        try {
          await _restore(sockets);
        } catch (error, stackTrace) {
          _report(error, stackTrace);
          _closeAll(sockets);
        } finally {
          _isRestoring = false;
          _replayed.clear();
        }
      });

  @override
  void accept(
    WorkerSocket socket,
    String sessionId,
    String room,
    String? address,
  ) =>
      _guard(() {
        final connection = RoomConnection(
          socket: socket,
          sessionId: sessionId,
          room: room,
          address: _savesAddress ? address : null,
          isMuted: () => _isRestoring,
          onEnded: () => _forget(socket),
        );
        _connections[socket] = connection;
        connection.save();
        if (!connection.isConnected) {
          return;
        }
        try {
          _connect(connection);
        } catch (_) {
          unawaited(connection.close());
          rethrow;
        }
      });

  @override
  void message(WorkerSocket socket, Uint8List bytes) => _guard(() {
        final connection = _connections[socket];
        if (connection == null) {
          return _handleUnknown(socket);
        }
        if (_isFragment(bytes)) {
          _stayAwake();
        } else {
          _inspect(connection, bytes);
        }
        connection
          ..lastMessageAt = clock.now()
          ..save()
          ..receive(bytes);
      });

  @override
  void closed(WorkerSocket socket) => _guard(() {
        final connection = _connections[socket];
        if (connection == null) {
          return _handleUnknown(socket);
        }
        connection.end();
      });

  Future<void> _restore(List<WorkerSocket> sockets) async {
    for (final socket in sockets) {
      final attachment = socket.attachment;
      if (attachment == null) {
        socket.closeQuietly();
        continue;
      }
      _connections[socket] = RoomConnection.restored(
        socket: socket,
        attachment: attachment,
        isMuted: () => _isRestoring,
        onEnded: () => _forget(socket),
      );
    }

    final restored = connections..forEach(_connect);

    final opened = [
      for (final connection in restored)
        if (connection.opening != null) connection,
    ];
    for (final connection in opened) {
      _replay(connection, connection.opening!);
      if (connection.presence case final presence?) {
        _replay(connection, presence);
      }
    }
    // A timer runs after every microtask, so after the replayed frames.
    await Future<void>(() {});
    if (!opened.every((each) => _replayed.contains(each.sessionId))) {
      throw StateError('[HibernatingRoom] the host refused a saved opening');
    }
  }

  void _replay(RoomConnection connection, Map<String, dynamic> frame) =>
      connection.receive(utf8.encode(jsonEncode(frame)));

  SessionHostServer<ClientSession> _startHost() {
    final host = _createHost(this);
    unawaited(
      host.serverEvents
          .where((event) => event.type == ServerEventType.clientHandshake)
          .forEach((event) => _handleHandshake(event.data!)),
    );
    return host;
  }

  void _connect(RoomConnection connection) {
    // Created here, so that it never belongs to the zone of one connection.
    final host = _host;
    final zone = Zone.current.fork(
      zoneValues: {_connectionKey: connection},
      specification: ZoneSpecification(
        // A pending timer blocks the hibernation, and every session starts a
        // periodic one.
        createPeriodicTimer: (_, __, ___, ____, _____) => const _NoTimer(),
      ),
    );
    final session = zone.run(
      () => host.acceptConnection(connection, sessionId: connection.sessionId),
    );
    if (session == null) {
      throw StateError('[HibernatingRoom] the host refused a connection');
    }
  }

  void _handleHandshake(Map<String, dynamic> data) {
    final sessionId = data['clientId'] as String;
    if (_isRestoring) {
      _replayed.add(sessionId);
      return;
    }
    final connection = _connections.values
        .where((connection) => connection.sessionId == sessionId)
        .firstOrNull;
    if (connection == null || connection.opening != null) {
      return;
    }

    final opening = (_openings.remove(sessionId) ?? const [])
        .where(
          (opening) =>
              opening.peerId.toString() == data['peerId'] &&
              opening.message.documentId == data['documentId'],
        )
        .firstOrNull;
    if (opening == null) {
      // No restore could bring this session back.
      unawaited(connection.close());
      return;
    }
    connection
      ..opening = opening.message.toJson()
      ..save();
  }

  void _inspect(RoomConnection connection, Uint8List bytes) {
    final isOpen = connection.opening != null;
    if (isOpen && _presenceType == null) {
      return;
    }
    final json = _decode(bytes);
    final type = json?['type'];
    if (!isOpen && type == _openingType) {
      _closeSilent(connection);
      final opening = _tryRead(() => _rebuildOpening(json!));
      if (opening != null) {
        (_openings[connection.sessionId] ??= []).add(opening);
      }
    } else if (isOpen && type == _presenceType) {
      final presence = _tryRead(() => AwarenessUpdateMessage.fromJson(json!));
      if (presence != null &&
          presence.state.clientId == connection.sessionId &&
          presence.documentId == connection.opening!['documentId']) {
        connection.presence = presence.toJson();
      }
    }
  }

  void _closeSilent(RoomConnection opening) {
    final now = clock.now();
    for (final connection in connections) {
      if (connection != opening &&
          now.difference(connection.lastMessageAt) > _silenceLimit) {
        unawaited(connection.close());
      }
    }
  }

  /// A socket without an attachment is on its way out. Any other one left
  /// while the room was asleep, and the peers were never told.
  void _handleUnknown(WorkerSocket socket) {
    if (socket.attachment != null) {
      _closeAll([socket]);
    }
  }

  /// Closes the open connections and [others]: the clients connect again.
  void _closeAll(List<WorkerSocket> others) {
    final sockets = {..._connections.keys, ...others}
      ..forEach((socket) => socket.discard());
    for (final socket in sockets) {
      final connection = _connections[socket];
      if (connection == null) {
        socket.closeQuietly();
      } else {
        unawaited(connection.close());
      }
    }
  }

  void _forget(WorkerSocket socket) =>
      _openings.remove(_connections.remove(socket)?.sessionId);

  // A pending timer keeps the room awake: the pieces of a fragmented message
  // are only in memory.
  void _stayAwake() {
    _fragmentTimer?.cancel();
    _fragmentTimer = Timer(_fragmentWait, () {});
  }

  void _guard(void Function() body) => _zone.run(() {
        try {
          body();
        } catch (error, stackTrace) {
          _report(error, stackTrace);
        }
      });

  void _report(Object error, StackTrace stackTrace) {
    try {
      _onError(error, stackTrace);
    } catch (_) {
      // Nothing may leave the room: it would reset the Durable Object.
    }
  }

  static bool _isFragment(Uint8List bytes) {
    const marker = Protocol.fragmentMarker;
    return bytes.length >= marker.length &&
        marker.indexed.every((entry) => bytes[entry.$1] == entry.$2);
  }

  static Map<String, dynamic>? _decode(Uint8List bytes) => _tryRead(
        () => jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
      );

  static T? _tryRead<T>(T? Function() read) {
    try {
      return read();
    } catch (_) {
      return null;
    }
  }
}

class _NoTimer implements Timer {
  const _NoTimer();

  @override
  void cancel() {}

  @override
  bool get isActive => false;

  @override
  int get tick => 0;
}
