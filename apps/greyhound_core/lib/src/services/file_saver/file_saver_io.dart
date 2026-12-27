// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:greyhound_core/src/services/file_saver/file_saver.dart';

/// Opens the save dialog of the system and writes [bytes] where the user chose.
///
/// Completes with `null` when the user closed the dialog.
typedef SaveDialog =
    Future<Uri?> Function({
      required String fileName,
      required Uint8List bytes,
      required String mimeType,
    });

/// Saves a file through the save dialog of the system.
class PlatformFileSaver extends FileSaver {
  /// Create a native file saver. Tests pass their own [saveDialog].
  const PlatformFileSaver({SaveDialog saveDialog = FilePicker.saveFile})
    : _saveDialog = saveDialog;

  final SaveDialog _saveDialog;

  @override
  Future<bool> save({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    // Android writes the file itself, so the bytes go with the request.
    final saved = await _saveDialog(
      fileName: fileName,
      bytes: bytes,
      mimeType: mimeType,
    );
    return saved != null;
  }
}
