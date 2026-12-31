// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('browser')
library;

import 'package:async/async.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync_flutter_example/note_page.dart';
import 'package:crdt_webrtc_sync_flutter_example/open_note.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/pump_until.dart';

// No STUN server: both peers run on this machine.
const _offline = <String, dynamic>{'iceServers': <Object>[]};

void main() {
  late String url;

  setUp(() async {
    final server = spawnHybridUri('helpers/server_hybrid.dart');
    final messages = StreamQueue(server.stream);
    url = 'ws://127.0.0.1:${await messages.next}';
    addTearDown(() async {
      server.sink.add('stop');
      await messages.next;
    });
  });

  testWidgets('the page edits one note with another peer', (tester) async {
    final other =
        (await tester.runAsync(() => openNote(url, configuration: _offline)))!;
    final text = other.document.handler(CRDTFugueTextHandler.spec, 'note');

    await tester.pumpWidget(
      MaterialApp(home: NotePage(url: url, configuration: _offline)),
    );
    await pumpUntil(
      tester,
      () => find.text('1 peer(s) linked').evaluate().isNotEmpty,
    );

    await tester.enterText(find.byType(TextField), 'Hello');
    await pumpUntil(tester, () => text.value == 'Hello');

    await tester.runAsync(() async => text.insert(5, ', world'));
    await pumpUntil(
      tester,
      () => find.text('Hello, world').evaluate().isNotEmpty,
    );

    await closePage(tester);
    expect(other.client!.peersValue, isEmpty);
    await tester.runAsync(other.close);
  });
}
