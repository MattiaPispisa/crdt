// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';

const _diameter = 28.0;

/// The narrowest column that is still comfortable to tap.
const _minCellWidth = 36.0;

const _saturation = .75;

/// Keeps a color inside the limits after its rounding to 8 bits.
const _luminanceMargin = .005;

final List<double> _paletteLuminances = [
  for (final color in kAvatarPalette) color.computeLuminance(),
];
final double _minLuminance = _paletteLuminances.reduce(min) + _luminanceMargin;
final double _maxLuminance = _paletteLuminances.reduce(max) - _luminanceMargin;

/// The free color of [hue], from 0 to 360, and [shade], from 0 (dark) to 1
/// (light).
///
/// Every result is as dark as the palette allows or lighter, and keeps a white
/// label as readable as the palette does.
Color customColor(double hue, double shade) {
  final target = lerpDouble(_minLuminance, _maxLuminance, shade)!;
  // Bisection on the lightness: the luminance grows with it, for every hue.
  var low = 0.0;
  var high = 1.0;
  var color = Colors.black;
  for (var step = 0; step < 16; step++) {
    final lightness = (low + high) / 2;
    color = HSLColor.fromAHSL(1, hue, _saturation, lightness).toColor();
    if (color.computeLuminance() < target) {
      low = lightness;
    } else {
      high = lightness;
    }
  }
  // Rounded to what is stored, so the choice comes back unchanged.
  return Color(color.toARGB32());
}

/// The colors a user can take: [kAvatarPalette], then a free choice.
///
/// They fill the width in one row, or in two on a narrow one. The color stored
/// in [UserSettingsCubit] has a check mark.
class ColorPicker extends StatelessWidget {
  /// Creates the picker.
  const ColorPicker({super.key});

  Future<void> _chooseColor(BuildContext context, Color current) async {
    final cubit = context.read<UserSettingsCubit>();
    final color = await showDialog<Color>(
      context: context,
      builder: (_) => _ColorDialog(initial: current),
    );
    if (color != null) {
      cubit.setColor(color);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocSelector<UserSettingsCubit, UserSettingsState, Color>(
      selector: (settings) => settings.color,
      builder: (context, selected) {
        final custom = !kAvatarPalette.contains(selected);
        final entries = <_Entry>[
          for (final (index, color) in kAvatarPalette.indexed)
            (
              label: context.l10n.colorOption(index + 1, kAvatarPalette.length),
              color: color,
              selected: selected == color,
              onTap: () => context.read<UserSettingsCubit>().setColor(color),
            ),
          (
            label: context.l10n.chooseColor,
            color: custom ? selected : null,
            selected: custom,
            onTap: () => _chooseColor(context, selected),
          ),
        ];
        return LayoutBuilder(
          builder: (context, constraints) =>
              _grid(constraints.maxWidth, entries),
        );
      },
    );
  }

  /// Full rows of [entries], the outer swatches flush with the edges of
  /// [width].
  Widget _grid(double width, List<_Entry> entries) {
    final columns = width >= entries.length * _minCellWidth
        ? entries.length
        : entries.length ~/ 2;
    final gap = (width - columns * _diameter) / (columns - 1);

    // Each cell takes half of the gaps around its swatch, to be easy to tap.
    Widget cell(int column, _Entry entry) {
      final first = column == 0;
      final last = column == columns - 1;
      return SizedBox(
        width: _diameter + (first || last ? gap / 2 : gap),
        height: _diameter + gap,
        child: _Swatch(
          entry: entry,
          alignment: first
              ? Alignment.centerLeft
              : last
              ? Alignment.centerRight
              : Alignment.center,
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var row = 0; row < entries.length; row += columns)
          Row(
            // The palette reads in the same order in every language.
            textDirection: TextDirection.ltr,
            children: [
              for (var column = 0; column < columns; column++)
                cell(column, entries[row + column]),
            ],
          ),
      ],
    );
  }
}

/// An entry of the grid. A `null` `color` stands for "not chosen yet".
typedef _Entry = ({
  String label,
  Color? color,
  bool selected,
  VoidCallback onTap,
});

/// The round button of an [_Entry], with a ring while it has the focus.
class _Swatch extends StatefulWidget {
  const _Swatch({required this.entry, required this.alignment});

