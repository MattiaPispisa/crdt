// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/screens/changelog_screen.dart';
import 'package:greyhound_core/src/screens/home_screen.dart';

import 'helpers/fake_access.dart';
import 'helpers/fake_rooms.dart';
import 'helpers/memory_storage.dart';
import 'helpers/router_app.dart';

void main() {
  group('createAppRouter', () {
    testWidgets('opens a room link with Home underneath', (tester) async {
      final router = await pumpRouterApp(
        tester,
        initialLocation: '/room/abc123',
      );

      expect(locationOf(router), '/room/abc123');
      expect(find.text('room abc123'), findsOneWidget);
      expect(router.canPop(), isTrue);
    });

    testWidgets('normalizes a hand-edited room id', (tester) async {
      final router = await pumpRouterApp(
        tester,
        initialLocation: '/room/AbC123',
      );

      expect(locationOf(router), '/room/abc123');
    });

    testWidgets('opens a history link over its room', (tester) async {
      final router = await pumpRouterApp(
        tester,
        initialLocation: '/room/abc123/history',
      );

      expect(locationOf(router), '/room/abc123/history');
      expect(find.text('history abc123'), findsOneWidget);

      router.pop();
      await tester.pumpAndSettle();
      expect(locationOf(router), '/room/abc123');
    });

    testWidgets('normalizes the room id of a history link', (tester) async {
      final router = await pumpRouterApp(
        tester,
        initialLocation: '/room/AbC123/history',
      );

      expect(locationOf(router), '/room/abc123/history');
    });

    testWidgets('sends a link that names no room to Home', (tester) async {
      for (final location in ['/room/ab', '/room/a%20b', '/room/room!']) {
        final router = await pumpRouterApp(tester, initialLocation: location);

        expect(locationOf(router), '/', reason: location);
        expect(find.byType(HomeScreen), findsOneWidget, reason: location);
      }
    });

    testWidgets('sends an unknown path to Home', (tester) async {
      final router = await pumpRouterApp(tester, initialLocation: '/nope');

      expect(locationOf(router), '/');
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('sends a link to a room under deletion to the list', (
      tester,
    ) async {
      final storage = await useFakeRooms(['abc123']);
      final deleting = storage.block('abc123');
      final rooms = RoomsCubit(config: getIt(), storage: MemoryStorage());
      await rooms.loadStored();
      final deleted = rooms.delete('abc123');

      for (final location in [
        '/room/abc123',
        '/room/AbC123',
        '/room/abc123/history',
      ]) {
        final router = await pumpRouterApp(
          tester,
          initialLocation: location,
          rooms: rooms,
        );
        await tester.pumpAndSettle();

        expect(locationOf(router), '/rooms', reason: location);
        expect(find.text('room abc123'), findsNothing, reason: location);
      }

      deleting.complete();
      await deleted;
    });

    testWidgets('keeps the old changelog link working', (tester) async {
      final router = await pumpRouterApp(tester, initialLocation: '/changelog');

      expect(locationOf(router), '/settings/changelog');
      expect(find.byType(ChangelogScreen), findsOneWidget);
    });

    testWidgets('gives a back arrow to every page above another page', (
      tester,
    ) async {
      for (final location in [
        '/rooms',
        '/about',
        '/settings',
        '/settings/changelog',
        '/room/abc123/history',
        '/room/abc123/settings',
        '/room/abc123/settings/changelog',
      ]) {
        await pumpRouterApp(
          tester,
          initialLocation: location,
          historyBuilder: (_) => Scaffold(appBar: AppBar()),
        );

        expect(find.byType(BackButton), findsOneWidget, reason: location);
      }
    });

    testWidgets('gives no back arrow to the first page of the room shell', (
      tester,
    ) async {
      await pumpRouterApp(
        tester,
        initialLocation: '/room/abc123',
        roomBuilder: (_) => Scaffold(appBar: AppBar()),
      );

      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('gives a back arrow to a page of the room shell itself', (
      tester,
    ) async {
      await pumpRouterApp(
        tester,
        initialLocation: '/room/abc123',
        roomShell: (_, _) => Scaffold(appBar: AppBar()),
      );

      expect(find.byType(BackButton), findsOneWidget);
    });
  });

  group('an invite', () {
    testWidgets('gives its password to the room, and leaves the address', (
      tester,
    ) async {
      for (final (location, clean) in [
        ('/room/abc123?key=secret%2Dword', '/room/abc123'),
        ('/room/AbC123?key=secret-word', '/room/abc123'),
        ('/room/AbC123/history?key=secret-word', '/room/abc123/history'),
        ('/room/abc123?key=short', '/room/abc123'),
      ]) {
        await useAccess(FakeAccess());
        final logs = await recordLogs();
        final router = await pumpRouterApp(tester, initialLocation: location);

        expect(locationOf(router), clean, reason: location);
        expect(
          contextOf(router).read<OfferedPasswordCubit>().take('abc123'),
          location.contains('short') ? isNull : 'secret-word',
          reason: location,
        );
        await tester.runAsync(pumpEventQueue);
        expect(logs.join(), isNot(contains('secret')), reason: location);
      }
    });

    for (final location in [
      '/nope?key=secret-word',
      '/nope%3Fkey=secret-word',
      '/room/a!?key=secret-word',
      '/room/abc123%3Fkey%3Dsecret-word',
      '/room/abc123%253Fkey%253Dsecret-word',
      '/room/?key=secret-word',
    ]) {
      testWidgets('that names no room is not logged whole: $location', (
        tester,
      ) async {
        await useAccess(FakeAccess());
        final logs = await recordLogs();
        final router = await pumpRouterApp(tester);
        final reports = _recordHistory(tester);
        await _openInBrowser(tester, location);

        expect(locationOf(router), '/');
        expect(logs.join(), contains('Location /'));
        expect(logs.join(), contains('going home'));
        expect(logs.join(), isNot(contains('secret')));
        expect(reports.join(), isNot(contains('secret')));
        expect(reports.first['replace'], isTrue);
      });
    }

    for (final initial in [null, '/', '/room/abc123', '/rooms']) {
      testWidgets('is replaced in the history of the browser, from $initial', (
        tester,
      ) async {
        await useAccess(FakeAccess());
        final logs = await recordLogs();
        const invite = '/room/AbC123?key=secret-word';
        var reports = _recordHistory(tester);
        await pumpRouterApp(tester, initialLocation: initial ?? invite);
        await tester.pumpAndSettle();
        if (initial != null) {
          reports = _recordHistory(tester);
          await _openInBrowser(tester, invite);
        }

        expect(reports.single['uri'], '/room/abc123');
        expect(reports.single['replace'], isTrue);
        expect(reports.join(), isNot(contains('secret')));
        expect(logs.join(), contains('Room id "AbC123" normalized'));
        expect(logs.join(), isNot(contains('secret')));
      });
    }
  });

  group('a link opened by the system', () {
    const app = 'https://example.com/app/';

    for (final initial in [null, '/', '/rooms', '/room/other1']) {
      testWidgets('opens the invite it carries, from $initial', (tester) async {
        await useAccess(FakeAccess());
        final logs = await recordLogs();
        const invite = '$app#/room/AbC123?key=secret-word';
        final router = await pumpRouterApp(
          tester,
          initialLocation: initial ?? invite,
        );
        await tester.pumpAndSettle();
        if (initial != null) {
          await _openInBrowser(tester, invite);
        }

        expect(locationOf(router), '/room/abc123');
        expect(
          contextOf(router).read<OfferedPasswordCubit>().take('abc123'),
          'secret-word',
        );
        await tester.runAsync(pumpEventQueue);
        expect(logs.join(), isNot(contains('secret')));
      });
    }

    for (final link in [
      app,
      '$app#',
      '$app#/nope?key=secret-word',
      '$app#/room/a!?key=secret-word',
    ]) {
      testWidgets('that carries no invite goes Home: $link', (tester) async {
        await useAccess(FakeAccess());
        final logs = await recordLogs();
        final router = await pumpRouterApp(tester, initialLocation: '/rooms');
        await tester.pumpAndSettle();
        await _openInBrowser(tester, link);

        expect(locationOf(router), '/');
        await tester.runAsync(pumpEventQueue);
        expect(logs.join(), isNot(contains('secret')));
      });
    }

    testWidgets('opens a room in an app without passwords', (tester) async {
      final router = await pumpRouterApp(
        tester,
        initialLocation: '$app#/room/abc123',
      );

      expect(locationOf(router), '/room/abc123');
    });
  });
}

/// What the router tells the browser about its history from now on.
List<Map<Object?, Object?>> _recordHistory(WidgetTester tester) {
  final reports = <Map<Object?, Object?>>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.navigation, (call) async {
      if (call.method == 'routeInformationUpdated') {
        reports.add(call.arguments as Map<Object?, Object?>);
      }
      return null;
    });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.navigation, null),
  );
  return reports;
}

/// Opens [location] the way a browser does when its address changes.
Future<void> _openInBrowser(WidgetTester tester, String location) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': location}),
    ),
    (_) {},
  );
  await tester.pumpAndSettle();
}
