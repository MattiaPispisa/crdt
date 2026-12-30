// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/services/error_reports/device_storage.dart';
import 'package:web/web.dart' as web;

void main() {
  test('DeviceStorage keeps the values in localStorage', () async {
    addTearDown(() => web.window.localStorage.removeItem('test.value'));
    final storage = DeviceStorage.forPlatform();
    expect(storage.read('test.value'), isNull);

    await storage.write('test.value', 'first');
    expect(web.window.localStorage.getItem('test.value'), 'first');

    web.window.localStorage.setItem('test.value', 'from another tab');
    expect(storage.read('test.value'), 'from another tab');
  });
}
