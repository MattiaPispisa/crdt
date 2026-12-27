// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';
import 'package:greyhound_core/src/services/room/room_session.dart';
import 'package:greyhound_core/src/widgets/room_builder.dart';
import 'package:greyhound_core/src/widgets/room_gate.dart';

/// Opens the room named by [roomId] and keeps it open for every page of the
/// room.
///
/// The pages below it, the editor and the history, read the document from
/// `CrdtProvider` and the whole [RoomSession] from the tree. Moving from one
/// page to the other closes nothing; leaving the room does.
///
/// In an app with a [RoomAccess] a [RoomGate] finds the key first.
class RoomShell extends StatelessWidget {
  /// Creates the shell of the room named by [roomId], around its pages.
  const RoomShell({required this.roomId, required this.child, super.key});

  /// The room to open. It is the document id and the key peers meet under.
  final String roomId;

  /// The pages of the room.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final access = getIt<GreyhoundConfig>().access;
    if (access == null) {
      return _buildRoom(null);
    }
    return RoomGate(
      key: ValueKey(roomId),
      roomId: roomId,
      access: access,
      loading: _buildLoading,
      builder: (_, key) => _buildRoom(key),
    );
  }

  Widget _buildRoom(RoomKey? roomKey) {
    return RoomBuilder(
      // A shell outlives a change of room, and a room is opened only once by
      // its state: another room needs another state.
      key: ValueKey(roomId),
      roomId: roomId,
      roomKey: roomKey,
      loading: _buildLoading,
      builder: (context, room) => RepositoryProvider<RoomSession>.value(
        value: room,
        child: OfferedPasswordListener(room: room, child: child),
      ),
    );
  }

  // The frame of the page, so nothing jumps when the room arrives.
  Widget _buildLoading(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.roomTitle(roomId))),
    body: const Center(child: CircularProgressIndicator()),
  );
}
