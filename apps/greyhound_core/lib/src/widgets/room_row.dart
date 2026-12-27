// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';

/// One room of a list: its id, when it was opened and the action to delete it.
///
/// The deletion is confirmed in a dialog. While it is pending the room cannot
/// be opened.
class RoomRow extends StatelessWidget {
  /// Creates the row of [room], opened with [onOpen].
  const RoomRow({
    required this.room,
    required this.onOpen,
    this.opened,
    super.key,
  });

  /// The room of the row.
  final Room room;

  /// How long ago the room was opened; `null` when unknown.
  final String? opened;

  /// Called when the row is tapped.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final config = getIt<GreyhoundConfig>();
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.outline,
    );
    final deleting = room.deletion.isPending;

    return InkWell(
      onTap: deleting ? null : onOpen,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  room.id,
                  style: style?.copyWith(fontFamily: kMonospaceFontFamily),
                  overflow: TextOverflow.ellipsis,
                ),
                if (room.deletion == RoomDeletion.stalled)
                  Text(
                    context.l10n.deleteRoomPending,
                    style: style?.copyWith(color: theme.colorScheme.error),
                  ),
              ],
            ),
          ),
          if (opened case final opened?) ...[
            const SizedBox(width: 12),
            Text(opened, style: style),
          ],
          const SizedBox(width: 4),
          IconButton(
            tooltip: context.l10n.deleteRoom(room.id),
            iconSize: 18,
            visualDensity: VisualDensity.compact,
            color: theme.colorScheme.outline,
            icon: Icon(deleting ? Icons.hourglass_empty : Icons.delete_outline),
            onPressed: deleting
                ? null
                : () => unawaited(_confirmDeletion(context, config)),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeletion(
    BuildContext context,
    GreyhoundConfig config,
  ) async {
    final l10n = context.l10n;
    // Read now: the row may be gone when the deletion ends.
    final rooms = context.read<RoomsCubit>();
    final messenger = ScaffoldMessenger.of(context);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteRoomTitle(room.id)),
        content: Text(config.deleteRoomNotice.of(context.locale)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }

    final deleted = await rooms.delete(room.id);
    if (!deleted && messenger.mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.deleteRoomFailed(room.id))),
      );
    }
  }
}
