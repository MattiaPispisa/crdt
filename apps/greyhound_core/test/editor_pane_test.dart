// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_flutter/crdt_lf_flutter.dart';
import 'package:crdt_lf_sync/plugins.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/l10n/placeholder_markdown.dart';
import 'package:greyhound_core/src/services/awareness/awareness_service.dart';
import 'package:greyhound_core/src/widgets/editor_pane.dart';
import 'package:greyhound_core/src/widgets/line_number_gutter.dart';

import 'helpers/fake_sync_client.dart';
import 'helpers/localized_app.dart';
import 'helpers/memory_storage.dart';
import 'helpers/test_config.dart';

/// The [RenderEditable] under [root] — the object that says how the text was
/// actually laid out.
RenderEditable _editableUnder(RenderObject root) {
  RenderEditable? found;
  void visit(RenderObject node) {
    if (found != null) {
      return;
    }
    if (node is RenderEditable) {
      found = node;
      return;
    }
    node.visitChildren(visit);
  }

  root.visitChildren(visit);
  return found!;
}

/// The editor as `EditorScreen` mounts it: under the document and under the
/// settings the two view options come from.
Widget _app({
  required CRDTDocument document,
  required AwarenessService awareness,
  required UserSettingsCubit settings,
  required CRDTUndoManager undo,
  TargetPlatform? platform,
  Locale locale = const Locale('en'),
}) {
  return BlocProvider<UserSettingsCubit>.value(
    value: settings,
    child: CrdtProvider.value(
      value: document,
      child: localizedApp(
        Scaffold(
          body: EditorPane(awareness: awareness, undo: undo),
        ),
        locale: locale,
        theme: platform == null ? null : ThemeData(platform: platform),
      ),
    ),
  );
}

/// A document plus an awareness service wired like `EditorScreen` does.
///
/// The (never connected) sync client is what attaches the awareness plugin;
/// without it every cursor publication throws, since the plugin reads its
/// client as soon as the selection moves.
///
/// With a [sessionId] the client counts as connected, and what the service
/// publishes lands in `sent`.
({
  CRDTDocument document,
  AwarenessService awareness,
  CRDTUndoManager undo,
  FakeSyncClient sync,
})
_room({String? sessionId}) {
  final document = CRDTDocument(peerId: PeerId.generate());
  final text = CRDTFugueTextHandler(document, kHandlerId);
  final undo = CRDTUndoManager(document)..track(text);
  final awareness = AwarenessService(name: 'me', color: Colors.teal);
  final sync = FakeSyncClient(
    document: document,
    plugins: [awareness.plugin],
    sessionId: sessionId,
  );
  addTearDown(sync.dispose);
  addTearDown(awareness.dispose);
  addTearDown(document.dispose);
  return (document: document, awareness: awareness, undo: undo, sync: sync);
}

