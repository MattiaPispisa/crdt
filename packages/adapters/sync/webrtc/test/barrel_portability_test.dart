// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'package:sync_test_infrastructure/imports.dart';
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

/// The files of this package reachable from [entry] that import `dart:io`
/// or a platform library of `web_socket_channel`.
List<String> _filesImportingIo(String entry) => forbiddenImports(
      entry,
      package: 'crdt_webrtc_sync',
      forbidden: {
        'dart:ffi',
        'dart:io',
        'dart:isolate',
        'package:web_socket_channel/html.dart',
        'package:web_socket_channel/io.dart',
      },
    );
