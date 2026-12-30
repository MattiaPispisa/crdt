// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/src/services/error_reports/device_storage.dart';
import 'package:web/web.dart' as web;

class PlatformDeviceStorage implements DeviceStorage {
  @override
  String? read(String key) => web.window.localStorage.getItem(key);

  @override
  Future<void> write(String key, String value) async =>
      web.window.localStorage.setItem(key, value);
}
