// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sync_test_infrastructure/src/directives.dart';
import 'package:test/test.dart';

/// The files of [package] reachable from [entry] that import a library in
/// [forbidden].
///
/// An item of [forbidden] is a URI, or a prefix that ends with `/`. Only the
/// files of [package], in [libRoot], are followed. Fails the test when [entry]
/// or a file it reaches does not exist. VM only.
List<String> forbiddenImports(
  String entry, {
  required String package,
  required Set<String> forbidden,
  String libRoot = 'lib',
}) {
  bool isForbidden(String uri) => forbidden.any(
        (item) => item.endsWith('/') ? uri.startsWith(item) : uri == item,
      );

  final selfPrefix = 'package:$package/';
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
      fail('$path is missing');
    }

    for (final uri in directiveUris(file.readAsStringSync()).expand((u) => u)) {
      if (isForbidden(uri)) {
        offenders.add(path);
        continue;
      }

      if (uri.startsWith(selfPrefix)) {
        queue.add(
          p.normalize(p.join(libRoot, uri.substring(selfPrefix.length))),
        );
      } else if (!uri.startsWith('dart:') && !uri.startsWith('package:')) {
        queue.add(p.normalize(p.join(p.dirname(path), uri)));
      }
    }
  }

  return offenders;
}
