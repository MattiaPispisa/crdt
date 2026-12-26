// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/src/services/file_saver/file_saver_io.dart';

void main() {
  group('PlatformFileSaver (native)', () {
    final bytes = Uint8List.fromList([1, 2, 3]);

    test('hands name, bytes and type to the save dialog', () async {
      final asked = <Object>[];
      final saver = PlatformFileSaver(
        saveDialog:
            ({required fileName, required bytes, required mimeType}) async {
              asked.addAll([fileName, bytes, mimeType]);
              return Uri.parse('content://documents/note.md');
            },
      );

      final saved = await saver.save(
        fileName: 'note.md',
        bytes: bytes,
        mimeType: 'text/markdown',
      );

      expect(saved, isTrue);
      expect(asked, ['note.md', bytes, 'text/markdown']);
    });

    test('returns false when the user closes the dialog', () async {
      final saver = PlatformFileSaver(
        saveDialog:
            ({required fileName, required bytes, required mimeType}) async =>
                null,
      );

      final saved = await saver.save(
        fileName: 'note.md',
        bytes: bytes,
        mimeType: 'text/markdown',
      );

      expect(saved, isFalse);
    });

    test('lets the error of the dialog reach the caller', () async {
      final saver = PlatformFileSaver(
        saveDialog:
            ({required fileName, required bytes, required mimeType}) async =>
                throw StateError('disk full'),
      );

      await expectLater(
        saver.save(
          fileName: 'note.md',
          bytes: bytes,
          mimeType: 'text/markdown',
        ),
        throwsStateError,
      );
    });
  });
}