void main() {
  testWidgets('empty editor shows the welcome as a scrollable placeholder that '
      'disappears once the document has content', (tester) async {
    final room = _room();

    await tester.pumpWidget(
      _app(
        document: room.document,
        awareness: room.awareness,
        undo: room.undo,
        settings: UserSettingsCubit(
          config: testConfig,
          storage: MemoryStorage(),
        ),
      ),
    );

    // The whole welcome is rendered, inside a scroll view (not a clipped hint).
    expect(
      find.descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.text(
          placeholderMarkdown(const Locale('en'), config: testConfig),
        ),
      ),
      findsOneWidget,
    );

    // Typing removes the placeholder.
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    expect(
      find.text(placeholderMarkdown(const Locale('en'), config: testConfig)),
      findsNothing,
    );

    // Let the awareness throttle timer drain before teardown.
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('empty editor shows no placeholder with the option off', (
    tester,
  ) async {
    final room = _room();
    final settings = UserSettingsCubit(
      config: testConfig,
      storage: MemoryStorage(),
    )..setShowPlaceholder(value: false);

    await tester.pumpWidget(
      _app(
        document: room.document,
        awareness: room.awareness,
        undo: room.undo,
        settings: settings,
      ),
    );

    expect(
      find.text(placeholderMarkdown(const Locale('en'), config: testConfig)),
      findsNothing,
    );
  });

  testWidgets('the platform chord applies the matching toolbar action', (
    tester,
  ) async {
    final room = _room();

    await tester.pumpWidget(
      _app(
        document: room.document,
        awareness: room.awareness,
        undo: room.undo,
        settings: UserSettingsCubit(
          config: testConfig,
          storage: MemoryStorage(),
        ),
        platform: TargetPlatform.windows,
      ),
    );

    // Focus the field directly: the empty-document placeholder sits on top of
    // it and would swallow the tap.
    await tester.showKeyboard(find.byType(TextField));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '****');
    expect(field.controller!.selection.baseOffset, 2);

    await tester.pump(const Duration(milliseconds: 100));
  });

  // The chord is the same mechanism on both platforms, only the modifier
  // differs
  for (final (platform, modifier) in [
    (TargetPlatform.windows, LogicalKeyboardKey.controlLeft),
    (TargetPlatform.macOS, LogicalKeyboardKey.metaLeft),
  ]) {
    testWidgets("the undo chord reaches the document, not the field's own "
        'history (${platform.name})', (tester) async {
      final room = _room();
      final text =
          room.document.registeredHandlers[kHandlerId]! as CRDTFugueTextHandler;

      await tester.pumpWidget(
        _app(
          document: room.document,
          awareness: room.awareness,
          undo: room.undo,
          settings: UserSettingsCubit(
            config: testConfig,
            storage: MemoryStorage(),
          ),
          platform: platform,
        ),
      );

      await tester.showKeyboard(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'hello');
      await tester.pump();
      expect(text.value, 'hello');

      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();

      // The document moved, which the field's own history would never do, and
      // the step is on the redo stack.
      expect(text.value, '');
      expect(room.undo.canUndo, isFalse);
      expect(room.undo.canRedo, isTrue);

      // The field followed the document.
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '');

      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();

      expect(text.value, 'hello');
      expect(field.controller!.text, 'hello');

      await tester.pump(const Duration(milliseconds: 100));
    });
  }

  testWidgets('the toolbar buttons follow the two stacks', (tester) async {
    final room = _room();
    final text =
        room.document.registeredHandlers[kHandlerId]! as CRDTFugueTextHandler;

    await tester.pumpWidget(
      _app(
        document: room.document,
        awareness: room.awareness,
        undo: room.undo,
        settings: UserSettingsCubit(
          config: testConfig,
          storage: MemoryStorage(),
        ),
      ),
    );

    IconButton button(IconData icon) =>
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon));

    // Nothing written yet: both are dead.
    expect(button(Icons.undo).onPressed, isNull);
    expect(button(Icons.redo).onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    expect(button(Icons.undo).onPressed, isNotNull);
    expect(button(Icons.redo).onPressed, isNull);

    await tester.tap(find.widgetWithIcon(IconButton, Icons.undo));
    await tester.pump();

    expect(text.value, '');
    expect(button(Icons.undo).onPressed, isNull);
    expect(button(Icons.redo).onPressed, isNotNull);

    await tester.tap(find.widgetWithIcon(IconButton, Icons.redo));
    await tester.pump();
    expect(text.value, 'hello');

    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('an undo leaves what another peer wrote alone', (tester) async {
    final room = _room();
    final text =
        room.document.registeredHandlers[kHandlerId]! as CRDTFugueTextHandler;

    await tester.pumpWidget(
      _app(
        document: room.document,
        awareness: room.awareness,
        undo: room.undo,
        settings: UserSettingsCubit(
          config: testConfig,
          storage: MemoryStorage(),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'mine');
    await tester.pump();

    // A second peer joins the room and writes at the front.
    final other = CRDTDocument(peerId: PeerId.generate());
    final otherText = CRDTFugueTextHandler(other, kHandlerId);
    addTearDown(other.dispose);
    other.importChanges(room.document.exportChanges());
    otherText.insert(0, 'theirs ');
    room.document.importChanges(other.exportChanges());
    await tester.pump();
    expect(text.value, 'theirs mine');

    await tester.tap(find.widgetWithIcon(IconButton, Icons.undo));
    await tester.pump();

    expect(text.value, 'theirs ');
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'theirs ');

    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('the view options change the layout without remounting the '
      'field', (tester) async {
    final room = _room();
    final settings = UserSettingsCubit(
      config: testConfig,
      storage: MemoryStorage(),
    );

    await tester.pumpWidget(
      _app(
        document: room.document,
        awareness: room.awareness,
        undo: room.undo,
        settings: settings,
      ),
    );
    // A line far too long for the pane, so word wrap has something to do.
    await tester.enterText(find.byType(TextField), 'one\ntwo\n${'x' * 400}');
    await tester.pump();

    // The defaults: no gutter, and the field is exactly as wide as its pane.
    expect(find.byType(LineNumberGutter), findsNothing);
    final paneWidth = tester.getSize(find.byType(EditorSurface)).width;
    expect(tester.getSize(find.byType(TextField)).width, paneWidth);

    // The state the CRDT binding keeps: it has to survive both toggles, or a
    // change of settings would drop focus and the caret mid-typing.
    final editorState = tester.state<EditableTextState>(
      find.byType(EditableText),
    );

    settings
      ..setShowLineNumbers(value: true)
      ..setWordWrap(value: false);
    await tester.pump();

    expect(find.byType(LineNumberGutter), findsOneWidget);
    // The gutter must be as tall as the pane. It paints its numbers itself,
    // and a CustomPaint with no child collapses to zero height unless the row
    // stretches it — which is silent: the widget is there, drawing nothing.
    final gutter = tester.getSize(find.byType(LineNumberGutter));
    expect(gutter.width, greaterThan(0));
    expect(gutter.height, tester.getSize(find.byType(EditorSurface)).height);

    // The field is laid out wider than what is left of the pane...
    expect(
      tester.getSize(find.byType(TextField)).width,
      greaterThan(paneWidth - gutter.width),
    );
    // ...and wide enough that the long line takes a single row: three logical
    // lines, three visual ones. Measuring the text by hand read short here,
    // and the line wrapped anyway.
    final editable = _editableUnder(
      tester.renderObject(find.byType(TextField)),
    );
    expect(
      editable.size.height / editable.preferredLineHeight,
      closeTo(3, 0.01),
    );

    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(editorState),
    );

    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('the cursor label translates the default name and keeps a chosen '
      'one', (tester) async {
    final room = _room();
    final text =
        room.document.registeredHandlers[kHandlerId]! as CRDTFugueTextHandler;

    await tester.pumpWidget(
      _app(
        document: room.document,
        awareness: room.awareness,
        undo: room.undo,
        settings: UserSettingsCubit(
          config: testConfig,
          storage: MemoryStorage(),
        ),
        locale: const Locale('it'),
      ),
    );
    await tester.enterText(find.byType(TextField), 'hello');

    final anchor = text.stablePositionAt(2);
    room.awareness.peers.value = {
      'a': PeerState(
        name: kDefaultUserName,
        color: Colors.red,
        cursor: PeerCursor(base: anchor),
      ),
      'b': PeerState(
        name: 'Ada',
        color: Colors.blue,
        cursor: PeerCursor(base: anchor),
      ),
    };
    await tester.pump();

    final overlay = tester.widget<CrdtTextCursorsOverlay>(
      find.byType(CrdtTextCursorsOverlay),
    );
    expect(overlay.cursors.map((cursor) => cursor.label), ['Anonimo', 'Ada']);

    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('the cursors of the others can be hidden without touching the '
      'field or the published cursor', (tester) async {
    final room = _room(sessionId: 'me');
    final text =
        room.document.registeredHandlers[kHandlerId]! as CRDTFugueTextHandler;
    final settings = UserSettingsCubit(
      config: testConfig,
      storage: MemoryStorage(),
    );

    await tester.pumpWidget(
      _app(
        document: room.document,
        awareness: room.awareness,
        undo: room.undo,
        settings: settings,
      ),
    );
    await tester.showKeyboard(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump(const Duration(milliseconds: 100));
    // Through the plugin, so the peer survives the local cursor moves below.
    room.awareness.plugin.onMessage(
      AwarenessUpdateMessage(
        documentId: room.document.documentId,
        state: ClientAwareness(
          clientId: 'a',
          metadata: PeerState(
            name: 'Ada',
            color: Colors.blue,
            cursor: PeerCursor(base: text.stablePositionAt(2)),
          ).toJson(),
        ),
      ),
    );
    await tester.pump();

    List<Object> shownCursors() => tester
        .widget<CrdtTextCursorsOverlay>(find.byType(CrdtTextCursorsOverlay))
        .cursors
        .map((cursor) => cursor.id)
        .toList();
    final editorState = tester.state<EditableTextState>(
      find.byType(EditableText),
    );
    final controller = editorState.widget.controller
      ..selection = const TextSelection(baseOffset: 1, extentOffset: 3);
    await tester.pump(const Duration(milliseconds: 100));
    expect(shownCursors(), ['a']);

    settings.setShowOthersCursors(value: false);
    await tester.pump();

    expect(shownCursors(), isEmpty);
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(editorState),
    );
    expect(editorState.widget.focusNode.hasFocus, isTrue);
    expect(
      controller.selection,
      const TextSelection(baseOffset: 1, extentOffset: 3),
    );

    // The others still learn where this peer is.
    room.sync.sent.clear();
    controller.selection = const TextSelection.collapsed(offset: 4);
    await tester.pump(const Duration(milliseconds: 100));
    final published = room.sync.sent.whereType<AwarenessUpdateMessage>();
    expect(published, isNotEmpty);
    expect(published.last.state.metadata['cursor'], isNotNull);

    settings.setShowOthersCursors(value: true);
    await tester.pump();

    expect(shownCursors(), ['a']);
    expect(editorState.widget.focusNode.hasFocus, isTrue);
    expect(controller.selection, const TextSelection.collapsed(offset: 4));

    await tester.pump(const Duration(milliseconds: 100));
  });
}
