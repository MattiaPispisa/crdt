// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:dartz/dartz.dart' show Option;
import 'package:en_logger/en_logger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:greyhound_core/src/services/error_reports/error_codes.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';
import 'package:greyhound_core/src/services/room/room_session.dart';
import 'package:greyhound_core/src/widgets/dismiss_keyboard.dart';
import 'package:greyhound_core/src/widgets/password_form.dart';

/// Finds the key of a room before anything connects, and asks for the password
/// when there is none.
///
/// A password from [OfferedPasswordCubit] comes first. When another one is
/// saved, it asks which to use, and the room replaces the saved one once it is
/// in.
class RoomGate extends StatefulWidget {
  /// Creates the gate of the room named [roomId].
  const RoomGate({
    required this.roomId,
    required this.access,
    required this.loading,
    required this.builder,
    super.key,
  });

  /// The room to enter.
  final String roomId;

  /// Where the keys come from.
  final RoomAccess access;

  /// What to show while a key is read or created.
  final WidgetBuilder loading;

  /// Builds the room opened with `key`.
  final Widget Function(BuildContext context, RoomKey key) builder;

  @override
  State<RoomGate> createState() => _RoomGateState();
}

enum _Step { loading, askPassword, askWhich, open }

class _RoomGateState extends State<RoomGate> {
  _RoomGateState() : _logger = loggerFor(LogScope.room);

  final EnLogger _logger;
  _Step _step = _Step.loading;
  RoomKey? _saved;
  late RoomKey _key;
  String? _offer;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  void _onOffer() {
    // An open room takes the offers itself: see `OfferedPasswordListener`.
    if (_step == _Step.askPassword || _step == _Step.askWhich) {
      _choose();
    }
  }

  Future<void> _start() async {
    try {
      _saved = await widget.access.savedKey(widget.roomId);
    } catch (error, stackTrace) {
      _logger.error(
        'Cannot read the key of room ${widget.roomId}',
        error: error,
        stackTrace: stackTrace,
        tags: const {'code': ErrorCodes.roomKeyRead},
      );
    }
    _choose();
  }

  void _choose() {
    if (!mounted) {
      return;
    }
    final saved = _saved;
    final offer = _offer =
        context.read<OfferedPasswordCubit>().take(widget.roomId) ?? _offer;
    if (saved != null && (offer == null || offer == saved.password)) {
      _enter(saved);
    } else if (offer == null) {
      setState(() => _step = _Step.askPassword);
    } else if (saved == null) {
      unawaited(_enterWith(offer));
    } else {
      setState(() => _step = _Step.askWhich);
    }
  }

  void _enter(RoomKey key) => setState(() {
    _key = key;
    _step = _Step.open;
  });

  Future<void> _enterWith(String password) async {
    setState(() => _step = _Step.loading);
    final access = widget.access;
    final roomId = widget.roomId;
    final RoomKey key;
    try {
      key = await access.createKey(roomId, password);
    } catch (error, stackTrace) {
      _logger.error(
        'Cannot create the key of room $roomId',
        error: error,
        stackTrace: stackTrace,
        tags: const {'code': ErrorCodes.roomKeyCreate},
      );
      if (mounted) {
        setState(() => _step = _Step.askPassword);
      }
      return;
    }
    if (!mounted) {
      return;
    }

    if (_saved == null) {
      try {
        await access.saveKey(roomId, key);
      } catch (error, stackTrace) {
        _logger.error(
          'Cannot save the key of room $roomId',
          error: error,
          stackTrace: stackTrace,
          tags: const {'code': ErrorCodes.roomKeySave},
        );
      }
      if (!mounted) {
        return;
      }
    }
    _enter(key);
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<OfferedPasswordCubit, Option<RoomInvite>>(
      listenWhen: (_, offer) => offer.any((it) => it.roomId == widget.roomId),
      listener: (_, _) => _onOffer(),
      child: switch (_step) {
        _Step.loading => widget.loading(context),
        _Step.open => widget.builder(context, _key),
        _Step.askPassword => _PasswordPage(
          roomId: widget.roomId,
          onPassword: (password) => unawaited(_enterWith(password)),
        ),
        _Step.askWhich => Scaffold(
          appBar: AppBar(title: Text(context.l10n.roomTitle(widget.roomId))),
          body: OtherPasswordDialog(
            onAnswer: ({required useNew}) =>
                useNew ? unawaited(_enterWith(_offer!)) : _enter(_saved!),
          ),
        ),
      },
    );
  }
}

class _PasswordPage extends StatelessWidget {
  const _PasswordPage({required this.roomId, required this.onPassword});

  final String roomId;
  final ValueChanged<String> onPassword;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return DismissKeyboard(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.roomTitle(roomId))),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      l10n.enterPasswordTitle,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    PasswordForm(
                      note: l10n.enterPasswordNote,
                      submitLabel: l10n.join,
                      onSubmit: onPassword,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Takes the passwords offered to a room while it is open: an invite opened in
/// its own tab.
class OfferedPasswordListener extends StatefulWidget {
  /// Listens for [room], around its pages.
  const OfferedPasswordListener({
    required this.room,
    required this.child,
    super.key,
  });

  /// The open room.
  final RoomSession room;

  /// The pages of the room.
  final Widget child;

  @override
  State<OfferedPasswordListener> createState() =>
      _OfferedPasswordListenerState();
}

class _OfferedPasswordListenerState extends State<OfferedPasswordListener> {
  @override
  void initState() {
    super.initState();
    // One may have come while the room was opening.
    _onOffer();
  }

  void _onOffer() {
    final offer = context.read<OfferedPasswordCubit>().take(widget.room.roomId);
    if (offer != null) {
      // Not in `initState`: it can open a dialog.
      scheduleMicrotask(() => _answer(offer));
    }
  }

  Future<void> _answer(String offer) async {
    if (!mounted) {
      return;
    }
    // Read now: the room may reopen below the dialog, and end this state.
    final room = widget.room;
    if (offer == room.key?.password) {
      if (room.refusal.value == RoomRefusalReason.password) {
        await room.reopen();
      }
      return;
    }

    final useNew = await showDialog<bool>(
      context: context,
      builder: (context) => OtherPasswordDialog(
        onAnswer: ({required useNew}) => Navigator.of(context).pop(useNew),
      ),
    );
    if (useNew ?? false) {
      await room.reopen(password: offer);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<OfferedPasswordCubit, Option<RoomInvite>>(
        listenWhen: (_, offer) =>
            offer.any((it) => it.roomId == widget.room.roomId),
        listener: (_, _) => _onOffer(),
        child: widget.child,
      );
}
