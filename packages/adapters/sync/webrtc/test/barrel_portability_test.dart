// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('the portable barrel does not reach dart:io', () {
    final offenders = _filesImportingIo('lib/crdt_webrtc_sync.dart');

    expect(
      offenders,
      isEmpty,
      reason: 'lib/crdt_webrtc_sync.dart reaches dart:io through:\n'
          '${offenders.join('\n')}\n'
          'Keep dart:io behind lib/signaling_server.dart.',
    );
  });

  test('the signaling server reaches it, so the check can fail', () {
    expect(_filesImportingIo('lib/signaling_server.dart'), isNotEmpty);
  });
}

final _directive = RegExp(
  r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

bool _isIo(String uri) =>
    uri == 'dart:io' ||
    uri == 'package:web_socket_channel/io.dart' ||
    uri == 'package:web_socket_channel/html.dart';

/// The files of this package reachable from [entry] that import `dart:io`
/// or a platform library of `web_socket_channel`.
List<String> _filesImportingIo(String entry) {
  final offenders = <String>[];
  final seen = <Uri>{};
  final queue = [Uri.file(entry)];

  while (queue.isNotEmpty) {
    final file = queue.removeLast();
    if (!seen.add(file)) {
      continue;
    }

    final source = File.fromUri(file);
    expect(source.existsSync(), isTrue, reason: '$file is missing');
    for (final match in _directive.allMatches(source.readAsStringSync())) {
      final uri = match.group(1)!;
      if (_isIo(uri)) {
        offenders.add(file.toFilePath());
      } else if (uri.startsWith('package:crdt_webrtc_sync/')) {
        queue.add(Uri.file('lib/${uri.substring(25)}'));
      } else if (!uri.contains(':')) {
        queue.add(file.resolve(uri));
      }
    }
  }

  return offenders;
}
