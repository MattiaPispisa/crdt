// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:hive/hive.dart';
import 'package:ninja_greyhound_client/config.dart';

void main() {
  // On the web both apps live on one origin: a shared name would mix their
  // rooms and their settings.
  group('storage names differ from greyhound ones', () {
    test('the settings key', () {
      expect(ninjaConfig.settingsKey, 'NinjaUserSettings');
      expect(ninjaConfig.settingsKey, isNot('UserSettings'));
    });

    test('the boxes of the rooms', () async {
      final folder = Directory.systemTemp.createTempSync('ninja_client');
      addTearDown(() => folder.deleteSync(recursive: true));
      Hive.init(folder.path);
      CRDTHive.initialize();
      addTearDown(CRDTHive.closeAllBoxes);

      final backend = await ninjaConfig.openRoomStorage() as CRDTHiveBackend;

      expect(backend.changesBoxName, 'ninja_changes');
      expect(backend.snapshotsBoxName, 'ninja_snapshots');
      expect(backend.peerIdsBoxName, 'ninja_peer_ids');
      expect(Hive.isBoxOpen('ninja_documents'), isTrue);
      expect(Hive.isBoxOpen('documents'), isFalse);
    });
  });

  test('the client joins the signaling room with the token of its key', () {
    final document = CRDTDocument(documentId: 'abc123');
    addTearDown(document.dispose);
    final client = ninjaConfig.access!.createClient(
      document,
      [],
      const RoomKey(password: 'secret-word', token: 'code'),
    );
    addTearDown(client.dispose);

    expect(
      client,
      isA<WebRtcPeerClient>()
          .having((c) => c.url, 'url', 'ws://localhost:8788/room/abc123')
          .having((c) => c.document, 'document', same(document)),
    );
  });

  test('no client can be made without a key', () {
    final document = CRDTDocument(documentId: 'abc123');
    addTearDown(document.dispose);

    expect(() => ninjaConfig.createClient(document, []), throwsStateError);
  });

  test('roomUrl turns an http address into a WebSocket one', () {
    expect(roomUrl('https://signal.dev', 'abc'), 'wss://signal.dev/room/abc');
    expect(roomUrl('http://signal.dev', 'abc'), 'ws://signal.dev/room/abc');
  });

  test('the privacy policy is a page published with the web app', () {
    final page = ninjaConfig.privacyUrl!.replaceFirst(kAppUrl, '');

    expect(File('web/$page').existsSync(), isTrue);
  });

  test('signaling is pinged once a minute', () {
    expect(kSignalingPingInterval, const Duration(seconds: 60));
    expect(kSignalingPingTimeout, const Duration(seconds: 150));
  });

  test('every own text is written in every language of the app', () {
    for (final text in [
      ninjaConfig.tagline,
      ninjaConfig.welcomeIntro,
      ninjaConfig.deleteRoomNotice,
    ]) {
      expect({
        for (final locale in AppL10n.supportedLocales) text.of(locale),
      }, hasLength(AppL10n.supportedLocales.length));
    }
  });

  test('exported links take the primary colors of the theme', () {
    Color primary(Brightness brightness) => ColorScheme.fromSeed(
      seedColor: ninjaConfig.themeSeed,
      brightness: brightness,
    ).primary;

    expect(ninjaConfig.themeSeed, const Color(0xFF2C3E6B));
    expect(ninjaConfig.exportLinkColor, primary(Brightness.light));
    expect(ninjaConfig.exportDarkLinkColor, primary(Brightness.dark));
    expect(ninjaConfig.exportPrefix, 'ninja');
  });
}
