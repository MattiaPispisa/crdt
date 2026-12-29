// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:en_logger/en_logger.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:greyhound_core/src/routing/app_routes.dart';
import 'package:greyhound_core/src/screens/about_screen.dart';
import 'package:greyhound_core/src/screens/changelog_screen.dart';
import 'package:greyhound_core/src/screens/editor_screen.dart';
import 'package:greyhound_core/src/screens/history_screen.dart';
import 'package:greyhound_core/src/screens/home_screen.dart';
import 'package:greyhound_core/src/screens/rooms_screen.dart';
import 'package:greyhound_core/src/screens/settings_screen.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';
import 'package:greyhound_core/src/widgets/room_shell.dart';

/// The router of the app that [config] describes, starting at
/// [initialLocation].
///
/// Every page sits above Home, so a shared link still has a way back. A room
/// link goes through [parseRoomId]: `/room/AbC123` becomes `/room/abc123`,
/// and an id that names no room leads Home. So does any unknown path. A link
/// to a room under deletion, see [RoomsCubit], leads to `/rooms`. The old
/// `/changelog` link leads to `/settings/changelog`. `/about` is the page on
/// what the app is.
///
/// A link opened by the system is a full address, with a host. It leads to the
/// location after its `#`, or Home without one.
///
/// In an app whose rooms have a password, an invite gives it to
/// [OfferedPasswordCubit] and its address is replaced by the one of the room.
///
/// Every location change, redirect and unknown path is logged under
/// [LogScope.router], without what can hold a password.
///
/// A room is a shell: [roomShell] opens the room and keeps it open while
/// its pages, the editor and the history, replace each other inside it.
/// [roomBuilder] and [historyBuilder] build those two pages. Tests replace all
/// three, because opening a room needs a connection.
GoRouter createAppRouter({
  required GreyhoundConfig config,
  String initialLocation = '/',
  Widget Function(String roomId, Widget child) roomShell = _roomShell,
  Widget Function(String roomId) roomBuilder = _editorScreen,
  Widget Function(String roomId) historyBuilder = _historyScreen,
}) {
  final logger = loggerFor(LogScope.router);
  final router = GoRouter(
    initialLocation: initialLocation,
    redirect: _redirectSystemLink,
    onException: (_, state, router) {
      logger.warning(
        'Unknown location ${_loggable('${state.uri}')}, going home',
      );
      router.goNamed(AppRoute.home);
    },
    routes: [
      GoRoute(
        path: '/',
        name: AppRoute.home,
        builder: (_, _) => const HomeScreen(),
        routes: [
          GoRoute(
            path: 'about',
            name: AppRoute.about,
            builder: (_, _) => const AboutScreen(),
          ),
          GoRoute(
            path: 'rooms',
            name: AppRoute.rooms,
            builder: (_, _) => const RoomsScreen(),
          ),
          ShellRoute(
            builder: (_, state, child) => roomShell(
              state.pathParameters[AppRoute.roomIdParameter]!,
              child,
            ),
            routes: [
              GoRoute(
                path: 'room/:${AppRoute.roomIdParameter}',
                name: AppRoute.room,
                redirect: (context, state) => _redirectRoom(
                  context,
                  state,
                  access: config.access,
                  logger: logger,
                ),
                builder: (_, state) => roomBuilder(
                  state.pathParameters[AppRoute.roomIdParameter]!,
                ),
                routes: [
                  GoRoute(
                    path: 'history',
                    name: AppRoute.history,
                    builder: (_, state) => historyBuilder(
                      state.pathParameters[AppRoute.roomIdParameter]!,
                    ),
                  ),
                  // Settings again, under the room: reached from a room, it
                  // leaves the room open.
                  _settingsRoute(
                    settings: AppRoute.roomSettings,
                    changelog: AppRoute.roomChangelog,
                  ),
                ],
              ),
            ],
          ),
          _settingsRoute(
            settings: AppRoute.settings,
            changelog: AppRoute.changelog,
          ),
        ],
      ),
      GoRoute(
        path: '/changelog',
        redirect: (_, state) => state.namedLocation(AppRoute.changelog),
      ),
    ],
  );
  router.routeInformationProvider.addListener(
    () => logger.info(
      'Location ${_loggable('${router.routeInformationProvider.value.uri}')}',
    ),
  );
  return router;
}

/// Settings and the changelog under it, named [settings] and [changelog].
GoRoute _settingsRoute({required String settings, required String changelog}) {
  return GoRoute(
    path: 'settings',
    name: settings,
    builder: (_, _) => const SettingsScreen(),
    routes: [
      GoRoute(
        path: 'changelog',
        name: changelog,
        builder: (_, _) => const ChangelogScreen(),
      ),
    ],
  );
}

Widget _roomShell(String roomId, Widget child) =>
    RoomShell(roomId: roomId, child: child);

Widget _editorScreen(String roomId) => EditorScreen(roomId: roomId);

Widget _historyScreen(String roomId) => const HistoryScreen();

String? _redirectSystemLink(BuildContext context, GoRouterState state) {
  final uri = state.uri;
  if (uri.host.isEmpty) {
    return null;
  }
  return uri.fragment.isEmpty ? '/' : uri.fragment;
}

String? _redirectRoom(
  BuildContext context,
  GoRouterState state, {
  required RoomAccess? access,
  required EnLogger logger,
}) {
  final raw = state.pathParameters[AppRoute.roomIdParameter]!;
  final roomId = parseRoomId(raw);
  if (roomId == null) {
    logger.warning('Invalid room id "${_loggable(raw)}", going home');
    return state.namedLocation(AppRoute.home);
  }
  if (context.read<RoomsCubit>().state.deletionOf(roomId).isPending) {
    logger.warning('Room $roomId is being deleted, going to the rooms');
    return state.namedLocation(AppRoute.rooms);
  }

  final password = access?.readInvite(state.uri)?.password;
  if (password != null) {
    context.read<OfferedPasswordCubit>().offer(roomId, password);
  }
  // The address must not keep the password. A redirect replaces the entry the
  // browser added for it.
  final dropsQuery = access != null && state.uri.hasQuery;
  if (roomId == raw && !dropsQuery) {
    return null;
  }
  if (roomId != raw) {
    logger.info('Room id "$raw" normalized to "$roomId"');
  }
  // Only the id changes, so a history link stays a history link.
  final path = state.uri.path.replaceFirst('/room/$raw', '/room/$roomId');
  return dropsQuery ? path : state.uri.replace(path: path).toString();
}

/// [address] cut where a password can start: an invite carries one after the
/// path, and a broken invite can have it encoded in the path.
String _loggable(String address) => address.split(RegExp('[?#%&=]')).first;
