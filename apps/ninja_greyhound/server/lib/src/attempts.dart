// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:clock/clock.dart';

/// The wrong access codes of each address, in windows of one minute.
class Attempts {
  /// Starts with no attempts.
  Attempts() : _windows = {};

  /// Past it the oldest window is forgotten.
  static const maxAddresses = 1000;
  static const _maxWrongCodes = 10;
  static const _length = Duration(minutes: 1);

  // In the order the windows opened.
  final Map<String, ({DateTime start, int wrongCodes})> _windows;

  /// The number of addresses it remembers.
  int get length => _windows.length;

  /// Whether [address] sent too many wrong codes in this minute.
  bool isBlocked(String address) =>
      (_open(address)?.wrongCodes ?? 0) >= _maxWrongCodes;

  /// Counts a wrong code from [address].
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
