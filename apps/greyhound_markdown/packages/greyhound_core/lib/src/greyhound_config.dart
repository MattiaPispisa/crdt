// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_lf_sync/peer.dart';
import 'package:flutter/widgets.dart';

import 'package:greyhound_core/src/l10n/localized_text.dart';

@immutable
class GreyhoundConfig {
  const GreyhoundConfig({
    required this.appName,
    required this.logoAsset,
    required this.themeSeed,
    required this.sourceUrl,
    required this.exportPrefix,
    required this.tagline,
    required this.welcomeIntro,
    required this.settingsKey,
    required this.openRoomStorage,
    required this.createClient,
    required this.serverDescription,
  });

  final String appName;
  final String logoAsset;
  final Color themeSeed;
  final String sourceUrl;
  final String exportPrefix;
  final LocalizedText tagline;
  final LocalizedText welcomeIntro;
  final String settingsKey;
  final Future<CRDTStorageBackend> Function() openRoomStorage;
  final CRDTSyncClient Function(
    CRDTDocument document,
    List<ClientSyncPlugin> plugins,
  )
  createClient;
  final String serverDescription;
}
