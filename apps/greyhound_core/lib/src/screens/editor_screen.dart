// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/routing/app_navigation.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';
import 'package:greyhound_core/src/services/room/room_session.dart';
import 'package:greyhound_core/src/widgets/app_footer.dart';
import 'package:greyhound_core/src/widgets/editor_pane.dart';
import 'package:greyhound_core/src/widgets/export_menu.dart';
import 'package:greyhound_core/src/widgets/preview_pane.dart';
import 'package:greyhound_core/src/widgets/room_notice.dart';
import 'package:greyhound_core/src/widgets/router_back_button.dart';
import 'package:greyhound_core/src/widgets/status_bar.dart';

/// The collaborative room. A segmented control switches between edit, split
/// (side by side, stacked on narrow screens) and view-only layouts.
///
/// The room itself — document, undo, awareness, sync — belongs to
/// `RoomShell`, which holds it for every page of the room. This screen reads
/// it from the tree and only draws it, and the only state it keeps is which of
/// the three layouts is showing.
class EditorScreen extends StatefulWidget {
  /// Creates the editor of the room named by [roomId].
  const EditorScreen({required this.roomId, super.key});

  /// The room to draw. It is the document id and the key peers meet under.
  final String roomId;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

enum _ViewMode { edit, split, view }

class _EditorScreenState extends State<EditorScreen> {
  _EditorScreenState() : _config = getIt();

  final GreyhoundConfig _config;
  _ViewMode _mode = _ViewMode.split;

  @override
  Widget build(BuildContext context) {
    final room = context.read<RoomSession>();
    final invite = switch (room.key) {
      final key? => _config.access?.inviteTo(widget.roomId, key.password),
      null => null,
    };
    return Scaffold(
      appBar: AppBar(
        leading: const RouterBackButton(),
        title: Text(context.l10n.roomTitle(widget.roomId)),
        actions: [
          IconButton(
            tooltip: invite == null
                ? context.l10n.copyRoomId
                : context.l10n.copyInvite,
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: invite ?? widget.roomId),
              );
              if (!context.mounted) {
                return;
              }
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    invite == null
                        ? context.l10n.roomIdCopied
                        : context.l10n.inviteCopied,
                  ),
                ),
              );
            },
          ),
          IconButton(
            tooltip: context.l10n.historyTitle,
            icon: const Icon(Icons.history),
            onPressed: () => context.goHistory(widget.roomId),
          ),
          ExportMenu(fallbackName: '${_config.exportPrefix}-${widget.roomId}'),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SegmentedButton<_ViewMode>(
              segments: [
                ButtonSegment(
                  value: _ViewMode.edit,
                  icon: const Icon(Icons.edit),
                  label: Text(context.l10n.viewModeEdit),
                ),
                ButtonSegment(
                  value: _ViewMode.split,
                  icon: const Icon(Icons.vertical_split),
                  label: Text(context.l10n.viewModeSplit),
                ),
                ButtonSegment(
                  value: _ViewMode.view,
                  icon: const Icon(Icons.visibility),
                  label: Text(context.l10n.viewModeView),
                ),
              ],
              selected: {_mode},
              showSelectedIcon: false,
              onSelectionChanged: (selection) =>
                  setState(() => _mode = selection.single),
            ),
          ),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final editor = ValueListenableBuilder(
            valueListenable: room.refusal,
            builder: (context, refusal, _) => EditorPane(
              awareness: room.awareness,
              undo: room.undo,
              readOnly: refusal == RoomRefusalReason.replaced,
            ),
          );
          const preview = PreviewPane();
          return Column(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight / 2,
                ),
                child: RoomNotice(room: room),
              ),
              Expanded(
                child: switch (_mode) {
                  _ViewMode.edit => editor,
                  _ViewMode.view => preview,
                  _ViewMode.split when constraints.maxWidth < 720 => Column(
                    children: [
                      Expanded(child: editor),
                      const Divider(height: 1),
                      const Expanded(child: preview),
                    ],
                  ),
                  _ViewMode.split => Row(
                    children: [
                      Expanded(child: editor),
                      const VerticalDivider(width: 1),
                      const Expanded(child: preview),
                    ],
                  ),
                },
              ),
            ],
          );
        },
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusBar(status: room.status, peers: room.awareness.peers),
          const AppFooter(),
        ],
      ),
    );
  }
}
