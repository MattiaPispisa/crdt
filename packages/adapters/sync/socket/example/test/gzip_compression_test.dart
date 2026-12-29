// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_socket_sync_example/src/gzip_compression.dart';
import 'package:test/test.dart';

void main() {
  const gzip = GzipCompression();

  group('GzipCompression', () {
    test('round-trips every byte value (binary safe)', () {
      final data = List<int>.generate(256, (i) => i);
      expect(gzip.decompress(gzip.compress(data)), equals(data));
    });

    test('shrinks large repetitive input', () {
      final data = utf8.encode('ab' * 5000);
      expect(gzip.compress(data).length, lessThan(data.length));
    });
  });
}
