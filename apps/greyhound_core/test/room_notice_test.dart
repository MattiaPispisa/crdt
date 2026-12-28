// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/replica.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:greyhound_core/src/widgets/editor_pane.dart';

import 'helpers/fake_access.dart';
import 'helpers/router_app.dart';

final _editor = find.descendant(
  of: find.byType(EditorPane),
  matching: find.byType(TextField),
);

/// Opens the room `abc123`, whose saved password is `saved-word`.
Future<FakeAccess> _open(WidgetTester tester, {String? roomPassword}) async {
  final access = FakeAccess(
    roomPassword: roomPassword,
    saved: {'abc123': 'saved-word'},
  );
  await useAccess(access);
  await pumpRealRoom(tester);
  await settleRoom(tester);
  return access;
}

/// The text of the document in the room now.
String _textOf(FakeAccess access) =>
    (access.clients.last.document.handlerById(kHandlerId)!
            as CRDTFugueTextHandler)
        .value;

void main() {
  testRoom('a refused password is corrected, without losing the text', (
    tester,
  ) async {
    final access = await _open(tester, roomPassword: 'right-word');
    expect(
      find.textContaining('This is not the password the room is using now'),
      findsOneWidget,
    );

    // Still a document to write in.
    await tester.enterText(_editor, 'my words');
    await tester.tap(find.text('Try again'));
    await settleRoom(tester);
    expect(access.clients, hasLength(2));
    expect(access.clients.last.token, 'token of saved-word');
    expect(_textOf(access), 'my words');

    await tester.tap(find.text('Use another password'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'right-word',
    );
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(FilledButton),
      ),
    );
    await settleRoom(tester);

    expect(access.clients.last.token, 'token of right-word');
    expect(find.text('Try again'), findsNothing);
    expect(_textOf(access), 'my words');
    expect(access.saved, {'abc123': 'right-word'});
  });

  testRoom('the password can be changed after the app went away', (
    tester,
  ) async {
    final access = await _open(tester, roomPassword: 'right-word');
    await tester.tap(find.text('Use another password'));
    await tester.pumpAndSettle();

    // To another app, to copy the password: the room reopens below.
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settleRoom(tester);
    expect(access.clients, hasLength(2));

    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
      'right-word',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleRoom(tester);

    expect(access.clients.last.token, 'token of right-word');
  });

  testRoom('a full room says so', (tester) async {
    final access = await _open(tester);
    access.clients.single.move(
      ConnectionStatus.reconnecting,
      refusal: RoomRefusalReason.full,
    );
    await settleRoom(tester);
    expect(find.textContaining('The room is full'), findsOneWidget);
    expect(tester.widget<TextField>(_editor).readOnly, isFalse);

    access.clients.single.move(ConnectionStatus.connected);
    await settleRoom(tester);
    expect(find.textContaining('The room is full'), findsNothing);
  });

  group('a room opened in another tab', () {
    testRoom('is read-only here, whatever the user tries', (tester) async {
      final access = await _open(tester);
      await tester.enterText(_editor, 'before');
      await tester.pump();
      access.clients.single.move(
        ConnectionStatus.error,
        refusal: RoomRefusalReason.replaced,
      );
      await settleRoom(tester);
      expect(find.textContaining('open in another tab'), findsOneWidget);

      final document = access.clients.single.document;
      await tester.tap(_editor);
      await tester.pump(const Duration(seconds: 1));
      // A peer still linked writes: the field gets something to undo.
      final other = CRDTDocument()..importChanges(document.exportChanges());
      addTearDown(other.dispose);
      CRDTFugueTextHandler(other, kHandlerId).insert(6, ' and more');
      document.importChanges(other.exportChanges());
      await tester.pump();
      await tester.tap(_editor);
      await tester.pump(const Duration(seconds: 1));
      final changes = document.exportChanges().length;

      tester.testTextInput.enterText('after');
      await tester.pump();
      for (final key in [
        LogicalKeyboardKey.keyZ,
        LogicalKeyboardKey.keyY,
        LogicalKeyboardKey.keyB,
        LogicalKeyboardKey.keyX,
        LogicalKeyboardKey.keyV,
      ]) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await settleRoom(tester);
      final buttons = tester.widgetList<IconButton>(
        find.descendant(
          of: find.byType(EditorPane),
          matching: find.byType(IconButton),
        ),
      );
      expect(buttons, isNotEmpty);
      expect(buttons.map((button) => button.onPressed), everyElement(isNull));

      expect(document.exportChanges(), hasLength(changes));
      expect(_textOf(access), 'before and more');
      expect(
        tester.widget<TextField>(_editor).controller!.text,
        'before and more',
      );
    });

    testRoom('comes back with "Use here"', (tester) async {
      final access = await _open(tester);
      await tester.enterText(_editor, 'before');
      access.clients.single.move(
        ConnectionStatus.error,
        refusal: RoomRefusalReason.replaced,
      );
      await settleRoom(tester);

      await tester.tap(find.text('Use here'));
      await settleRoom(tester);

      expect(access.clients, hasLength(2));
      expect(access.clients.first.disposed, isTrue);
      expect(find.text('Use here'), findsNothing);
      await tester.enterText(_editor, 'before and after');
      await tester.pump();
      expect(_textOf(access), 'before and after');
    });
  });

  testRoom('the button that copies gives the invite', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      },
    );
    await _open(tester);

    await tester.tap(find.byTooltip('Copy invite link'));
    await tester.pump();

    expect(copied, 'https://example.com/#/room/abc123?key=saved-word');
    expect(
      find.text('Invite link copied. It contains the password.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
  });
}
