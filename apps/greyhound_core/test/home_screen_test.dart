// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';

import 'helpers/fake_access.dart';
import 'helpers/recording_report_sink.dart';
import 'helpers/router_app.dart';
import 'helpers/test_config.dart';

/// The field labelled [label].
Finder _field(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(TextField));

final _nameField = _field('Your name');
final _roomField = _field('Room ID');

/// Whether the field labelled [label] currently holds the caret.
bool _isFocused(WidgetTester tester, String label) {
  return tester
      .widget<EditableText>(
        find.descendant(
          of: find.ancestor(
            of: find.text(label),
            matching: find.byType(TextField),
          ),
          matching: find.byType(EditableText),
        ),
      )
      .focusNode
      .hasFocus;
}

void main() {
  group('HomeScreen', () {
    testWidgets('shows the logo and the name of the app', (tester) async {
      await useOtherConfig();
      await pumpRouterApp(tester);

      expect(
        find.image(const AssetImage('assets/images/other_logo.png')),
        findsOneWidget,
      );
      expect(find.text('Other App'), findsOneWidget);
    });

    testWidgets('keeps the picked color, from the palette or the dialog', (
      tester,
    ) async {
      final router = await pumpRouterApp(tester);
      Color color() => contextOf(router).read<UserSettingsCubit>().state.color;

      await tester.ensureVisible(find.byTooltip('Color 2 of 9'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Color 2 of 9'));
      await tester.pumpAndSettle();
      expect(color(), kAvatarPalette[1]);

      await tester.tap(find.byTooltip('Choose your own color'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(EditableText),
        ),
        '2E7D32',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(color(), const Color(0xFF2E7D32));
    });

    testWidgets('focuses the name on a first visit', (tester) async {
      await pumpRouterApp(tester);

      expect(_isFocused(tester, 'Your name'), isTrue);
      expect(_isFocused(tester, 'Room ID'), isFalse);
    });

    testWidgets('leaves the focus alone when the name is already known', (
      tester,
    ) async {
      await pumpRouterApp(tester, stored: {'name': 'Ada'});

      expect(find.widgetWithText(TextField, 'Ada'), findsOneWidget);
      // Nothing left to fill in, so nothing grabs the caret — no keyboard
      // pops up on a returning visitor.
      expect(_isFocused(tester, 'Your name'), isFalse);
      expect(_isFocused(tester, 'Room ID'), isFalse);
    });

    testWidgets('a tap on nothing takes the focus away', (tester) async {
      await pumpRouterApp(tester);
      // The page scrolls to the focused field, and takes no tap meanwhile.
      await tester.pumpAndSettle();
      expect(_isFocused(tester, 'Your name'), isTrue);

      await tester.tap(find.text(testConfig.appName));
      await tester.pumpAndSettle();

      expect(_isFocused(tester, 'Your name'), isFalse);
    });

    testWidgets('a tap on a color still picks it while typing', (tester) async {
      final router = await pumpRouterApp(tester);
      expect(_isFocused(tester, 'Your name'), isTrue);

      await tester.ensureVisible(find.byTooltip('Color 2 of 9'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Color 2 of 9'));
      await tester.pumpAndSettle();

      expect(
        contextOf(router).read<UserSettingsCubit>().state.color,
        kAvatarPalette[1],
      );
    });

    testWidgets('typing a room id moves the emphasis onto Join', (
      tester,
    ) async {
      await pumpRouterApp(tester);

      // Nothing to join yet: creating is the only live action.
      expect(find.widgetWithText(FilledButton, 'Join'), findsNothing);
      expect(
        tester
            .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Join'))
            .onPressed,
        isNull,
      );
      expect(
        find.widgetWithText(FilledButton, 'Create a new room'),
        findsOneWidget,
      );

      await tester.enterText(_roomField, 'abc123');
      await tester.pump();

      expect(find.widgetWithText(FilledButton, 'Join'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, 'Create a new room'),
        findsOneWidget,
      );
    });

    testWidgets('enter joins the room that is typed', (tester) async {
      final router = await pumpRouterApp(tester);

      // Upper case and blanks are copy/paste noise, not a different room.
      await tester.enterText(_roomField, '  AbC123  ');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();

      expect(locationOf(router), '/room/abc123');
    });

    testWidgets('enter creates a room when none is named', (tester) async {
      final router = await pumpRouterApp(tester);

      // Not a room id — pressing enter still has to lead somewhere.
      await tester.enterText(_roomField, '??');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();

      final segments = router.state.uri.pathSegments;
      expect(segments.first, 'room');
      expect(parseRoomId(segments.last), isNotNull);
    });

    testWidgets('a recently opened room leads back into it', (tester) async {
      final router = await pumpRouterApp(tester, opened: ['abc123']);

      // The list sits at the bottom of a scrolling page.
      await tester.ensureVisible(find.text('abc123'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('abc123'));
      await tester.pumpAndSettle();

      expect(locationOf(router), '/room/abc123');
    });

    testWidgets('enter on the name field goes in too', (tester) async {
      final router = await pumpRouterApp(tester);

      await tester.enterText(_nameField, 'Ada');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pumpAndSettle();

      expect(router.state.uri.pathSegments.first, 'room');
    });
  });

  group('HomeScreen of an app with passwords', () {
    final joinField = _field('Room ID or invite link');

    /// The password waiting for the room [router] shows.
    String? offeredTo(GoRouter router) => contextOf(
      router,
    ).read<OfferedPasswordCubit>().take(router.state.uri.pathSegments.last);

    Future<void> tapCreate(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Create a new room'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create a new room'));
      await tester.pumpAndSettle();
    }

    testWidgets('proposes the password of a new room', (tester) async {
      await useAccess(FakeAccess());
      final router = await pumpRouterApp(tester);

      await tapCreate(tester);
      expect(find.widgetWithText(TextField, kProposedPassword), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();

      expect(router.state.uri.pathSegments.first, 'room');
      expect(offeredTo(router), kProposedPassword);
    });

    testWidgets('takes another password, not a short one', (tester) async {
      await useAccess(FakeAccess());
      final router = await pumpRouterApp(tester);
      await tapCreate(tester);
      final password = _field('Password');
      final create = find.widgetWithText(FilledButton, 'Create');

      await tester.enterText(password, ' short ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(create).onPressed, isNull);
      expect(locationOf(router), '/');

      await tester.enterText(password, ' my own words ');
      await tester.pump();
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(offeredTo(router), 'my own words');
    });

    testWidgets('creates nothing when the dialog is cancelled', (tester) async {
      await useAccess(FakeAccess());
      final router = await pumpRouterApp(tester);

      await tapCreate(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(locationOf(router), '/');
    });

    testWidgets('joins by invite and by id', (tester) async {
      for (final (text, password) in [
        (' https://example.com/#/room/AbC123?key=secret-word ', 'secret-word'),
        ('http://localhost:5001/#/room/abc123?key=secret-word', 'secret-word'),
        ('https://example.com/#/room/abc123', null),
        (' AbC123 ', null),
      ]) {
        await useAccess(FakeAccess());
        final router = await pumpRouterApp(tester);

        await tester.enterText(joinField, text);
        await tester.pumpAndSettle();
        final join = find.widgetWithText(FilledButton, 'Join');
        await tester.ensureVisible(join);
        await tester.pumpAndSettle();
        await tester.tap(join);
        await tester.pumpAndSettle();

        expect(locationOf(router), '/room/abc123', reason: text);
        expect(offeredTo(router), password, reason: text);
      }
    });

    testWidgets('says that an address is no invite', (tester) async {
      await useAccess(FakeAccess());
      final router = await pumpRouterApp(tester);

      for (final text in [
        'https://example.com/#/rooms/abc123?key=secret-word',
        'https://example.com/#/room/a!?key=secret-word',
        'https://example.com/#/room/%zz',
      ]) {
        await tester.enterText(joinField, text);
        await tester.testTextInput.receiveAction(TextInputAction.go);
        await tester.pumpAndSettle();

        expect(
          find.text('This is not a valid invite link'),
          findsOneWidget,
          reason: text,
        );
        expect(find.widgetWithText(FilledButton, 'Join'), findsNothing);
        expect(locationOf(router), '/', reason: text);
      }
    });
  });

  group('HomeScreen of an app with error reports', () {
    final question = find.text('Help fix problems?');

    ErrorReportConsent consentOf(GoRouter router) =>
        contextOf(router).read<ErrorReportConsentCubit>().state;

    testWidgets('asks nothing without a sink', (tester) async {
      await useOtherConfig();
      await pumpRouterApp(tester);

      expect(question, findsNothing);
    });

    testWidgets('asks nothing after an answer', (tester) async {
      for (final consent in [ErrorReportConsent.yes, ErrorReportConsent.no]) {
        await useOtherConfig(sink: RecordingReportSink());
        await pumpRouterApp(tester, consent: consent);

        expect(question, findsNothing, reason: consent.name);
      }
    });

    testWidgets('asks between the about button and the name', (tester) async {
      await useOtherConfig(sink: RecordingReportSink());
      await pumpRouterApp(tester, stored: {'name': 'Ada'});

      expect(
        tester.getTopLeft(question).dy,
        inExclusiveRange(
          tester.getBottomLeft(find.text('What is Other App?')).dy,
          tester.getTopLeft(_nameField).dy,
        ),
      );
      expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
    });

    for (final (label, consent) in [
      ('Send reports', ErrorReportConsent.yes),
      ('No, thanks', ErrorReportConsent.no),
    ]) {
      testWidgets('"$label" saves ${consent.name} on a phone', (tester) async {
        tester.view
          ..physicalSize = const Size(360, 640)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await useOtherConfig(sink: RecordingReportSink());
        final router = await pumpRouterApp(tester);
        await tester.pumpAndSettle();

        await tester.enterText(_nameField, 'Ada');
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();

        expect(consentOf(router), consent);
        expect(question, findsNothing);
        expect(find.widgetWithText(TextField, 'Ada'), findsOneWidget);
        final create = find.text('Create a new room');
        await tester.ensureVisible(create);
        await tester.pumpAndSettle();
        await tester.tap(create);
        await tester.pumpAndSettle();
        expect(locationOf(router), startsWith('/room/'));
      });
    }
  });
}
