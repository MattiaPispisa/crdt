// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sync_test_infrastructure/imports.dart';
import 'package:test/test.dart';

/// The libraries without `dart:io`: the clients, which also run on the web,
/// and the servers an embedder hosts on a transport of its own.
///
/// The moment one of them pulls in `dart:io`, that stops
/// working, and it stops working at compile time in someone else's package,
/// far from whatever import caused it.
///
/// So: walk what each barrel reaches **inside this package** and check.
/// Other packages are out of scope — this is the invariant we control.
void main() {
  group('transport-free barrels', () {
    const ioBarrels = [
      'lib/web_socket_relay_server.dart',
      'lib/web_socket_server.dart',
    ];
    final barrels = [
      for (final entity in Directory('lib').listSync())
        if (entity is File && p.extension(entity.path) == '.dart')
          p.posix.joinAll(p.split(entity.path)),
    ]
      ..removeWhere(ioBarrels.contains)
      ..sort();

    test('the libraries are found', () => expect(barrels, isNotEmpty));

    for (final barrel in barrels) {
      test('$barrel does not reach dart:io', () {
        final offenders = _filesImportingDartIo(barrel);

        expect(
          offenders,
          isEmpty,
          reason: '$barrel transitively imports dart:io through:\n'
              '${offenders.join('\n')}\n'
              'Keep `dart:io` behind the web_socket_*.dart barrels.',
        );
      });
    }

    test('the dart:io barrels still reach it, so the check can fail', () {
      // A guard on the guard: if the walker silently stopped resolving
      // imports, every barrel would look clean and the tests above would
      // pass for the wrong reason.
      for (final barrel in ioBarrels) {
        expect(_filesImportingDartIo(barrel), isNotEmpty);
      }
    });
  });
}

/// Files reachable from [entry] (within this package) that import `dart:io`,
/// or another library that is not there on every platform.
List<String> _filesImportingDartIo(String entry) => forbiddenImports(
      entry,
      package: 'crdt_socket_sync',
      forbidden: {
        'dart:ffi',
        'dart:io',
        'dart:isolate',
        'package:web_socket_channel/html.dart',
        'package:web_socket_channel/io.dart',
      },
    );
