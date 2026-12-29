import 'dart:io' as io;

import 'package:en_logger/en_logger.dart';
import 'package:path/path.dart' as path;

import 'process.dart';

/// The files of the web template, rendered into the `web/` of each app.
const _templates = ['index.html', 'manifest.json'];

final _placeholder = RegExp(r'\{\{(\w+)\}\}');

/// The colors of one brightness of an app theme, as `0xRRGGBB`.
///
/// They are those of `ColorScheme.fromSeed` for the seed of the app.
class WebColors {
  const WebColors({
    required this.surface,
    required this.onSurfaceVariant,
    required this.primary,
  });

  final int surface;
  final int onSurfaceVariant;
  final int primary;
}

/// What tells the web build of an app apart from the others.
///
/// The texts go into HTML and JSON as they are, so they hold no `"`, `<` or
/// `&`.
class WebApp {
  const WebApp({
    required this.directory,
    required this.logo,
    required this.name,
    required this.shortName,
    required this.url,
    required this.title,
    required this.description,
    required this.socialDescription,
    required this.jsonLdDescription,
    required this.manifestDescription,
    required this.seed,
    required this.light,
    required this.dark,
  });

  /// The folder of the app, under `apps/`.
  final List<String> directory;

  /// The square PNG in `assets/images/` the icons are rendered from.
  final String logo;

  final String name;
  final String shortName;

  /// Where the app is served, with the trailing slash.
  final String url;

  /// The title of the social cards.
  final String title;

  final String description;
  final String socialDescription;
  final String jsonLdDescription;
  final String manifestDescription;

  /// The seed of the theme, as Dart code. Only named in a comment.
  final String seed;

  final WebColors light;
  final WebColors dark;

  /// The value of each placeholder of the web template.
  Map<String, String> get placeholders => {
        'name': name,
        'shortName': shortName,
        'url': url,
        'title': title,
        'description': description,
        'socialDescription': socialDescription,
        'jsonLdDescription': jsonLdDescription,
        'manifestDescription': manifestDescription,
        'seed': seed,
        'lightSurface': _hex(light.surface),
        'lightOnSurfaceVariant': _hex(light.onSurfaceVariant),
        'lightPrimary': _hex(light.primary),
        'lightPrimaryRgb': _rgb(light.primary),
        'darkSurface': _hex(dark.surface),
        'darkOnSurfaceVariant': _hex(dark.onSurfaceVariant),
        'darkPrimary': _hex(dark.primary),
        'darkPrimaryRgb': _rgb(dark.primary),
      };
}

/// The apps built from the web template.
const webApps = [
  WebApp(
    directory: ['greyhound_markdown', 'client'],
    logo: 'greyhound_markdown_logo.png',
    name: 'Greyhound Markdown',
    shortName: 'Greyhound',
    url: 'https://mattiapispisa.it/crdt/greyhound_markdown/',
    title: 'Greyhound Markdown — real-time collaborative markdown editor',
    description: 'Greyhound Markdown is a real-time collaborative markdown '
        "editor: write together in the same document, see everyone's cursor "
        'live, and export to Markdown, HTML or PDF. Built on crdt_lf, in Dart '
        'and Flutter.',
    socialDescription: 'Write markdown together in the same document, with '
        'live cursors and conflict-free merging. A demo app for crdt_lf, the '
        'CRDT library for Dart.',
    jsonLdDescription: 'A real-time collaborative markdown editor built on '
        'crdt_lf. Several people edit the same document at once, with live '
        'cursors and conflict-free merging.',
    manifestDescription: 'Real-time collaborative markdown editor built on '
        'crdt_lf.',
    seed: 'Colors.teal',
    light: WebColors(
      surface: 0xF4FBF8,
      onSurfaceVariant: 0x3F4947,
      primary: 0x006A60,
    ),
    dark: WebColors(
      surface: 0x0E1513,
      onSurfaceVariant: 0xBEC9C6,
      primary: 0x82D5C8,
    ),
  ),
  WebApp(
    directory: ['ninja_greyhound', 'client'],
    logo: 'ninja_greyhound_logo.png',
    name: 'Ninja Greyhound',
    shortName: 'Ninja',
    url: 'https://mattiapispisa.it/crdt/ninja_greyhound/',
    title: 'Ninja Greyhound — write documents together, device to device',
    description: 'Write documents together, live, with no account and no '
        'document on a server: they go straight from one device to another. '
        "The people in a room see each other's IP address. Built on crdt_lf, "
        'in Dart and Flutter.',
    socialDescription: 'Write documents together, device to device: no '
        'account, and no document on a server. A demo app for crdt_lf, the '
        'CRDT library for Dart.',
    jsonLdDescription: 'A peer-to-peer collaborative document editor built '
        'on crdt_lf. The browsers in a room send the document to each other '
        'over WebRTC.',
    manifestDescription: 'Write documents together, device to device. Built '
        'on crdt_lf.',
    seed: 'Color(0xFF2C3E6B)',
    light: WebColors(
      surface: 0xFAF8FF,
      onSurfaceVariant: 0x45464F,
      primary: 0x485D92,
    ),
    dark: WebColors(
      surface: 0x121318,
      onSurfaceVariant: 0xC5C6D0,
      primary: 0xB2C5FF,
    ),
  ),
];

/// Writes the files of the web template in [templateDir] into [webDir],
/// replacing each `{{key}}` with its value in [placeholders].
///
/// Throws a [ScriptException], and writes nothing, when a placeholder has no
/// value or a value has no placeholder.
void generateWebTemplates({
  required io.Directory templateDir,
  required io.Directory webDir,
  required Map<String, String> placeholders,
  EnLogger? logger,
}) {
  final used = <String>{};
  final rendered = <String, String>{};
  for (final file in _templates) {
    final template =
        io.File(path.join(templateDir.path, file)).readAsStringSync();
    final content = template.replaceAllMapped(_placeholder, (match) {
      final key = match[1]!;
      used.add(key);
      return placeholders[key] ?? match[0]!;
    });
    // Also catches a mistyped placeholder, such as `{{ name }}`.
    final left = RegExp(r'\{\{[^\n]*').firstMatch(content);
    if (left != null) {
      throw ScriptException(
        '[WebTemplate] unreplaced placeholder in $file: ${left[0]}',
      );
    }
    rendered[file] = content;
  }

  final unused = placeholders.keys.toSet().difference(used);
  if (unused.isNotEmpty) {
    throw ScriptException(
      '[WebTemplate] values with no placeholder: ${unused.join(', ')}',
    );
  }

  if (!webDir.existsSync()) {
    webDir.createSync(recursive: true);
  }
  for (final entry in rendered.entries) {
    io.File(path.join(webDir.path, entry.key)).writeAsStringSync(entry.value);
    logger?.info('Generated ${entry.key}');
  }
}

String _hex(int color) =>
    '#${color.toRadixString(16).padLeft(6, '0').toUpperCase()}';

String _rgb(int color) =>
    '${(color >> 16) & 0xFF}, ${(color >> 8) & 0xFF}, ${color & 0xFF}';
