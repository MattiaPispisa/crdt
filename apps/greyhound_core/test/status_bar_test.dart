// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/replica.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/services/awareness/awareness_service.dart';
import 'package:greyhound_core/src/widgets/status_bar.dart';

import 'helpers/localized_app.dart';

void main() {
  testWidgets(
    'a peer chip translates the default name and keeps a chosen one',
    (tester) async {
      final status = ValueNotifier(ConnectionStatus.connected);
      final peers = ValueNotifier<Map<String, PeerState>>(const {
        'a': PeerState(name: kDefaultUserName, color: Colors.red),
        'b': PeerState(name: 'Ada', color: Colors.blue),
      });
      addTearDown(status.dispose);
      addTearDown(peers.dispose);

      await tester.pumpWidget(
        localizedApp(
          Scaffold(
            body: StatusBar(status: status, peers: peers),
          ),
          locale: const Locale('it'),
        ),
      );

      final chips = tester.widgetList<Chip>(find.byType(Chip));
      expect(chips.map((chip) => (chip.label as Text).data), [
        'Anonimo',
        'Ada',
      ]);
    },
  );
}
