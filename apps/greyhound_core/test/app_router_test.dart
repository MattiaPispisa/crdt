// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/screens/changelog_screen.dart';
import 'package:greyhound_core/src/screens/home_screen.dart';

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
}
