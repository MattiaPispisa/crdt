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
import 'package:greyhound_core/src/services/room/room_library.dart';

/// One room of a list: its id, when it was opened and the action to delete it.
///
/// The deletion is confirmed in a dialog. While it is pending in [RoomLibrary]
/// the room cannot be opened.
class RoomRow extends StatelessWidget {
  /// Creates the row of the room named [roomId], opened with [onOpen].
  const RoomRow({
    required this.roomId,
    required this.onOpen,
    this.opened,
    super.key,
  });

  /// The room of the row.
  final String roomId;

  /// How long ago the room was opened; `null` when unknown.
  final String? opened;

  /// Called when the row is tapped.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final library = getIt<RoomLibrary>();
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.outline,
    );

    return ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        final deleting = library.isDeleting(roomId);
        return InkWell(
          onTap: deleting ? null : onOpen,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      roomId,
                      style: style?.copyWith(fontFamily: kMonospaceFontFamily),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (library.isStalled(roomId))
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
                tooltip: context.l10n.deleteRoom(roomId),
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                color: theme.colorScheme.outline,
                icon: Icon(
                  deleting ? Icons.hourglass_empty : Icons.delete_outline,
                ),
                onPressed: deleting
                    ? null
                    : () => unawaited(_confirmDeletion(context)),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmDeletion(BuildContext context) async {
    final l10n = context.l10n;
    // Read now: the row may be gone when the deletion ends.
    final settings = context.read<UserSettingsCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final notice = getIt<GreyhoundConfig>().deleteRoomNotice.of(
      Localizations.localeOf(context),
    );

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteRoomTitle(roomId)),
        content: Text(notice),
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

    final deleted = await getIt<RoomLibrary>().delete(
      roomId,
      forget: () => settings.forgetRoom(roomId),
    );
    if (!deleted && messenger.mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.deleteRoomFailed(roomId))),
      );
    }
  }
}
