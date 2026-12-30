// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';
import 'package:ninja_greyhound_client/saved_error_reports.dart';

void main() {
  test('reads something else as nothing', () {
    for (final json in [
      null,
      'text',
      {'day': '2027-01-01'},
      {'day': 1, 'keys': <String>[]},
      {'day': '2027-01-01', 'keys': 'x'},
    ]) {
      expect(SavedErrorReports.tryFromJson(json), isNull, reason: '$json');
    }
  });
}
