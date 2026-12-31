// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_webrtc_sync_example/server.dart';
import 'package:crdt_webrtc_sync_flutter_example/note_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/pump_until.dart';

void main() {
  testWidgets('the page works alone in its room', (tester) async {
    HttpOverrides.global = null;
    final server = (await tester.runAsync(() => startServer(port: 0)))!;
    await tester.pumpWidget(
      MaterialApp(home: NotePage(url: 'ws://localhost:${server.port}')),
    );
    await pumpUntil(
      tester,
      () => find.text('0 peer(s) linked').evaluate().isNotEmpty,
    );
    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pump();
    expect(find.text('Hello'), findsOneWidget);

    await closePage(tester);
    await tester.runAsync(server.dispose);
  });
}
