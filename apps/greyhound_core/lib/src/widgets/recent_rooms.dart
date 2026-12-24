// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:greyhound_core/l10n/gen/app_l10n.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/services/room/room_library.dart';
import 'package:greyhound_core/src/widgets/room_row.dart';
import 'package:intl/intl.dart';

/// The rooms this device opened last, as a discreet list of shortcuts back
/// into them, each one with the action to delete it.
///
/// Shows the last [kRecentRoomsLimit] rooms, and a way to the full list when
/// the device keeps more. Draws nothing when there is no room.
class RecentRooms extends StatefulWidget {
  /// Creates the list, opening a room with [onOpen] when a row is tapped.
  const RecentRooms({required this.onOpen, required this.onSeeAll, super.key});

  /// Called with the room id of the tapped row.
  final void Function(String roomId) onOpen;

  /// Called to show every room.
  final VoidCallback onSeeAll;

  @override
  State<RecentRooms> createState() => _RecentRoomsState();
}

class _RecentRoomsState extends State<RecentRooms> {
  @override
  void initState() {
    super.initState();
    unawaited(getIt<RoomLibrary>().loadStoredRooms());
  }

  @override
  Widget build(BuildContext context) {
    final library = getIt<RoomLibrary>();
    return BlocSelector<UserSettingsCubit, UserSettingsState, List<RecentRoom>>(
      selector: (settings) => settings.recentRooms,
      builder: (context, rooms) => ListenableBuilder(
        listenable: library,
        builder: (context, _) {
          final known = {for (final room in rooms) room.roomId};
          final hasMore =
              rooms.length > kRecentRoomsLimit ||
              library.storedRoomIds.any((id) => !known.contains(id));
          if (rooms.isEmpty && !hasMore) {
            return const SizedBox.shrink();
          }

          final theme = Theme.of(context);
          final now = DateTime.now().toUtc();

          return Padding(
            // Kept here rather than on the page, so an empty list takes no
            // room at all.
            padding: const EdgeInsets.only(top: 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (rooms.isEmpty)
                      const Spacer()
                    else
                      Expanded(
                        child: Text(
                          context.l10n.recentlyOpened,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      ),
                    if (hasMore)
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: widget.onSeeAll,
                        child: Text(context.l10n.seeAllRooms),
                      ),
                  ],
                ),
                for (final room in rooms.take(kRecentRoomsLimit))
                  RoomRow(
                    key: ValueKey(room.roomId),
                    roomId: room.roomId,
                    opened: relativeTime(context.l10n, room.openedAt, now),
                    onOpen: () => widget.onOpen(room.roomId),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// How long before [now] the moment [past] was, in the words of [l10n].
///
/// Coarse on purpose: a list only has to say which room was left most
/// recently. Past a week it gives the date instead, where the exact day says
/// more than "13 days ago" — written the way the locale writes a date, so an
/// Italian reader gets `05/03/2026` and an English one `3/5/2026`.
String relativeTime(AppL10n l10n, DateTime past, DateTime now) {
  final elapsed = now.difference(past);
  if (elapsed.inMinutes < 1) {
    return l10n.relativeJustNow;
  }
  if (elapsed.inHours < 1) {
    return l10n.relativeMinutesAgo(elapsed.inMinutes);
  }
  if (elapsed.inDays < 1) {
    return l10n.relativeHoursAgo(elapsed.inHours);
  }
  if (elapsed.inDays < 7) {
    return elapsed.inDays == 1
        ? l10n.relativeYesterday
        : l10n.relativeDaysAgo(elapsed.inDays);
  }

  return DateFormat.yMd(l10n.localeName).format(past.toLocal());
}
