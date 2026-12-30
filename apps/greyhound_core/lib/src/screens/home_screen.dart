// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/routing/app_navigation.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';
import 'package:greyhound_core/src/widgets/app_footer.dart';
import 'package:greyhound_core/src/widgets/dismiss_keyboard.dart';
import 'package:greyhound_core/src/widgets/error_report_consent.dart';
import 'package:greyhound_core/src/widgets/password_form.dart';
import 'package:greyhound_core/src/widgets/recent_rooms.dart';
import 'package:greyhound_core/src/widgets/user_color_picker.dart';

const _logoWidth = 300.0;

/// Landing page: pick a display name and color, then create a new room, join
/// an existing one by id or by invite, or go back into a recently opened one.
/// It leads to the list of all the rooms when there are more, and to the page
/// on what the app is.
///
/// Name and color are kept in [UserSettingsCubit], so they come back on the
/// next visit and the editor reads them straight from there.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  _HomeScreenState() : _config = getIt();

  final GreyhoundConfig _config;
  late final TextEditingController _nameController;
  final _roomController = TextEditingController();

  /// Whether the visitor arrived without a stored name — the one case where
  /// the page takes the focus. Read once, so it cannot move under the user
  /// while they type.
  late final bool _nameWasEmpty;

  @override
  void initState() {
    super.initState();
    // Hydration is synchronous, so the stored name is already there.
    final settings = context.read<UserSettingsCubit>().state;
    _nameController = TextEditingController(text: settings.name);
    _nameWasEmpty = settings.name.trim().isEmpty;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _roomController.dispose();
    super.dispose();
  }

  void _openRoom(String roomId) {
    context.goRoom(roomId);
  }

  /// Enter, from either field: into the room whose id is typed, or into a
  /// brand new one when there is no usable id to join.
  ///
  /// Never a dead key — with the form half filled, creating is the only thing
  /// left to mean.
  void _submit() {
    final target = _readTarget(_roomController.text, _config.access);
    if (target != null) {
      _enter(target);
    } else if (!_isBadInvite(_roomController.text, _config.access)) {
      unawaited(_create());
    }
  }

  void _enter(RoomInvite target) {
    if (target.password case final password?) {
      context.read<OfferedPasswordCubit>().offer(target.roomId, password);
    }
    _openRoom(target.roomId);
  }

  Future<void> _create() async {
    final access = _config.access;
    if (access == null) {
      _openRoom(generateRoomId());
      return;
    }
    final l10n = context.l10n;
    final password = await showPasswordDialog(
      context,
      title: l10n.createRoom,
      submitLabel: l10n.create,
      initial: access.proposePassword(),
      note: l10n.passwordNote,
    );
    if (password != null && mounted) {
      _enter(RoomInvite(roomId: generateRoomId(), password: password));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DismissKeyboard(
      child: Scaffold(
        bottomNavigationBar: const AppFooter(),
        // Scroll on short viewports (mobile landscape / small phones) so the
        // content is never clipped; still vertically centered when there is
        // room (minHeight = viewport keeps the Center meaningful).
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Image.asset(_config.logoAsset, height: _logoWidth),
                          const SizedBox(height: 16),
                          Text(
                            _config.appName,
                            style: Theme.of(context).textTheme.headlineMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Center(
                            child: TextButton(
                              onPressed: context.goAbout,
                              child: Text(
                                context.l10n.aboutApp(_config.appName),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          if (_config.errorReportHandler != null)
                            ErrorReportConsentCard(
                              privacyUrl: _config.privacyUrl,
                            ),
                          TextField(
                            controller: _nameController,
                            // The only field the page focuses on its own, and
                            // only while it is still empty.
                            autofocus: _nameWasEmpty,
                            onChanged: context
                                .read<UserSettingsCubit>()
                                .setName,
                            textInputAction: TextInputAction.go,
                            onSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              labelText: context.l10n.yourName,
                              border: const OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const UserColorPicker(),
                          const SizedBox(height: 24),
                          // Rebuilds on every keystroke in the room field:
                          // which of the two actions is the filled one depends
                          // on it.
                          ListenableBuilder(
                            listenable: _roomController,
                            builder: (context, _) => _RoomActions(
                              controller: _roomController,
                              access: _config.access,
                              onCreate: () => unawaited(_create()),
                              onSubmit: _submit,
                            ),
                          ),
                          // Its own top spacing, so an empty list leaves the
                          // page exactly as it was.
                          RecentRooms(
                            onOpen: _openRoom,
                            onSeeAll: context.goRooms,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The room [text] names, by its id or, where rooms have a password, by an
/// invite.
RoomInvite? _readTarget(String text, RoomAccess? access) {
  final roomId = parseRoomId(text);
  if (roomId != null) {
    return RoomInvite(roomId: roomId);
  }
  final address = Uri.tryParse(text.trim());
  return address == null ? null : access?.readInvite(address);
}

/// Whether [text] is an address that leads to no room.
bool _isBadInvite(String text, RoomAccess? access) =>
    access != null && text.contains('/') && _readTarget(text, access) == null;

/// The two ways into a room, with the emphasis on the one the user is heading
/// for: filled *Create* until the field holds an id worth joining, filled
/// *Join* — and a merely outlined *Create* — from that point on.
class _RoomActions extends StatelessWidget {
  const _RoomActions({
    required this.controller,
    required this.access,
    required this.onCreate,
    required this.onSubmit,
  });

  final TextEditingController controller;

  /// The password of the rooms; `null` where they have none.
  final RoomAccess? access;
  final VoidCallback onCreate;

  /// Join what is typed, or create a room when it names none.
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    // The typed id, once it is one — half-typed input reads as "no id yet",
    // which is what keeps Create the highlighted action.
    final joining = _readTarget(controller.text, access) != null;
    const createIcon = Icon(Icons.add);
    final createLabel = Text(context.l10n.createRoom);
    final joinLabel = Text(context.l10n.join);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (joining)
          OutlinedButton.icon(
            onPressed: onCreate,
            icon: createIcon,
            label: createLabel,
          )
        else
          FilledButton.icon(
            onPressed: onCreate,
            icon: createIcon,
            label: createLabel,
          ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => onSubmit(),
                decoration: InputDecoration(
                  labelText: access == null
                      ? context.l10n.roomId
                      : context.l10n.roomIdOrInvite,
                  errorText: _isBadInvite(controller.text, access)
                      ? context.l10n.inviteInvalid
                      : null,
                  errorMaxLines: 2,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 12),
            if (joining)
              FilledButton(onPressed: onSubmit, child: joinLabel)
            else
              // Disabled rather than a no-op: with no room to join, the only
              // live action left is the filled one above.
              OutlinedButton(onPressed: null, child: joinLabel),
          ],
        ),
      ],
    );
  }
}
