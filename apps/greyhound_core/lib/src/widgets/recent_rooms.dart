// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dart_time/dart_time.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:greyhound_core/l10n/gen/app_l10n.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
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
    unawaited(context.read<RoomsCubit>().loadStored());
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<RoomsCubit, RoomsState>(
      builder: (context, state) {
        if (state.rooms.isEmpty) {
          return const SizedBox.shrink();
        }
        final shown = state.recent.take(kRecentRoomsLimit).toList();
        final hasMore = state.rooms.length > shown.length;

        final theme = Theme.of(context);

        return Padding(
          // Kept here rather than on the page, so an empty list takes no
          // room at all.
          padding: const EdgeInsets.only(top: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (shown.isEmpty)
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
              for (final room in shown)
                RoomRow(
                  key: ValueKey(room.id),
                  room: room,
                  opened: openedLabel(context.l10n, room),
                  onOpen: () => widget.onOpen(room.id),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// How long ago the [room] was opened, in the words of [l10n]; `null` when it
/// is not recent.
String? openedLabel(AppL10n l10n, Room room) {
  final openedAt = room.openedAt;
  return openedAt == null ? null : relativeTime(l10n, openedAt);
}

/// How long ago the moment [past] was, in the words of [l10n].
///
/// Coarse on purpose: a list only has to say which room was left most
/// recently. Past a week it gives the date instead, where the exact day says
/// more than "13 days ago" — written the way the locale writes a date, so an
/// Italian reader gets `05/03/2026` and an English one `3/5/2026`.
String relativeTime(AppL10n l10n, DateTime past) {
  final now = clock.now();
  final elapsed = now.difference(past);
  if (elapsed < 1.minutes) {
    return l10n.relativeJustNow;
  }
  if (elapsed < 1.hours) {
    return l10n.relativeMinutesAgo(elapsed.inMinutes);
  }
  if (elapsed < 1.days) {
    return l10n.relativeHoursAgo(elapsed.inHours);
  }

  final localPast = past.toLocal();
  final days = [localPast, now.toLocal()].spanInDays;
  if (days < 7) {
    return days <= 1 ? l10n.relativeYesterday : l10n.relativeDaysAgo(days);
  }
  return DateFormat.yMd(l10n.localeName).format(localPast);
}
