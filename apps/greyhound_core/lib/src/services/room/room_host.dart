// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/replica.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:greyhound_core/src/services/awareness/'
    'awareness_service.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';
import 'package:greyhound_core/src/services/room/room_session.dart';

/// How often a client that is connecting is asked for its refusal.
const _refusalPollInterval = Duration(seconds: 1);

const _normalRefusals = {
  SignalingProtocol.errorJoinRefused,
  SignalingProtocol.errorRoomFull,
  SignalingProtocol.errorPeerReplaced,
};

bool _isNormal(SyncFault fault) => switch (fault.kind) {
  SyncFaultKind.connection => true,
  SyncFaultKind.refusal => _normalRefusals.contains(switch (fault.error) {
    ErrorMessage(:final code) || SyncIncompatibility(:final code) => code,
    _ => null,
  }),
  SyncFaultKind.data || SyncFaultKind.plugin => false,
};

/// Opens a room and keeps it alive for as long as the [State] using it is in
/// the tree.
///
/// A room is a [CRDTReplica] — the document restored from this device, and
/// the sync client on it — plus what the app builds on top: the undo
/// history and the awareness service. [room] is `null` until all of it is
/// ready, and disposing the state closes all of it.
///
/// `RoomBuilder` is this mixin as a widget, and is what a screen should use.
/// Mix it in directly only to own a room somewhere a builder cannot go.
///
/// A state that mixes this in must give a [roomId] and must not open the
/// document itself.
mixin RoomHost<T extends StatefulWidget> on State<T> {
  /// The room to open.
  String get roomId;

  /// What opens the room first; needed when [GreyhoundConfig.access] is set.
  RoomKey? get roomKey => null;

  final GreyhoundConfig _config = getIt();
  final EnLogger _roomLogger = loggerFor(LogScope.room);
  final EnLogger _syncLogger = loggerFor(LogScope.sync);

  // Kept because `dispose` cannot read the context.
  late RoomsCubit _rooms;
  RoomKey? _key;
  _OpenRoom? _open;
  RoomSession? _room;
  Future<void>? _reopening;
  AppLifecycleListener? _lifecycle;

  /// The open room, or `null` while the local copy is still being read.
  ///
  /// Showing an editor before this is set would let someone type into a
  /// document that is about to be replaced.
  RoomSession? get room => _room;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_open != null || _reopening != null) {
      return;
    }

    _rooms = context.read<RoomsCubit>();
    _key = roomKey;
    if (_config.access != null) {
      _lifecycle = AppLifecycleListener(onShow: _onShow);
    }
    unawaited(_openRoom());
  }

  /// Closes the room, waits until the storage is closed, and opens it again:
  /// see [RoomSession.reopen].
  Future<void> reopen({String? password}) {
    final running = _reopening;
    if (running != null) {
      // Two taps are one. A password still gets its turn.
      return password == null
          ? running
          : running.then((_) => reopen(password: password));
    }
    if (!mounted) {
      return Future.value();
    }
    return _reopening = _reopen(password).whenComplete(() => _reopening = null);
  }

  Future<void> _reopen(String? password) async {
    _roomLogger.info('Reopening room $roomId');
    setState(() => _room = null);
    // The pages leave the tree before their document closes.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) {
      return;
    }
    _closeRoom();

    if (password != null) {
      try {
        _key = await _config.access!.createKey(roomId, password);
      } catch (error, stackTrace) {
        _roomLogger.error(
          'Cannot create the room key',
          error: error,
          stackTrace: stackTrace,
          tags: {'room': roomId},
        );
      }
      if (!mounted) {
        return;
      }
    }
    await _openRoom();
  }

  void _onShow() {
    // Not after `replaced`: two tabs would take the room from each other.
    if (_open?.refusal.value == RoomRefusalReason.password) {
      unawaited(reopen());
    }
  }

  Future<void> _openRoom() {
    _roomLogger.info('Opening room $roomId');
    final profile = context.read<UserSettingsCubit>().state;
    // Before the replica: the sync client carries its plugin.
    final awareness = AwarenessService(
      name: profile.displayName,
      color: profile.color,
    );
    // Hive hands out a box that is still open with what it held: a room opened
    // before its last close ends would miss the last writes.
    final closing = _rooms.closingOf(roomId);
    final open = _open = _OpenRoom(
      awareness: awareness,
      replica: closing == null
          ? _openReplica(awareness)
          : closing.then(
              (_) => mounted && !_rooms.state.deletionOf(roomId).isPending
                  ? _openReplica(awareness)
                  : null,
            ),
    );
    return _showRoom(open);
  }

  Future<CRDTReplica> _openReplica(AwarenessService awareness) {
    final access = _config.access;
    final plugins = [awareness.plugin];
    // Kept for the faults that come after the state is gone.
    final room = roomId;
    return CRDTReplica.open(
      documentId: roomId,
      storage: _config.openRoomStorage,
      sync: (document) {
        final client = access == null
            ? _config.createClient(document, plugins)
            : access.createClient(document, plugins, _key!);
        // Here, before the replica connects it: `faults` replays nothing.
        client.faults.listen((fault) => _logFault(room, fault));
        return client;
      },
      // A device that cannot read its storage still edits the room. It starts
      // empty, fills up from the other peers, and keeps nothing for the next
      // launch.
      onStorageError: reportRoomError,
    );
  }

  void _logFault(String room, SyncFault fault) {
    final kind = fault.kind.name;
    if (_isNormal(fault)) {
      _syncLogger.warning(
        'Room $room: $kind fault, ${fault.reason}: ${fault.error}',
      );
    } else {
      _syncLogger.error(
        'Sync fault: $kind',
        error: fault.error,
        stackTrace: fault.stackTrace,
        tags: {'room': room, 'reason': fault.reason},
      );
    }
  }

  Future<void> _showRoom(_OpenRoom open) async {
    final replica = await open.replica;
    if (replica == null) {
      return;
    }

    // After the first await on purpose: the cubit is read while the tree is
    // building, and emitting there would change state mid-build. The room is
    // recorded even when the teardown below wins, because the user did open
    // it.
    _rooms.markOpened(roomId);

    // `dispose` ran while the storage was being read, and closes the replica
    // on its own.
    if (!mounted || !identical(_open, open)) {
      return;
    }

    final sync = replica.client!;
    open
      ..status.value = sync.connectionStatusValue
      ..statusSubscription = sync.connectionStatus.listen((value) {
        _logStatus(value);
        open.status.value = value;
        _followAccess(open, sync);
      });
    _followAccess(open, sync);

    final text = CRDTFugueTextHandler(replica.document, kHandlerId);
    _roomLogger.info(
      'Document of room $roomId opened: peer ${replica.document.peerId}, '
      '${text.value.length} characters, '
      '${replica.persistence == null ? 'no' : 'with'} local storage',
    );
    final undo = open.undo = CRDTUndoManager(replica.document)..track(text);
    setState(() {
      _room = RoomSession(
        roomId: roomId,
        document: replica.document,
        text: text,
        undo: undo,
        awareness: open.awareness,
        status: open.status,
        persistence: replica.persistence,
        key: _key,
        refusal: open.refusal,
        reopen: reopen,
      );
    });
  }

  /// Takes in what [client] says of the access to the room: a refusal, or that
  /// the key in use is right.
  void _followAccess(_OpenRoom open, CRDTSyncClient client) {
    final access = _config.access;
    if (access == null) {
      return;
    }

    final status = client.connectionStatusValue;
    final refusal = access.refusalOf(client);
    if (status.isConnected) {
      // The client keeps the refusal it got over.
      open
        ..pastRefusal = refusal?.source
        ..refusal.value = null;
      if (!open.keySaved) {
        open.keySaved = true;
        unawaited(_saveKey(access, _key!));
      }
    } else {
      open.refusal.value =
          refusal != null &&
              refusal.reason == RoomRefusalReason.full &&
              identical(refusal.source, open.pastRefusal)
          ? null
          : refusal?.reason;
    }

    // A retry can be refused without any change of status.
    final retrying =
        status == ConnectionStatus.connecting ||
        status == ConnectionStatus.reconnecting;
    if (!retrying) {
      open.refusalPoll?.cancel();
      open.refusalPoll = null;
    } else {
      open.refusalPoll ??= Timer.periodic(
        _refusalPollInterval,
        (_) => _followAccess(open, client),
      );
    }
  }

  Future<void> _saveKey(RoomAccess access, RoomKey key) async {
    try {
      await access.saveKey(roomId, key);
    } catch (error, stackTrace) {
      _roomLogger.error(
        'Cannot save the room key',
        error: error,
        stackTrace: stackTrace,
        tags: {'room': roomId},
      );
    }
  }

  /// Reports a failure of the local copy, which never stops the room.
  ///
  /// Override it to show the user something; the default logs it and hands it
  /// to [FlutterError.reportError].
  @protected
  void reportRoomError(Object error, StackTrace stackTrace) {
    _roomLogger.error(
      'Room storage failed',
      error: error,
      stackTrace: stackTrace,
      tags: {'room': roomId},
    );
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'greyhound_core',
        context: ErrorDescription('storing room $roomId'),
      ),
    );
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _closeRoom();
    super.dispose();
  }

  /// Closes what is open, if anything. The [RoomsCubit] knows when it is over.
  void _closeRoom() {
    final open = _open;
    if (open == null) {
      return;
    }
    _open = null;
    open.dispose();
    // Not awaited: `dispose` cannot wait. The replica writes what is still
    // waiting before it lets the document go.
    _roomLogger.info('Closing room $roomId');
    _rooms.trackClosing(
      roomId,
      open.replica.then((replica) => replica?.close()),
    );
  }

  void _logStatus(ConnectionStatus status) {
    final message = 'Room $roomId: ${status.name}';
    switch (status) {
      case ConnectionStatus.connected:
      case ConnectionStatus.connecting:
      case ConnectionStatus.reconnecting:
        _syncLogger.info(message);
      case ConnectionStatus.disconnected:
      case ConnectionStatus.error:
      case ConnectionStatus.unsupported:
        _syncLogger.warning(message);
    }
  }
}

/// What one opening of a room holds.
class _OpenRoom {
  _OpenRoom({required this.awareness, required this.replica})
    : status = ValueNotifier(ConnectionStatus.disconnected),
      refusal = ValueNotifier(null);

  final AwarenessService awareness;

  /// `null` when the room did not have to open any more.
  final Future<CRDTReplica?> replica;

  final ValueNotifier<ConnectionStatus> status;
  final ValueNotifier<RoomRefusalReason?> refusal;
  CRDTUndoManager? undo;
  StreamSubscription<ConnectionStatus>? statusSubscription;
  Timer? refusalPoll;

  /// The source of the refusal that came before the last successful join.
  Object? pastRefusal;
  bool keySaved = false;

  /// Disposes everything but [replica], which comes after.
  void dispose() {
    unawaited(statusSubscription?.cancel());
    refusalPoll?.cancel();
    status.dispose();
    refusal.dispose();
    undo?.dispose();
    awareness.dispose();
  }
}
