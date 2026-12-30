// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:greyhound_core/l10n/gen/app_l10n.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/routing/app_router.dart';
import 'package:greyhound_core/src/screens/editor_screen.dart';
import 'package:greyhound_core/src/screens/history_screen.dart';
import 'package:greyhound_core/src/services/error_reports/device_storage_io.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_store.dart';
import 'package:greyhound_core/src/widgets/room_shell.dart';

import 'memory_storage.dart';

/// Pumps the app router at [initialLocation], over settings restored from
/// [stored], and returns it. The rooms are [rooms], or a cubit that restores
/// [opened] as the recent ones, the first opened last.
///
/// The room pages are stubs that show their room id: opening a room needs a
/// relay that a test must not reach. [roomBuilder] and [historyBuilder]
/// replace those stubs. The shell around them shows nothing of its own unless
/// [roomShell] says otherwise.
///
/// [consent] is the stored choice about the error reports, for a
/// configuration that can send them.
Future<GoRouter> pumpRouterApp(
  WidgetTester tester, {
  String initialLocation = '/',
  Map<String, dynamic>? stored,
  List<String> opened = const [],
  RoomsCubit? rooms,
  Widget Function(String roomId, Widget child)? roomShell,
  Widget Function(String roomId)? roomBuilder,
  Widget Function(String roomId)? historyBuilder,
  ErrorReportConsent? consent,
}) async {
  final config = getIt<GreyhoundConfig>();
  final storage = MemoryStorage({
    config.settingsKey: ?stored,
    '${config.settingsKey}.rooms': recentRoomsJson(opened),
    '${config.settingsKey}.errorReportsConsent': ?consent?.name,
  });
  final router = createAppRouter(
    config: config,
    initialLocation: initialLocation,
    roomShell: roomShell ?? (roomId, child) => child,
    roomBuilder:
        roomBuilder ?? (roomId) => Scaffold(body: Text('room $roomId')),
    historyBuilder:
        historyBuilder ?? (roomId) => Scaffold(body: Text('history $roomId')),
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) => rooms ?? RoomsCubit(config: config, storage: storage),
        ),
        BlocProvider(
          create: (_) => UserSettingsCubit(config: config, storage: storage),
        ),
        BlocProvider(create: (_) => OfferedPasswordCubit()),
        if (config.errorReportSink != null)
          BlocProvider(
            create: (_) => ErrorReportConsentCubit(
              store: ErrorReportStore(
                settingsKey: config.settingsKey,
                storage: PlatformDeviceStorage(storage: storage),
              ),
              onRefused: () async {},
            ),
          ),
      ],
      child: MaterialApp.router(
        locale: const Locale('en'),
        localizationsDelegates: AppL10n.localizationsDelegates,
        supportedLocales: AppL10n.supportedLocales,
        routerConfig: router,
      ),
    ),
  );
  // One frame, not `pumpAndSettle`: the changelog shows a spinner until its
  // asset loads, and that load may still be pending under the fake clock.
  await tester.pump();
  return router;
}

/// What [RoomsCubit] stores for the rooms named [ids], the first opened last.
Map<String, dynamic> recentRoomsJson(List<String> ids) => {
  'recentRooms': <Object>[
    for (final (index, id) in ids.indexed)
      {'roomId': id, 'openedAt': 1000000 - index},
  ],
};

/// Pumps the app router with the real pages of a room.
Future<GoRouter> pumpRealRoom(
  WidgetTester tester, {
  String initialLocation = '/room/abc123',
}) => pumpRouterApp(
  tester,
  initialLocation: initialLocation,
  roomShell: (roomId, child) => RoomShell(roomId: roomId, child: child),
  roomBuilder: (roomId) => EditorScreen(roomId: roomId),
  historyBuilder: (_) => const HistoryScreen(),
);

/// The location [router] shows now.
String locationOf(GoRouter router) => router.state.uri.toString();

/// The location [router] reports to the platform, the one a browser shows in
/// its address bar.
///
/// It differs from [locationOf] after a `push`, which the address bar ignores.
String reportedLocationOf(GoRouter router) => router.routeInformationParser
    .restoreRouteInformation(router.routerDelegate.currentConfiguration)!
    .uri
    .toString();

/// A context below [router], to navigate with.
BuildContext contextOf(GoRouter router) =>
    router.routerDelegate.navigatorKey.currentContext!;