  final _Entry entry;
  final Alignment alignment;

  @override
  State<_Swatch> createState() => _SwatchState();
}

class _SwatchState extends State<_Swatch> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final (:label, :color, :selected, :onTap) = widget.entry;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: InkWell(
            onTap: onTap,
            onFocusChange: (focused) => setState(() => _focused = focused),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            child: Align(
              alignment: widget.alignment,
              child: Container(
                width: _diameter,
                height: _diameter,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  gradient: color == null
                      ? SweepGradient(colors: _hueColors(.8))
                      : null,
                ),
                foregroundDecoration: _focused
                    ? BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Theme.of(context).colorScheme.onSurface,
                          width: 2,
                          strokeAlign: BorderSide.strokeAlignOutside,
                        ),
                      )
                    : null,
                child: selected || color == null
                    ? Icon(
                        selected ? Icons.check : Icons.edit,
                        size: 16,
                        color: Colors.white,
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The free colors of [shade] around the color wheel.
List<Color> _hueColors(double shade) => [
  for (var hue = 0; hue <= 360; hue += 30) customColor(hue.toDouble(), shade),
];

/// Picks a free color with a hue and a shade slider, and pops it.
class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.initial});

  final Color initial;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late Color _color;
  late double _hue;
  late double _shade;

  @override
  void initState() {
    super.initState();
    // Kept as it is until a slider moves.
    _color = widget.initial;
    _hue = HSLColor.fromColor(_color).hue;
    final shade =
        (_color.computeLuminance() - _minLuminance) /
        (_maxLuminance - _minLuminance);
    _shade = shade.clamp(0, 1);
  }

  void _select({double? hue, double? shade}) {
    setState(() {
      _hue = hue ?? _hue;
      _shade = shade ?? _shade;
      _color = customColor(_hue, _shade);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(context.l10n.colorDialogTitle),
      content: SizedBox(
        width: 280,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 48,
              decoration: BoxDecoration(
                color: _color,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            const SizedBox(height: 16),
            _GradientSlider(
              label: context.l10n.colorHue,
              value: _hue,
              max: 360,
              colors: _hueColors(_shade),
              onChanged: (hue) => _select(hue: hue),
            ),
            _GradientSlider(
              label: context.l10n.colorShade,
              value: _shade,
              max: 1,
              colors: [
                for (var step = 0; step <= 4; step++)
                  customColor(_hue, step / 4),
              ],
              onChanged: (shade) => _select(shade: shade),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_color),
          child: Text(context.l10n.save),
        ),
      ],
    );
  }
}

/// A labelled slider whose track shows the [colors] it goes through.
class _GradientSlider extends StatelessWidget {
  const _GradientSlider({
    required this.label,
    required this.value,
    required this.max,
    required this.colors,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double max;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 8,
              trackShape: _GradientTrackShape(colors),
              thumbColor: Theme.of(context).colorScheme.onSurface,
            ),
            child: Slider(value: value, max: max, onChanged: onChanged),
          ),
        ],
      ),
    );
  }
}

class _GradientTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const _GradientTrackShape(this.colors);

  final List<Color> colors;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    required TextDirection textDirection,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    // A right-to-left slider grows leftwards, and so does its gradient.
    final gradient = LinearGradient(
      begin: AlignmentDirectional.centerStart,
      end: AlignmentDirectional.centerEnd,
      colors: colors,
    );
    context.canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
      Paint()
        ..shader = gradient.createShader(rect, textDirection: textDirection),
    );
  }
}
