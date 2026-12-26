// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_flutter/crdt_lf_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/widgets/preview_pane.dart';

import 'helpers/localized_app.dart';
import 'helpers/memory_storage.dart';
import 'helpers/test_config.dart';

({CRDTDocument document, CRDTFugueTextHandler text}) _room() {
  final document = CRDTDocument(peerId: PeerId.generate());
  final text = CRDTFugueTextHandler(document, kHandlerId);
  addTearDown(document.dispose);
  return (document: document, text: text);
}

Future<void> _pump(
  WidgetTester tester,
  CRDTDocument document, {
  Map<String, dynamic>? stored,
}) {
  final storage = MemoryStorage(
    stored == null ? null : {'UserSettings': stored},
  );
  return tester.pumpWidget(
    BlocProvider(
      create: (_) => UserSettingsCubit(config: testConfig, storage: storage),
      child: CrdtProvider.value(
        value: document,
        child: localizedApp(const Scaffold(body: PreviewPane())),
      ),
    ),
  );
}

void main() {
  testWidgets('an empty document shows the welcome placeholder', (
    tester,
  ) async {
    final room = _room();
    await _pump(tester, room.document);

    expect(find.textContaining('Greyhound Markdown'), findsWidgets);
  });

  testWidgets('an empty document stays blank with the placeholder off', (
    tester,
  ) async {
    final room = _room();
    await _pump(tester, room.document, stored: {'showPlaceholder': false});

    expect(find.textContaining('Greyhound Markdown'), findsNothing);
  });

  testWidgets('renders the document on the first frame, without waiting', (
    tester,
  ) async {
    final room = _room()..text.insert(0, 'already here');
    await _pump(tester, room.document);

    expect(find.textContaining('already here'), findsOneWidget);
  });

  testWidgets('an edit only reaches the preview after the debounce', (
    tester,
  ) async {
    final room = _room()..text.insert(0, 'first');
    await _pump(tester, room.document);

    room.text
      ..insert(5, ' second')
      ..insert(12, ' third');
    await tester.pump();

    // Still the old render: the two edits cost one parse, not two.
    expect(find.textContaining('first second third'), findsNothing);
    expect(find.textContaining('first'), findsOneWidget);

    await tester.pump(kPreviewDebounce);
    expect(find.textContaining('first second third'), findsOneWidget);
  });
}
