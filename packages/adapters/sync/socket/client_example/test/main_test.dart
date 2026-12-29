// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_socket_sync_client_example/examples.dart';
import 'package:crdt_socket_sync_client_example/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the app starts and lists every example', (tester) async {
    tester.view
      ..physicalSize = const Size(800, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(MyApp(preferences: preferences));
    expect(find.text('ws://localhost:8080'), findsOneWidget);

    await tester.tap(find.text('Open examples'));
    await tester.pumpAndSettle();

    expect(kExamples, isNotEmpty);
    for (final example in kExamples) {
      expect(find.text(example.name), findsOneWidget);
    }
  });
}
