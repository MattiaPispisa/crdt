// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_flutter/crdt_lf_flutter.dart';
import 'package:flutter/material.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/l10n/placeholder_markdown.dart';
import 'package:greyhound_core/src/widgets/app_markdown.dart';

/// How long typing has to pause before the preview re-renders.
///
/// Short enough to feel live, long enough that a burst of keystrokes costs one
/// render instead of one per key.
const Duration kPreviewDebounce = Duration(milliseconds: 150);

/// Rendered markdown preview.
///
/// When the document is still empty the welcome text of the current locale
/// ([placeholderMarkdown]) is rendered instead — purely visual, never written
/// into the shared document — unless [UserSettingsState.showPlaceholder] is
/// off, which leaves the pane blank.
///
/// Reading the text out of the handler and parsing it are both O(document), so
/// doing them per keystroke drops frames on a long document. This pane
/// therefore listens to the cheap per-handler revision and only reads and
/// renders once typing pauses for [kPreviewDebounce].
///
/// It draws the document in scope, so inside a `CrdtHistoryScope` it draws the
/// document at the history cursor.
class PreviewPane extends StatelessWidget {
  /// Creates a preview bound to the [kHandlerId] handler of the document in
  /// scope.
  ///
  /// With [usePlaceholder] off an empty document stays blank, whatever the
  /// settings say.
  const PreviewPane({this.usePlaceholder = true, super.key});

  /// Whether an empty document shows the welcome text.
  final bool usePlaceholder;

  @override
  Widget build(BuildContext context) {
    return CrdtHandlerBuilder<CRDTFugueTextHandler>(
      id: kHandlerId,
      builder: (context, handler) => _DebouncedMarkdown(
        // `revisionForHandler` does not subscribe. The rebuild already comes
        // from `CrdtHandlerBuilder`; the revision only separates a real edit
        // from an ancestor rebuild.
        revision: handler.doc.revisionForHandler(kHandlerId),
        readText: () => handler.value,
        usePlaceholder: usePlaceholder,
      ),
    );
  }
}

/// Renders the markdown returned by [readText], refreshed at most once per
/// [kPreviewDebounce] and only when [revision] moves.
class _DebouncedMarkdown extends StatefulWidget {
  const _DebouncedMarkdown({
    required this.revision,
    required this.readText,
    required this.usePlaceholder,
  });

  /// The handler revision the current [readText] belongs to.
  final int revision;

  /// Reads the current document text. Called on the trailing edge only.
  final String Function() readText;

  /// Whether an empty document shows the welcome text.
  final bool usePlaceholder;

  @override
  State<_DebouncedMarkdown> createState() => _DebouncedMarkdownState();
}

class _DebouncedMarkdownState extends State<_DebouncedMarkdown> {
  _DebouncedMarkdownState() : _config = getIt();

  final GreyhoundConfig _config;
  late String _text;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // The first frame shows the document at once; only later edits wait.
    _text = widget.readText();
  }

  @override
  void didUpdateWidget(_DebouncedMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision == oldWidget.revision) {
      return;
    }
    _timer?.cancel();
    _timer = Timer(kPreviewDebounce, () {
      // Read now rather than when the timer was armed: `widget` is the latest
      // one, so this picks up every edit made during the pause.
      setState(() => _text = widget.readText());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showPlaceholder = context.select<UserSettingsCubit, bool>(
      (settings) => settings.state.showPlaceholder,
    );
    if (_text.isEmpty && !(widget.usePlaceholder && showPlaceholder)) {
      return const SizedBox.shrink();
    }
    return AppMarkdown(
      data: _text.isEmpty
          ? placeholderMarkdown(context.locale, config: _config)
          : _text,
    );
  }
}
