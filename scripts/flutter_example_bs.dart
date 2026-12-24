import 'dart:io' as io;

import 'package:path/path.dart' as path;
import 'package:yaml/yaml.dart' as yaml;

import 'fs.dart';
import 'logs.dart';
import 'process.dart';
import 'web_app.dart';
import 'web_icons.dart';

/// Bootstraps the Flutter example apps: copies the shared workspace assets
/// into the crdt_lf example and generates the `generated.dart` version files
/// the examples display. Also copies the assets into each of the [webApps] and
/// generates its web files.
///
/// Run as the `melos bootstrap` post hook, mirroring what `docs_bs` does for
/// the documentation site.
Future<void> main() async {
  final crdtLfExample = crdtLfDir(['flutter_example']);
  final clientExample =
      packagesDir(['adapters', 'sync', 'socket', 'client_example']);

  // crdt_lf flutter_example bundles the shared workspace assets (logo, ...).
  logger
    ..info('Bootstrapping examples...')
    ..info('Copy assets');
  await step(
    action: () {
      for (final app in [
        crdtLfExample,
        for (final app in webApps) appsDir(app.directory),
      ]) {
        assetsDir().copySync(
          to: io.Directory(path.join(app.path, 'assets')),
          logger: logger,
        );
      }
    },
    error: 'Unable to copy assets',
  );

  // The web build serves these from `web/`, outside the Flutter asset bundle.
  final templateDir = appsDir(
    ['greyhound_markdown', 'packages', 'greyhound_core', 'web_template'],
  );
  for (final app in webApps) {
    final webDir = appsDir([...app.directory, 'web']);
    logger.info('Generating the web files of ${app.name}...');
    await step(
      action: () {
        generateWebTemplates(
          templateDir: templateDir,
          webDir: webDir,
          placeholders: app.placeholders,
          logger: logger,
        );
        generateWebIcons(
          source: io.File(
            path.join(assetsDir(['images']).path, app.logo),
          ),
          webDir: webDir,
          // The plate under the maskable icons, the only ones that cannot be
          // transparent: the launcher shows the app's own light surface.
          background: app.light.surface,
          logger: logger,
        );
      },
      error: 'Unable to generate the web files',
    );
  }

  logger.info('Generating example version files...');
  await step(
    action: () {
      _generateVersions(
        app: crdtLfExample,
        packages: const {'crdt_lf', 'crdt_lf_flutter'},
      );
      _generateVersions(
        app: clientExample,
        packages: const {'crdt_socket_sync', 'crdt_lf', 'crdt_lf_flutter'},
      );
    },
    error: 'Unable to generate version files',
  );

  logger.info('examples ready ✅');
}

/// Writes the `lib/generated.dart` of [app], exposing the version of each of
/// [packages] as a top-level `<package>_version` string, read from the
/// `pubspec.lock` of [app].
void _generateVersions({
  required io.Directory app,
  required Set<String> packages,
}) {
  final lock = io.File(path.join(app.path, 'pubspec.lock'));
  final locked = (yaml.loadYaml(lock.readAsStringSync())
      as yaml.YamlMap)['packages'] as yaml.YamlMap;

  final code = StringBuffer()
    ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND')
    ..writeln(
      '// ignore_for_file: constant_identifier_names, '
      'non_constant_identifier_names',
    )
    ..writeln();
  for (final package in packages) {
    final version = (locked[package] as yaml.YamlMap)['version'] as String;
    code.writeln("String ${package}_version = '$version';");
  }

  io.File(path.join(app.path, 'lib', 'generated.dart'))
      .writeAsStringSync(code.toString());
}
