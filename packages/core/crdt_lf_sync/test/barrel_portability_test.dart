// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'src/utils/directives.dart';

void main() {
  group('transport-free barrels', () {
    for (final barrel in [
      'lib/central_client.dart',
      'lib/central_server.dart',
      'lib/peer.dart',
      'lib/plugins.dart',
      'lib/relay_client.dart',
      'lib/relay_server.dart',
      'lib/replica.dart',
      'lib/session_host.dart',
      'lib/signaling.dart',
      'lib/signaling_server.dart',
      'lib/transport.dart',
    ]) {
      test('$barrel does not reach dart:io or web_socket_channel', () {
        expect(File(barrel).existsSync(), isTrue);
        final offenders = _filesImportingTransport(barrel, libRoot: 'lib');

        expect(
          offenders,
          isEmpty,
          reason: '$barrel transitively imports a concrete transport '
              'through:\n${offenders.join('\n')}',
        );
      });
    }

    test('an entry that reaches them is caught, so the check can fail', () {
      final root = Directory.systemTemp.createTempSync('portability_');
      addTearDown(() => root.deleteSync(recursive: true));

      void write(String path, String content) {
        File(p.join(root.path, path))
          ..createSync(recursive: true)
          ..writeAsStringSync(content);
      }

      final lib = p.join(root.path, 'lib');
      write('lib/entry.dart', "export 'src/relative.dart';\n");
      write(
        'lib/src/relative.dart',
        "import 'package:crdt_lf_sync/src/io.dart';\n"
            "import 'package:crdt_lf_sync/src/channel.dart';\n"
            "export 'package:crdt_lf_sync/src/'\n"
            "    'split.dart';\n",
      );
      write('lib/src/io.dart', "import 'dart:io';\n");
      write('lib/src/split.dart', "import 'dart:io';\n");
      write(
        'lib/src/channel.dart',
        "import 'package:web_socket_channel/web_socket_channel.dart';\n",
      );

      expect(
        _filesImportingTransport(p.join(lib, 'entry.dart'), libRoot: lib),
        unorderedEquals([
          p.join(lib, 'src', 'io.dart'),
          p.join(lib, 'src', 'channel.dart'),
          p.join(lib, 'src', 'split.dart'),
        ]),
      );
    });
  });
}

bool _isTransport(String uri) {
  return uri == 'dart:io' || uri.startsWith('package:web_socket_channel/');
}

List<String> _filesImportingTransport(
  String entry, {
  required String libRoot,
}) {
  final offenders = <String>[];
  final seen = <String>{};
  final queue = <String>[p.normalize(entry)];

  while (queue.isNotEmpty) {
    final path = queue.removeLast();
    if (!seen.add(path)) {
      continue;
    }

    final file = File(path);
    if (!file.existsSync()) {
      continue;
    }

    for (final uris in directiveUris(file.readAsStringSync())) {
      final uri = uris.first;

      if (_isTransport(uri)) {
        offenders.add(path);
        continue;
      }

      final resolved = _resolve(uri, from: path, libRoot: libRoot);
      if (resolved != null) {
        queue.add(resolved);
      }
    }
  }

  return offenders;
}

String? _resolve(
  String uri, {
  required String from,
  required String libRoot,
}) {
  const selfPrefix = 'package:crdt_lf_sync/';

  if (uri.startsWith(selfPrefix)) {
    return p.normalize(p.join(libRoot, uri.substring(selfPrefix.length)));
  }

  if (uri.startsWith('dart:') || uri.startsWith('package:')) {
    return null;
  }

  return p.normalize(p.join(p.dirname(from), uri));
}
