// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/widgets/color_picker.dart';

import 'helpers/localized_app.dart';
import 'helpers/memory_storage.dart';

const _custom = 'Choose your own color';

String _label(int index) => 'Color ${index + 1} of ${kAvatarPalette.length}';

final List<String> _labels = [
  for (var i = 0; i < kAvatarPalette.length; i++) _label(i),
  _custom,
];

/// The round swatch of the entry labelled [label].
Finder _swatch(String label) => find.descendant(
  of: find.byTooltip(label),
  matching: find.byType(Container),
);

Finder _checkOn(String label) => find.descendant(
  of: find.byTooltip(label),
  matching: find.byIcon(Icons.check),
);

/// Pumps the picker [width] wide, over a stored [color].
Future<UserSettingsCubit> _pumpPicker(
  WidgetTester tester, {
  double width = 372,
  Color? color,
}) async {
  final cubit = UserSettingsCubit(
    storage: MemoryStorage({
      'UserSettings': {'color': (color ?? kAvatarPalette.first).toARGB32()},
    }),
  );
  addTearDown(cubit.close);
  await tester.pumpWidget(
    localizedApp(
      BlocProvider.value(
        value: cubit,
        child: Scaffold(
          body: Center(
            child: SizedBox(width: width, child: const ColorPicker()),
          ),
        ),
      ),
    ),
  );
  return cubit;
}

Future<void> _openDialog(WidgetTester tester) async {
  await tester.tap(find.byTooltip(_custom));
  await tester.pumpAndSettle();
}

double _contrastWithWhite(Color color) =>
    1.05 / (color.computeLuminance() + .05);

void main() {
  group('ColorPicker', () {
    for (final (width, columns) in [(372.0, 10), (272.0, 5)]) {
      testWidgets('justifies $columns columns in $width px', (tester) async {
        await _pumpPicker(tester, width: width);

        final picker = tester.getRect(find.byType(ColorPicker));
        final swatches = [
          for (final label in _labels) tester.getRect(_swatch(label)),
        ];
        for (var row = 0; row < swatches.length; row += columns) {
          final line = swatches.sublist(row, row + columns);
          expect(line.map((rect) => rect.top).toSet(), hasLength(1));
          expect(line.first.left, moreOrLessEquals(picker.left));
          expect(line.last.right, moreOrLessEquals(picker.right));
          final gap = line[1].left - line[0].right;
          for (var i = 1; i < line.length; i++) {
            expect(line[i].left - line[i - 1].right, moreOrLessEquals(gap));
          }
          if (row > 0) {
            expect(
              line.first.top - swatches[row - columns].bottom,
              moreOrLessEquals(gap),
            );
          }
        }
      });
    }

    testWidgets('picks a palette color', (tester) async {
      final cubit = await _pumpPicker(tester);

      await tester.tap(find.byTooltip(_label(3)));
      await tester.pump();

      expect(cubit.state.color, kAvatarPalette[3]);
      expect(_checkOn(_label(3)), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
    });

    testWidgets('picks a free color and shows it as selected', (tester) async {
      final cubit = await _pumpPicker(tester);

      await _openDialog(tester);
      await tester.drag(find.byType(Slider).first, const Offset(60, 0));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(kAvatarPalette, isNot(contains(cubit.state.color)));
      expect(_checkOn(_custom), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
    });

    testWidgets('cancel keeps the color', (tester) async {
      final cubit = await _pumpPicker(tester);

      await _openDialog(tester);
      await tester.drag(find.byType(Slider).first, const Offset(60, 0));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(cubit.state.color, kAvatarPalette.first);
    });

    testWidgets('shows a stored free color as selected', (tester) async {
      await _pumpPicker(tester, color: const Color(0xFF2E7D32));

      expect(_checkOn(_custom), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
    });

    testWidgets('works from the keyboard', (tester) async {
      final semantics = tester.ensureSemantics();
      final cubit = await _pumpPicker(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(cubit.state.color, kAvatarPalette[1]);
      expect(
        tester.getSemantics(find.bySemanticsLabel(_label(1))),
        isSemantics(isButton: true, isSelected: true, isFocusable: true),
      );
      semantics.dispose();
    });
  });

  group('customColor', () {
    test('stays readable under a white label', () {
      final weakest = kAvatarPalette.map(_contrastWithWhite).reduce(min);
      final darkest = kAvatarPalette
          .map((color) => color.computeLuminance())
          .reduce(min);

      for (var hue = 0; hue <= 360; hue++) {
        for (var step = 0; step <= 100; step++) {
          final color = customColor(hue.toDouble(), step / 100);
          expect(_contrastWithWhite(color), greaterThanOrEqualTo(weakest));
          expect(color.computeLuminance(), greaterThanOrEqualTo(darkest));
        }
      }
    });
  });
}
