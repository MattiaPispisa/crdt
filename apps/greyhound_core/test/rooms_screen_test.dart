// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:greyhound_core/src/application/application.dart';

import 'helpers/fake_rooms.dart';
import 'helpers/router_app.dart';

const _pending = 'Deletion pending: close the room in the other tabs';

/// Settings holding the rooms named [ids], the first opened last.
Map<String, dynamic> _opened(List<String> ids) => {
  'recentRooms': <Object>[
    for (final (index, id) in ids.indexed)
      {'roomId': id, 'openedAt': 1000000 - index},
  ],
};

List<String> _rememberedBy(GoRouter router) => contextOf(router)
    .read<UserSettingsCubit>()
    .state
    .recentRooms
    .map((room) => room.roomId)
    .toList();

/// Taps the delete action of [roomId], then the button labelled [answer].
Future<void> _delete(
  WidgetTester tester,
  String roomId, {
  String answer = 'Delete',
}) async {
  final action = find.byTooltip('Delete room $roomId');
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(TextButton, answer));
  await tester.pumpAndSettle();
}

void main() {
  const rooms = ['room1', 'room2', 'room3', 'room4'];

  group('home', () {
    testWidgets('shows the last three rooms and leads to all of them', (
      tester,
    ) async {
      await useFakeRooms(rooms);
      final router = await pumpRouterApp(tester, stored: _opened(rooms));
      await tester.pumpAndSettle();

      expect(find.text('room3'), findsOneWidget);
      expect(find.text('room4'), findsNothing);
      // On the line of the title, above the rows.
      final button = tester.getCenter(find.text('See all'));
      final title = tester.getRect(find.text('Recently opened'));
      expect(button.dy, inInclusiveRange(title.top, title.bottom));
      expect(button.dy, lessThan(tester.getTopLeft(find.text('room1')).dy));

      await tester.ensureVisible(find.text('See all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('See all'));
      await tester.pumpAndSettle();

      expect(locationOf(router), '/rooms');
      expect(find.text('room4'), findsOneWidget);
    });

    testWidgets('leads to a room that is only in the storage', (tester) async {
      await useFakeRooms(['abc123', 'storedonly']);
      await pumpRouterApp(tester, stored: _opened(['abc123']));
      await tester.pumpAndSettle();

      expect(find.text('storedonly'), findsNothing);
      expect(find.text('See all'), findsOneWidget);
    });

    testWidgets('leads to the storage when the settings hold no room', (
      tester,
    ) async {
      await useFakeRooms(['storedonly']);
      await pumpRouterApp(tester);
      await tester.pumpAndSettle();

      expect(find.text('See all'), findsOneWidget);
    });

    testWidgets('has nothing more to show for up to three rooms', (
      tester,
    ) async {
      await useFakeRooms(['abc123']);
      await pumpRouterApp(tester, stored: _opened(['abc123']));
      await tester.pumpAndSettle();

      expect(find.text('See all'), findsNothing);
    });

    testWidgets('deletes a room, and the next one takes its place', (
      tester,
    ) async {
      final storage = await useFakeRooms(rooms);
      await pumpRouterApp(tester, stored: _opened(rooms));
      await tester.pumpAndSettle();

      await _delete(tester, 'room1');

      expect(find.text('room1'), findsNothing);
      expect(find.text('room4'), findsOneWidget);
      expect(find.text('See all'), findsNothing);
      expect(storage.ids, isNot(contains('room1')));
    });
  });

  group('RoomsScreen', () {
    testWidgets('lists the rooms by last opening, then the stored ones', (
      tester,
    ) async {
      await useFakeRooms(['zeta', 'abc123', 'stored', 'NOT AN ID']);
      await pumpRouterApp(
        tester,
        initialLocation: '/rooms',
        stored: _opened(['zeta', 'abc123']),
      );
      await tester.pumpAndSettle();

      final tops = [
        for (final id in ['zeta', 'abc123', 'stored'])
          tester.getTopLeft(find.text(id)).dy,
      ];
      expect(tops, [...tops]..sort());
      expect(find.text('NOT AN ID'), findsNothing);
      // Only the rooms of the settings have a date.
      expect(find.textContaining('/1970'), findsNWidgets(2));
    });

    testWidgets('says when there is no room', (tester) async {
      await useFakeRooms();
      await pumpRouterApp(tester, initialLocation: '/rooms');
      await tester.pumpAndSettle();

      expect(find.text('No rooms on this device'), findsOneWidget);
    });

    testWidgets('opens the tapped room', (tester) async {
      await useFakeRooms(['storedonly']);
      final router = await pumpRouterApp(tester, initialLocation: '/rooms');
      await tester.pumpAndSettle();

      await tester.tap(find.text('storedonly'));
      await tester.pumpAndSettle();

      expect(locationOf(router), '/room/storedonly');
    });

    testWidgets('deletes a room after a confirmation', (tester) async {
      final storage = await useFakeRooms(rooms);
      final router = await pumpRouterApp(
        tester,
        initialLocation: '/rooms',
        stored: _opened(rooms),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Delete room room4'));
      await tester.pumpAndSettle();
      expect(find.text('The server keeps its copy.'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('room4'), findsNothing);
      expect(_rememberedBy(router), ['room1', 'room2', 'room3']);
      expect(storage.ids, isNot(contains('room4')));
      expect(storage.hooked, ['room4']);
    });

    testWidgets('deletes a room that is only in the storage', (tester) async {
      final storage = await useFakeRooms(['storedonly']);
      await pumpRouterApp(tester, initialLocation: '/rooms');
      await tester.pumpAndSettle();

      await _delete(tester, 'storedonly');

      expect(find.text('storedonly'), findsNothing);
      expect(storage.ids, isEmpty);
    });

    testWidgets('keeps a room when the confirmation is cancelled', (
      tester,
    ) async {
      final storage = await useFakeRooms(['abc123']);
      final router = await pumpRouterApp(
        tester,
        initialLocation: '/rooms',
        stored: _opened(['abc123']),
      );
      await tester.pumpAndSettle();

      await _delete(tester, 'abc123', answer: 'Cancel');

      expect(find.text('abc123'), findsOneWidget);
      expect(_rememberedBy(router), ['abc123']);
      expect(storage.ids, {'abc123'});
      expect(storage.hooked, isEmpty);
    });

    testWidgets('finishes a blocked deletion after the page is left', (
      tester,
    ) async {
      final storage = await useFakeRooms(['abc123']);
      final blocked = storage.block('abc123');
      final router = await pumpRouterApp(
        tester,
        initialLocation: '/rooms',
        stored: _opened(['abc123']),
      );
      await tester.pumpAndSettle();

      await _delete(tester, 'abc123');
      expect(find.text(_pending), findsNothing);

      // The room cannot be opened from the start.
      await tester.tap(find.text('abc123'));
      await tester.pumpAndSettle();
      expect(locationOf(router), '/rooms');

      await tester.pump(const Duration(seconds: 5));
      expect(find.text(_pending), findsOneWidget);
      expect(_rememberedBy(router), ['abc123']);
      expect(storage.hooked, isEmpty);

      router.go('/');
      await tester.pumpAndSettle();
      expect(find.text(_pending), findsOneWidget);
      router.go('/settings');
      await tester.pumpAndSettle();

      blocked.complete();
      await tester.pumpAndSettle();

      expect(_rememberedBy(router), isEmpty);
      expect(storage.hooked, ['abc123']);
    });

    testWidgets('keeps a room whose deletion fails, to try again', (
      tester,
    ) async {
      final storage = await useFakeRooms(['abc123'])
        ..deleteError = StateError('[FakeBackend] broken');
      final router = await pumpRouterApp(
        tester,
        initialLocation: '/rooms',
        stored: _opened(['abc123']),
      );
      await tester.pumpAndSettle();

      await _delete(tester, 'abc123');

      expect(find.text('Could not delete room abc123'), findsOneWidget);
      expect(_rememberedBy(router), ['abc123']);
      expect(storage.hooked, isEmpty);

      storage.deleteError = null;
      await _delete(tester, 'abc123');
      expect(_rememberedBy(router), isEmpty);
    });
  });
}
