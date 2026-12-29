// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:rich_i18n/rich_i18n.dart';
import 'package:url_launcher/url_launcher.dart';

/// A text with the tags of `rich_i18n`: bold, italic, underline and links.
///
/// Colors and sizes of the markup are left to the theme. A [text] that is not
/// a valid markup is shown as it is.
class RichI18nText extends StatefulWidget {
  /// Shows [text], in [style].
  const RichI18nText(this.text, {this.style, super.key});

  /// The marked-up text.
  final String text;

  /// The style of the words outside any tag.
  final TextStyle? style;

  @override
  State<RichI18nText> createState() => _RichI18nTextState();
}

class _RichI18nTextState extends State<RichI18nText> {
  List<(RichTextItem, TapGestureRecognizer?)> _parts = const [];

  @override
  void initState() {
    super.initState();
    _parse();
  }

  @override
  void didUpdateWidget(RichI18nText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _disposeRecognizers();
      _parse();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _parse() {
    final items =
        tryGetRichTextSync(widget.text) ?? [RichTextItem(text: widget.text)];
    _parts = [for (final item in items) (item, _recognizerOf(item.link))];
  }

  TapGestureRecognizer? _recognizerOf(String? link) => link == null
      ? null
      : (TapGestureRecognizer()
          ..onTap = () => unawaited(
            launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication),
          ));

  void _disposeRecognizers() {
    for (final (_, recognizer) in _parts) {
      recognizer?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final linkColor = Theme.of(context).colorScheme.primary;
    return Text.rich(
      TextSpan(
        children: [
          for (final (item, recognizer) in _parts)
            TextSpan(
              text: item.text,
              recognizer: recognizer,
              style: TextStyle(
                color: recognizer == null ? null : linkColor,
                fontWeight: item.bold ? FontWeight.bold : null,
                fontStyle: item.fontStyle == kItalicFontStyle
                    ? FontStyle.italic
                    : null,
                decoration: item.textDecoration == kUnderlineTextDecoration
                    ? TextDecoration.underline
                    : null,
              ),
            ),
        ],
      ),
      style: widget.style,
    );
  }
}
