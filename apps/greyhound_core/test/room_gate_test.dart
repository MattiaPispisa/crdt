// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:en_logger/en_logger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/src/application/application.dart';

import 'helpers/fake_access.dart';
import 'helpers/router_app.dart';

final _passwordField = find.widgetWithText(TextField, 'Password');
const _conflict = 'Which password do you want to use?';

void main() {
  testRoom('a room with a saved key opens at once', (tester) async {
    final access = FakeAccess(saved: {'abc123': 'saved-word'});
    await useAccess(access);
    await pumpRealRoom(tester);
    await settleRoom(tester);

    expect(access.clients.single.token, 'token of saved-word');
    // The code is not computed again.
    expect(access.derived, isEmpty);
  });

  testRoom('a link without a key asks for the password before it connects', (
    tester,
  ) async {
    final access = FakeAccess();
    final events = await useAccess(access);
    await pumpRealRoom(tester);
    await settleRoom(tester);

    expect(find.text('Enter the room password'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    expect(events, isEmpty);

    await tester.enterText(_passwordField, 'short');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleRoom(tester);
    expect(events, isEmpty);

    await tester.enterText(_passwordField, 'secret-word');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Join'));
    await settleRoom(tester);

    expect(access.clients.single.token, 'token of secret-word');
    expect(access.saved, {'abc123': 'secret-word'});
  });

  testRoom('a tap on nothing takes the focus off the password', (tester) async {
    await useAccess(FakeAccess());
    await pumpRealRoom(tester);
    await settleRoom(tester);
    bool focused() => tester
        .widget<EditableText>(
          find.descendant(
            of: _passwordField,
            matching: find.byType(EditableText),
          ),
        )
        .focusNode
        .hasFocus;
    await tester.tap(_passwordField);
    await tester.pump();
    expect(focused(), isTrue);

    await tester.tap(find.text('Enter the room password'));
    await tester.pump();

    expect(focused(), isFalse);
  });

  testRoom('an invite opens the room and saves its key', (tester) async {
    // Saved also when the server refuses it: there was none to keep.
    final access = FakeAccess(roomPassword: 'another-one');
    await useAccess(access);
    await pumpRealRoom(tester, initialLocation: '/room/abc123?key=secret-word');
    await settleRoom(tester);

    expect(access.clients.single.token, 'token of secret-word');
    expect(access.saved, {'abc123': 'secret-word'});
  });

  testRoom('an invite with the saved password asks nothing', (tester) async {
    final access = FakeAccess(saved: {'abc123': 'saved-word'});
    await useAccess(access);
    await pumpRealRoom(tester, initialLocation: '/room/abc123?key=saved-word');
    await settleRoom(tester);

    expect(access.clients.single.token, 'token of saved-word');
    expect(access.derived, isEmpty);
  });

  group('an invite with another password than the saved one', () {
    for (final (answer, used) in [
      ('Keep the saved password', 'saved-word'),
      ('Use the one in the link', 'secret-word'),
    ]) {
      testRoom('asks first: "$answer"', (tester) async {
        final access = FakeAccess(saved: {'abc123': 'saved-word'});
        final events = await useAccess(access);
        await pumpRealRoom(
          tester,
          initialLocation: '/room/abc123?key=secret-word',
        );
        await settleRoom(tester);
        expect(find.text(_conflict), findsOneWidget);
        expect(events, isEmpty);

        await tester.tap(find.text(answer));
        await settleRoom(tester);

        expect(access.clients.single.token, 'token of $used');
        expect(access.saved, {'abc123': used});
      });
    }

    testRoom('keeps the saved key when the server refuses it', (tester) async {
      final access = FakeAccess(
        roomPassword: 'saved-word',
        saved: {'abc123': 'saved-word'},
      );
      await useAccess(access);
      await pumpRealRoom(
        tester,
        initialLocation: '/room/abc123?key=secret-word',
      );
      await settleRoom(tester);
      await tester.tap(find.text('Use the one in the link'));
      await settleRoom(tester);

      expect(find.text('Try again'), findsOneWidget);
      expect(access.saved, {'abc123': 'saved-word'});
    });

    testRoom('asks in a room already open', (tester) async {
      final access = FakeAccess(saved: {'abc123': 'saved-word'});
      await useAccess(access);
      final router = await pumpRealRoom(tester);
      await settleRoom(tester);

      contextOf(
        router,
      ).read<OfferedPasswordCubit>().offer('abc123', 'saved-word');
      await settleRoom(tester);
      expect(find.text(_conflict), findsNothing);
      expect(access.clients, hasLength(1));

      contextOf(
        router,
      ).read<OfferedPasswordCubit>().offer('abc123', 'secret-word');
      await settleRoom(tester);
      expect(find.text(_conflict), findsOneWidget);
      await tester.tap(find.text('Use the one in the link'));
      await settleRoom(tester);

      expect(access.clients.last.token, 'token of secret-word');
      expect(access.saved, {'abc123': 'secret-word'});
    });
  });

  testRoom('logs each failure of a key', (tester) async {
    final access = FakeAccess()
      ..readError = StateError('read')
      ..createError = StateError('create')
      ..saveError = StateError('save');
    await useAccess(access);
    final entries = <EnLoggerEntry>[];
    await recordLogs(entries: entries);
    final router = await pumpRealRoom(
      tester,
      initialLocation: '/room/abc123?key=secret-word',
    );
    await settleRoom(tester);
    expect(loggedErrors(entries), [
      ('Cannot read the room key', 'abc123', access.readError),
      ('Cannot create the room key', 'abc123', access.createError),
    ]);

    entries.clear();
    access.createError = null;
    contextOf(
      router,
    ).read<OfferedPasswordCubit>().offer('abc123', 'secret-word');
    await settleRoom(tester);

    // The gate, then the room once it is open.
    expect(loggedErrors(entries), [
      ('Cannot save the room key', 'abc123', access.saveError),
      ('Cannot save the room key', 'abc123', access.saveError),
    ]);
  });

  testRoom('no log of the whole way in shows the password', (tester) async {
    final access = FakeAccess(roomPassword: 'another-one');
    await useAccess(access);
    final logs = await recordLogs();
    await pumpRealRoom(tester, initialLocation: '/room/AbC123?key=secret-word');
    await settleRoom(tester);

    expect(logs, isNotEmpty);
    expect(logs.join(), isNot(contains('secret-word')));
  });
}
