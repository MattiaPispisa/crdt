// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:ui' show Color;

import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:markdown/markdown.dart' as md;

/// The markdown dialect of the app: GitHub flavored, so tables, fenced code
/// and strikethrough all work.
///
/// It is the set `flutter_markdown_plus` falls back to in the preview. The
/// exporters parse with the same one, so an exported file says what the
/// preview showed.
final md.ExtensionSet kMarkdownExtensionSet = md.ExtensionSet.gitHubFlavored;

/// The single fugue text handler shared by every client of a room.
/// Must be identical across peers for the Fugue merge to converge.
const String kHandlerId = 'content';

/// Monospace font family used by the editor and the rendered code blocks.
const String kMonospaceFontFamily = 'monospace';

/// Fallback display name for a peer that did not pick one.
const String kDefaultUserName = 'anonymous';

/// How many recently opened rooms the home screen shows.
const int kRecentRoomsLimit = 3;

/// The ready-made colors a peer can take as its identity, used for its avatar
/// and its remote cursor. Kept saturated and far apart, so two peers are told
/// apart at a glance.
const List<Color> kAvatarPalette = [
  Color(0xFFE53935),
  Color(0xFFEC407A),
  Color(0xFF8E24AA),
  Color(0xFF3949AB),
  Color(0xFF039BE5),
  Color(0xFF00897B),
  Color(0xFF7CB342),
  Color(0xFFFB8C00),
  Color(0xFF6D4C41),
];

/// Asset path of the app changelog, rendered on the changelog page.
const String kChangelogAsset = 'CHANGELOG.md';

/// Author, reused across the credit line and the legalese so the name lives
/// in exactly one place.
const String kAuthor = 'Mattia Pispisa';

/// The author's personal site, linked from the credit line.
const String kAuthorUrl = 'https://mattiapispisa.it';

/// Legal line shown on the about/settings and licenses pages.
const String kAppLegalese = '© $kAuthor';

/// An external link shown by the footer and the settings page.
///
/// Only the address lives here: the label is translated, so the widget that
/// draws a link reads it from the app's localizations.
enum ProjectLink {
  /// The monorepo.
  repo,

  /// This app's own source folder.
  appSource,

  /// The crdt_lf documentation site.
  docs,

  /// The privacy policy of this app.
  privacy;

  /// The address opened on tap, in the app that [config] describes; `null` when
  /// that app has no such page.
  String? urlIn(GreyhoundConfig config) => switch (this) {
    repo => kRepoUrl,
    appSource => config.sourceUrl,
    docs => kDocsUrl,
    privacy => config.privacyUrl,
  };
}

/// Project and documentation link targets.
const String kRepoUrl = 'https://github.com/MattiaPispisa/crdt';
const String kDocsUrl = 'https://mattiapispisa.it/crdt/';
