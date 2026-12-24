// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/greyhound_core.dart';

/// Serves the logo, which is an asset of the apps, to the tests of this
/// package. Any other key is read from the assets built for the test.
void provideAppLogo() {
  final testAssets = Platform.environment['UNIT_TEST_ASSETS'];
  TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
      .setMockMessageHandler('flutter/assets', (message) {
        final key = utf8.decode(Uint8List.sublistView(message!));
        final file = File(
          key == getIt<GreyhoundConfig>().logoAsset
              ? '../../../../assets/images/greyhound_markdown_logo.png'
              : '$testAssets/$key',
        );
        return SynchronousFuture(
          file.existsSync()
              ? ByteData.sublistView(file.readAsBytesSync())
              : null,
        );
      });
}
