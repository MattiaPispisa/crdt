// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_lf_sync/plugins.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter/widgets.dart';

import 'package:greyhound_core/src/l10n/about_text.dart';
import 'package:greyhound_core/src/l10n/localized_text.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';

/// What tells one greyhound app apart from another.
///
/// Pass it to `runGreyhound`.
@immutable
class GreyhoundConfig {
  /// Describes one app.
  ///
  /// Give either [createClient] or [access].
  const GreyhoundConfig({
    required this.appName,
    required this.logoAsset,
    required this.themeSeed,
    required this.sourceUrl,
    required this.exportPrefix,
    required this.exportLinkColor,
    required this.exportDarkLinkColor,
    required this.tagline,
    required this.about,
    required this.welcomeIntro,
    required this.deleteRoomNotice,
    required this.settingsKey,
    required this.openRoomStorage,
    required this.onRoomDeleted,
    required this.serverDescription,
    CRDTSyncClient Function(
      CRDTDocument document,
      List<ClientSyncPlugin> plugins,
    )?
    createClient,
    this.access,
    this.privacyUrl,
    this.errorReportHandler,
  }) : assert(
         (createClient == null) != (access == null),
         'give either createClient or access',
       ),
       createClient = createClient ?? _needsKey;

  /// The display name of the app.
  final String appName;

  /// The asset path of the logo, in the assets of the app.
  final String logoAsset;

  /// The color the light and the dark theme are seeded from.
  final Color themeSeed;

  /// The page with the source of the app.
  final String sourceUrl;

  /// The start of the name of an exported file, before the room id.
  final String exportPrefix;

  /// The color of the links of an exported HTML page.
  final Color exportLinkColor;

  /// The [exportLinkColor] for a reader on a dark theme.
  final Color exportDarkLinkColor;

  /// One sentence on what the app is.
  final LocalizedText tagline;

  /// The page on what the app is.
  final Localized<AboutText> about;

  /// The markdown opening the welcome text of an empty room.
  final LocalizedText welcomeIntro;

  /// What stays of a room after it is deleted, shown before the deletion.
  final LocalizedText deleteRoomNotice;

  /// The name the user settings are stored under, and the start of the one of
  /// the recent rooms.
  ///
  /// Changing it in a released app loses both.
  final String settingsKey;

  /// Opens the storage that keeps a room on this device.
  final Future<CRDTStorageBackend> Function() openRoomStorage;

  /// Creates the sync client of a room, carrying `plugins`.
  ///
  /// The room id is `document.documentId`. With [access] set this throws, so
  /// no room is joined without its key: use [RoomAccess.createClient].
  final CRDTSyncClient Function(
    CRDTDocument document,
    List<ClientSyncPlugin> plugins,
  )
  createClient;

  /// Runs after the room `roomId` is deleted from the storage, to delete what
  /// the app keeps beside it.
  ///
  /// When it throws, the deletion counts as failed and can be asked again, so
  /// it has to be safe to run twice.
  final Future<void> Function(String roomId) onRoomDeleted;

  /// Names the server the app connects to, for the log.
  final String serverDescription;

  /// How a password opens the rooms; `null` when the room id is enough.
  final RoomAccess? access;

  /// The page with the privacy policy; `null` when the app has none.
  final String? privacyUrl;

  /// Sends the error reports, once the user agrees; `null` when the app sends
  /// none.
  ///
  /// Its [EnLoggerHandler.handlerId] is `errorReportHandlerId`.
  final EnLoggerHandler? errorReportHandler;

  static CRDTSyncClient _needsKey(
    CRDTDocument document,
    List<ClientSyncPlugin> plugins,
  ) => throw StateError(
    '[GreyhoundConfig] room ${document.documentId} needs a key: '
    'use access.createClient.',
  );
}
