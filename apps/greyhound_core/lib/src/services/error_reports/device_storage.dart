// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/src/services/error_reports/device_storage_web.dart'
    if (dart.library.io) 'package:greyhound_core/src/services/error_reports/device_storage_io.dart'
    as platform;

abstract interface class DeviceStorage {
  factory DeviceStorage.forPlatform() = platform.PlatformDeviceStorage;

  String? read(String key);

  Future<void> write(String key, String value);
}
