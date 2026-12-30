// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/src/services/error_reports/device_storage.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';

class PlatformDeviceStorage implements DeviceStorage {
  PlatformDeviceStorage({Storage? storage})
    : _storage = storage ?? HydratedBloc.storage;

  final Storage _storage;

  @override
  String? read(String key) {
    final Object? value = _storage.read(key);
    return value is String ? value : null;
  }

  @override
  Future<void> write(String key, String value) => _storage.write(key, value);
}
