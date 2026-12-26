// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/widgets/app_footer.dart';

import 'helpers/localized_app.dart';

void main() {
  testWidgets('AppFooter stays above the system navigation bar', (
    tester,
  ) async {
    const inset = 48.0;
    tester.view
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(bottom: inset);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      localizedApp(const Scaffold(bottomNavigationBar: AppFooter())),
    );

    final screen = tester.view.physicalSize.height;
    final settings = find.text((await englishL10n()).settings);
    expect(
      tester.getBottomLeft(settings).dy,
      lessThanOrEqualTo(screen - inset),
    );
  });
}
