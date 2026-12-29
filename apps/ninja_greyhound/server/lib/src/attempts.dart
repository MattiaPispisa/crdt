// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:clock/clock.dart';

class Attempts {
  Attempts() : _windows = {};

  /// Past it the oldest window is forgotten.
  static const maxAddresses = 1000;
  static const _maxWrongCodes = 10;
  static const _length = Duration(minutes: 1);

  // In the order the windows opened.
  final Map<String, ({DateTime start, int wrongCodes})> _windows;

  int get length => _windows.length;

  bool isBlocked(String address) =>
      (_open(address)?.wrongCodes ?? 0) >= _maxWrongCodes;

  void fail(String address) {
    final window = _open(address);
    if (window != null) {
      _windows[address] =
          (start: window.start, wrongCodes: window.wrongCodes + 1);
      return;
    }
    _windows.remove(address);
    if (_windows.length >= maxAddresses) {
      _windows.remove(_windows.keys.first);
    }
    _windows[address] = (start: clock.now(), wrongCodes: 1);
  }

  ({DateTime start, int wrongCodes})? _open(String address) {
    final window = _windows[address];
    return window != null && clock.now().difference(window.start) < _length
        ? window
        : null;
  }
}
