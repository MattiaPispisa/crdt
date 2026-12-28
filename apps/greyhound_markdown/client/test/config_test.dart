// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';
import 'dart:ui';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_socket_sync/web_socket_relay_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:greyhound_markdown_client/config.dart';
import 'package:hive/hive.dart';

void main() {
  // Released names: another one loses the rooms and the settings of the users.
  group('released storage names', () {
    test('the settings key', () {
      expect(greyhoundConfig.settingsKey, 'UserSettings');
    });

    test('the boxes of the rooms', () async {
      final folder = Directory.systemTemp.createTempSync('greyhound_client');
      addTearDown(() => folder.deleteSync(recursive: true));
      Hive.init(folder.path);
      CRDTHive.initialize();
      addTearDown(CRDTHive.closeAllBoxes);

      final backend =
          await greyhoundConfig.openRoomStorage() as CRDTHiveBackend;

      expect(backend.changesBoxName, 'changes');
      expect(backend.snapshotsBoxName, 'snapshots');
      expect(backend.peerIdsBoxName, 'peer_ids');
      expect(Hive.isBoxOpen('documents'), isTrue);
    });
  });

  test('the client joins the relay room named by the document', () {
    final document = CRDTDocument(documentId: 'abc123');
    final client = greyhoundConfig.createClient(document, []);
    addTearDown(document.dispose);
    addTearDown(client.dispose);

    expect(
      client,
      isA<WebSocketRelayClient>()
          .having((c) => c.url, 'url', 'ws://localhost:8787/room/abc123')
          .having((c) => c.document, 'document', same(document)),
    );
  });

  test('roomUrl turns an http address into a WebSocket one', () {
    expect(roomUrl('https://relay.dev', 'abc'), 'wss://relay.dev/room/abc');
    expect(roomUrl('http://relay.dev', 'abc'), 'ws://relay.dev/room/abc');
  });

  test('the deletion notice is written in every language of the app', () {
    final texts = {
      for (final locale in AppL10n.supportedLocales)
        greyhoundConfig.deleteRoomNotice.of(locale),
    };

    expect(texts, hasLength(AppL10n.supportedLocales.length));
  });

  test('the welcome intro is written in every one of these languages', () {
    const languages = ['en', 'it', 'de', 'es', 'fr'];
    final texts = {
      for (final language in languages)
        greyhoundConfig.welcomeIntro.of(Locale(language)),
    };

    expect(texts, hasLength(languages.length));
  });

  test('the tagline is written in every language of the app', () {
    expect(
      {
        for (final locale in AppL10n.supportedLocales)
          locale.languageCode: greyhoundConfig.tagline.of(locale),
      },
      {
        'de':
            'Ein Markdown-Editor für die Zusammenarbeit in Echtzeit, auf Basis '
            'von crdt_lf.',
        'en': 'A real-time collaborative Markdown editor built on crdt_lf.',
        'es':
            'Un editor de Markdown colaborativo en tiempo real, creado con '
            'crdt_lf.',
        'fr':
            'Un éditeur Markdown collaboratif en temps réel, basé sur crdt_lf.',
        'it':
            'Un editor Markdown collaborativo in tempo reale, basato su '
            'crdt_lf.',
        'pt':
            'Um editor de markdown colaborativo em tempo real, feito com '
            'crdt_lf.',
      },
    );
  });
}
