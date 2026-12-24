// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/routing/app_navigation.dart';
import 'package:greyhound_core/src/services/room/room_library.dart';
import 'package:greyhound_core/src/widgets/recent_rooms.dart';
import 'package:greyhound_core/src/widgets/room_row.dart';

/// Every room kept on this device.
///
/// First the rooms of the settings, by last opening. Then, with no date, the
/// rooms found only in the storage.
class RoomsScreen extends StatefulWidget {
  /// Creates the page.
  const RoomsScreen({super.key});

  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(getIt<RoomLibrary>().loadStoredRooms());
  }

  @override
  Widget build(BuildContext context) {
    final library = getIt<RoomLibrary>();
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.roomsTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child:
                BlocSelector<
                  UserSettingsCubit,
                  UserSettingsState,
                  List<RecentRoom>
                >(
                  selector: (settings) => settings.recentRooms,
                  builder: (context, opened) => ListenableBuilder(
                    listenable: library,
                    builder: (context, _) {
                      final known = {for (final room in opened) room.roomId};
                      final storedOnly =
                          library.storedRoomIds.difference(known).toList()
                            ..sort();
                      final count = opened.length + storedOnly.length;
                      if (count == 0) {
                        return Center(child: Text(context.l10n.noRooms));
                      }

                      final now = DateTime.now().toUtc();
                      return ListView.builder(
                        padding: const EdgeInsets.all(24),
                        itemCount: count,
                        itemBuilder: (context, index) {
                          final room = index < opened.length
                              ? opened[index]
                              : null;
                          final roomId =
                              room?.roomId ?? storedOnly[index - opened.length];
                          return RoomRow(
                            key: ValueKey(roomId),
                            roomId: roomId,
                            opened: room == null
                                ? null
                                : relativeTime(
                                    context.l10n,
                                    room.openedAt,
                                    now,
                                  ),
                            onOpen: () => context.goRoom(roomId),
                          );
                        },
                      );
                    },
                  ),
                ),
          ),
        ),
      ),
    );
  }
}
