// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';

/// Asks for the password of a room, in clear. It gives only one that
/// `RoomAccess.parsePassword` accepts.
class PasswordForm extends StatefulWidget {
  /// Creates the form, starting from [initial].
  const PasswordForm({
    required this.submitLabel,
    required this.onSubmit,
    this.initial = '',
    this.note,
    this.onCancel,
    super.key,
  });

  /// The text of the button calling [onSubmit].
  final String submitLabel;

  /// Called with the password.
  final ValueChanged<String> onSubmit;

  /// The password proposed.
  final String initial;

  /// A text above the field.
  final String? note;

  /// Called to give up; no button when `null`.
  final VoidCallback? onCancel;

  @override
  State<PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends State<PasswordForm> {
  _PasswordFormState()
    : _access = getIt<GreyhoundConfig>().access!,
      _controller = TextEditingController();

  final RoomAccess _access;
  final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initial;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.note case final note?) ...[
          Text(note),
          const SizedBox(height: 16),
        ],
        TextField(
          controller: _controller,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (typed) {
            final password = _access.parsePassword(typed);
            if (password != null) {
              widget.onSubmit(password);
            }
          },
          decoration: InputDecoration(
            labelText: l10n.password,
            helperText: l10n.passwordMinLength(_access.minPasswordLength),
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 8,
          children: [
            if (widget.onCancel != null)
              TextButton(onPressed: widget.onCancel, child: Text(l10n.cancel)),
            ValueListenableBuilder(
              valueListenable: _controller,
              builder: (context, value, _) {
                final password = _access.parsePassword(value.text);
                return FilledButton(
                  onPressed: password == null
                      ? null
                      : () => widget.onSubmit(password),
                  child: Text(widget.submitLabel),
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

/// Shows a [PasswordForm] in a dialog; `null` when it is cancelled.
Future<String?> showPasswordDialog(
  BuildContext context, {
  required String title,
  required String submitLabel,
  String initial = '',
  String? note,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: SizedBox(
        width: 360,
        child: PasswordForm(
          initial: initial,
          note: note,
          submitLabel: submitLabel,
          onSubmit: (password) => Navigator.of(context).pop(password),
          onCancel: () => Navigator.of(context).pop(),
        ),
      ),
    ),
  );
}

/// Asks which password to use: the one saved for a room, or the different one
/// of an invite.
class OtherPasswordDialog extends StatelessWidget {
  /// Creates the question.
  const OtherPasswordDialog({required this.onAnswer, super.key});

  /// Called with whether to use the password of the invite.
  final void Function({required bool useNew}) onAnswer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.otherPasswordTitle),
      content: Text(l10n.otherPasswordNote),
      actions: [
        TextButton(
          onPressed: () => onAnswer(useNew: false),
          child: Text(l10n.keepSavedPassword),
        ),
        TextButton(
          onPressed: () => onAnswer(useNew: true),
          child: Text(l10n.useInvitePassword),
        ),
      ],
    );
  }
}
