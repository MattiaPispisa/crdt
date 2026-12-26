// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';
import 'package:greyhound_core/src/services/room/room_session.dart';
import 'package:greyhound_core/src/widgets/password_form.dart';

/// Tells why the server keeps this device out of [room], and what to do. Draws
/// nothing while it does not.
class RoomNotice extends StatelessWidget {
  /// Creates the notice of [room].
  const RoomNotice({required this.room, super.key});

  /// The room to follow.
  final RoomSession room;

  Future<void> _changePassword(BuildContext context) async {
    final l10n = context.l10n;
    final password = await showPasswordDialog(
      context,
      title: l10n.changePassword,
      submitLabel: l10n.join,
      note: l10n.enterPasswordNote,
    );
    // The room may have reopened below the dialog: no check of `mounted`.
    if (password != null) {
      await room.reopen(password: password);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ValueListenableBuilder(
      valueListenable: room.refusal,
      builder: (context, reason, _) => switch (reason) {
        null => const SizedBox.shrink(),
        RoomRefusalReason.password => _Notice(
          text: l10n.roomPasswordRefused,
          actions: [
            (label: l10n.tryAgain, onPressed: () => unawaited(room.reopen())),
            (
              label: l10n.changePassword,
              onPressed: () => unawaited(_changePassword(context)),
            ),
          ],
        ),
        RoomRefusalReason.full => _Notice(text: l10n.roomFull),
        RoomRefusalReason.replaced => _Notice(
          text: l10n.roomReplaced,
          actions: [
            (label: l10n.useHere, onPressed: () => unawaited(room.reopen())),
          ],
        ),
      },
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.actions = const []});

  final String text;
  final List<({String label, VoidCallback onPressed})> actions;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.secondaryContainer,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text, style: TextStyle(color: colors.onSecondaryContainer)),
            if (actions.isNotEmpty)
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                children: [
                  for (final (:label, :onPressed) in actions)
                    TextButton(onPressed: onPressed, child: Text(label)),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
