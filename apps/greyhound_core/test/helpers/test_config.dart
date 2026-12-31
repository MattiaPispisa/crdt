// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/greyhound_core.dart';

import 'fake_rooms.dart';
import 'fake_sync_client.dart';

/// The configuration every test file starts with.
final GreyhoundConfig testConfig = GreyhoundConfig(
  appName: 'Greyhound Markdown',
  logoAsset: 'assets/images/greyhound_markdown_logo.png',
  themeSeed: Colors.teal,
  sourceUrl: 'https://example.com/greyhound',
  exportPrefix: 'greyhound',
  exportLinkColor: const Color(0xFF00695C),
  exportDarkLinkColor: const Color(0xFF4DB6AC),
  tagline: const LocalizedText(en: 'A test app.'),
  about: const Localized(
    en: AboutText(
      intro: ['About the tests.'],
      sections: [
        AboutSection(title: 'Tests', points: ['They run']),
      ],
      closing: 'That is all.',
    ),
  ),
  welcomeIntro: const LocalizedText(en: 'Welcome to the tests.'),
  deleteRoomNotice: const LocalizedText(en: 'The server keeps its copy.'),
  settingsKey: 'UserSettings',
  openRoomStorage: () async => FakeBackend(),
  createClient: (document, plugins) =>
      FakeSyncClient(document: document, plugins: plugins),
  onRoomDeleted: (_) async {},
  serverDescription: 'no server',
);

/// A configuration that shares no value with [testConfig], storing the rooms
/// with Hive.
final GreyhoundConfig otherConfig = _otherConfig(
  () => CRDTHive.open(registryBoxName: 'other_documents'),
);

/// [otherConfig], sending its error reports to [handler].
GreyhoundConfig reportingConfig(EnLoggerHandler handler) =>
    _otherConfig(otherConfig.openRoomStorage, errorReportHandler: handler);

GreyhoundConfig _otherConfig(
  Future<CRDTStorageBackend> Function() openRoomStorage, {
  EnLoggerHandler? errorReportHandler,
}) => GreyhoundConfig(
  appName: 'Other App',
  logoAsset: 'assets/images/other_logo.png',
  themeSeed: const Color(0xFF2C3E6B),
  sourceUrl: 'https://example.com/other',
  exportPrefix: 'other',
  exportLinkColor: const Color(0xFF010203),
  exportDarkLinkColor: const Color(0xFF0A0B0C),
  tagline: const LocalizedText(en: 'Another app.', it: "Un'altra app."),
  about: const Localized(
    en: AboutText(
      intro: ['First paragraph.', 'Second paragraph.'],
      sections: [
        AboutSection(
          title: 'Privacy',
          points: [
            'No <b>account</b>',
            "No <a href='https://example.com/privacy'>tracking</a>",
          ],
        ),
      ],
      closing: 'Last line.',
    ),
    it: AboutText(
      intro: ['Primo paragrafo.'],
      sections: [
        AboutSection(title: 'Riservatezza', points: ['Nessun account']),
      ],
      closing: 'Ultima riga.',
    ),
  ),
  welcomeIntro: const LocalizedText(
    en: 'Peers talk to each other.',
    it: 'I peer si parlano.',
  ),
  deleteRoomNotice: const LocalizedText(en: 'This copy may be the only one.'),
  settingsKey: 'OtherUserSettings',
  openRoomStorage: openRoomStorage,
  createClient: testConfig.createClient,
  onRoomDeleted: testConfig.onRoomDeleted,
  serverDescription: 'other server',
  privacyUrl: 'https://example.com/privacy',
  errorReportHandler: errorReportHandler,
);

/// Registers [otherConfig] until the end of the current test, with its storage
/// in memory. With a [handler] it can send error reports.
Future<void> useOtherConfig({EnLoggerHandler? handler}) async {
  Future<void> register(GreyhoundConfig config) async {
    await getIt.unregister<GreyhoundConfig>();
    getIt.registerSingleton<GreyhoundConfig>(config);
  }

  await register(
    _otherConfig(testConfig.openRoomStorage, errorReportHandler: handler),
  );
  addTearDown(() => register(testConfig));
}
