// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:path/path.dart' as p;

/// Writes [content] to the file at [path] inside [root].
void writeFile(Directory root, String path, String content) {
  File(p.join(root.path, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
}
