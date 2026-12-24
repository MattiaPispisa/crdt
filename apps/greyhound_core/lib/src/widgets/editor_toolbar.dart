// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:flutter/material.dart';

import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/widgets/markdown_shortcuts.dart';

/// A horizontally scrollable row of editor buttons.
///
/// Pure iteration over [kMarkdownShortcuts]: each button asks its shortcut
/// whether it can run, and on tap tells it to, then hands focus back to the
/// editor so typing can continue. Undo and redo are entries of that list like
/// any other — the toolbar does not know that they write to the document while
/// the rest rewrite the field.
///
/// It rebuilds on [CRDTUndoManager.changes], which is what greys undo and redo
/// out when their stack runs empty.
class EditorToolbar extends StatefulWidget {
  /// Create an editor toolbar.
  const EditorToolbar({
    required this.controller,
    required this.focusNode,
    required this.undo,
    this.enabled = true,
    super.key,
  });

  /// The editor's text controller (owned by the CRDT text binding).
  final TextEditingController controller;

  /// The editor field's focus node, re-focused after a button tap.
  final FocusNode focusNode;

  /// The room's undo history.
  final CRDTUndoManager undo;

  /// Whether the buttons can run; `false` greys all of them out.
  final bool enabled;

  @override
  State<EditorToolbar> createState() => _EditorToolbarState();
}

class _EditorToolbarState extends State<EditorToolbar> {
  StreamSubscription<void>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(EditorToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Otherwise the buttons would keep greying in and out with the history the
    // toolbar no longer acts on.
    if (!identical(oldWidget.undo, widget.undo)) {
      unawaited(_subscription?.cancel());
      _subscribe();
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  void _subscribe() {
    _subscription = widget.undo.changes.listen((_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  void _run(MarkdownShortcut shortcut, EditorShortcutTarget target) {
    shortcut.run(target);
    widget.focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final target = (controller: widget.controller, undo: widget.undo);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final shortcut in kMarkdownShortcuts)
            IconButton(
              icon: Icon(shortcut.icon),
              tooltip: shortcut.tooltipFor(context.l10n, platform),
              iconSize: 20,
              onPressed: widget.enabled && shortcut.isEnabled(target)
                  ? () => _run(shortcut, target)
                  : null,
            ),
        ],
      ),
    );
  }
}
