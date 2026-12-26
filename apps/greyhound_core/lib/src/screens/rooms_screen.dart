// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/routing/app_navigation.dart';
import 'package:greyhound_core/src/widgets/recent_rooms.dart';
import 'package:greyhound_core/src/widgets/room_row.dart';

/// Every room kept on this device.
///
/// First the recent rooms, by last opening. Then, with no date, the rooms
/// found only in the storage.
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
    unawaited(context.read<RoomsCubit>().loadStored());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.roomsTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: BlocBuilder<RoomsCubit, RoomsState>(
              builder: (context, state) {
                final rooms = state.rooms;
                if (rooms.isEmpty) {
                  return Center(child: Text(context.l10n.noRooms));
                }

                final now = DateTime.now().toUtc();
                return ListView.builder(
                  padding: const EdgeInsets.all(24),
                  itemCount: rooms.length,
                  itemBuilder: (context, index) {
                    final room = rooms[index];
                    return RoomRow(
                      key: ValueKey(room.id),
                      room: room,
                      opened: openedLabel(context.l10n, room, now),
                      onOpen: () => context.goRoom(room.id),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
