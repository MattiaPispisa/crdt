// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'src/utils/directives.dart';

/// Each folder of `lib/src` is a module, mapped to the modules it may import.
///
/// A key with a `/` is a submodule with its own imports.
const _allowedImports = <String, Set<String>>{
  'common': {},
  'peer': {'common', 'peer/signaling'},
  'peer/signaling': {'common'},
  'plugins': {'common', 'peer'},
  'relay': {'common'},
  'server_client': {'common'},
};

void main() {
  group('module boundaries', () {
    test('lib/src imports only along the allowed module graph', () {
      final violations = _moduleViolations('lib');

      expect(
        violations,
        isEmpty,
        reason: 'Edges outside the module graph:\n${violations.join('\n')}',
      );
    });

    test('a file that breaks the graph is caught, so the check can fail', () {
      final root = Directory.systemTemp.createTempSync('modules_');
      addTearDown(() => root.deleteSync(recursive: true));

      void write(String path, String content) {
        File(p.join(root.path, path))
          ..createSync(recursive: true)
          ..writeAsStringSync(content);
      }

      const self = 'package:crdt_lf_sync';
      write('lib/src/common/a.dart', "import '$self/src/plugins/b.dart';\n");
      write(
        'lib/src/plugins/b.dart',
        "import '$self/client.dart';\n"
            "import '$self/src/common/a.dart';\n"
            "import '../x.dart';\n",
      );
      write(
        'lib/src/relay/c.dart',
        "import '../server_client/d.dart';\n"
            "export '$self/src/server_client/'\n"
            "    'd.dart';\n",
      );
      write(
        'lib/src/server_client/d.dart',
        "import '$self/src/common/a.dart';\n",
      );
      write(
        'lib/src/peer/signaling/f.dart',
        "import '$self/src/peer/client/g.dart';\n",
      );
      write('lib/src/x.dart', '');
      write('lib/src/unlisted/e.dart', '');

      const relayToServerClient = 'src/relay/c.dart: relay -> server_client';
      const submoduleToPeer =
          'src/peer/signaling/f.dart: peer/signaling -> peer';
      expect(
        _moduleViolations(p.join(root.path, 'lib')),
        unorderedEquals([
          'src/common/a.dart: common -> plugins ($self/src/plugins/b.dart)',
          'src/plugins/b.dart: imports a public library ($self/client.dart)',
          'src/plugins/b.dart: imports a file outside a module (../x.dart)',
          '$relayToServerClient (../server_client/d.dart)',
          '$relayToServerClient ($self/src/server_client/d.dart)',
          '$submoduleToPeer ($self/src/peer/client/g.dart)',
          'src/x.dart: is outside a module',
          'src/unlisted/e.dart: is in a module missing from the graph',
        ]),
      );
    });
  });
}

const _selfPrefix = 'package:crdt_lf_sync/';

List<String> _moduleViolations(String libRoot) {
  final src = p.join(libRoot, 'src');
  final violations = <String>[];

  final files = Directory(src)
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'));

  for (final file in files) {
    final path = p.relative(file.path, from: libRoot);
    final shown = p.posix.joinAll(p.split(path));
    final module = _moduleOf(path);

    if (module == null) {
      violations.add('$shown: is outside a module');
      continue;
    }
    if (!_allowedImports.containsKey(module)) {
      violations.add('$shown: is in a module missing from the graph');
      continue;
    }

    for (final uris in directiveUris(file.readAsStringSync())) {
      for (final uri in uris) {
        final violation = _checkEdge(uri, from: path, module: module);
        if (violation != null) {
          violations.add('$shown: $violation');
        }
      }
    }
  }

  return violations;
}

String? _checkEdge(
  String uri, {
  required String from,
  required String module,
}) {
  String target;
  if (uri.startsWith(_selfPrefix)) {
    target = uri.substring(_selfPrefix.length);
  } else if (uri.startsWith('dart:') || uri.startsWith('package:')) {
    return null;
  } else {
    target = p.normalize(p.join(p.dirname(from), uri));
  }

  if (p.split(target).first != 'src') {
    return 'imports a public library ($uri)';
  }

  final targetModule = _moduleOf(target);
  if (targetModule == null) {
    return 'imports a file outside a module ($uri)';
  }
  if (targetModule == module ||
      _allowedImports[module]!.contains(targetModule)) {
    return null;
  }

  return '$module -> $targetModule ($uri)';
}

/// The module of [path], relative to `lib`, or `null` for a file directly
/// in `lib/src`.
///
/// The longest entry of [_allowedImports] that holds [path] wins. A file in
/// none of them takes the name of its folder in `lib/src`.
String? _moduleOf(String path) {
  final segments = p.split(path);
  if (segments.length <= 2) {
    return null;
  }

  final folders = segments.sublist(1, segments.length - 1);
  for (var length = folders.length; length > 0; length--) {
    final module = folders.take(length).join('/');
    if (_allowedImports.containsKey(module)) {
      return module;
    }
  }

  return folders.first;
}
