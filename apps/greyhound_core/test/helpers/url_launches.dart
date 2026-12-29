// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The addresses the app opens outside of itself from now until the end of the
/// current test.
List<String> recordLaunches(WidgetTester tester) {
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  final launches = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
    call,
  ) async {
    final arguments = call.arguments as Map<Object?, Object?>;
    // Only an external application is recorded.
    if (call.method == 'launch' && arguments['useWebView'] == false) {
      launches.add(arguments['url']! as String);
    }
    return true;
  });
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    ),
  );
  return launches;
}
