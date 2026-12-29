// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

void main() {
  group('ReversingCompressor', () {
    const compressor = ReversingCompressor();

    test('reverses the bytes behind a marker, and back', () {
      final compressed = compressor.compress([1, 2, 3]);

      expect(compressed, [1, 3, 2, 1]);
      expect(compressor.decompress(compressed), [1, 2, 3]);
    });

    test('refuses bytes it did not write', () {
      expect(() => compressor.decompress([]), throwsFormatException);
      expect(() => compressor.decompress([2, 1]), throwsFormatException);
    });
  });
}
