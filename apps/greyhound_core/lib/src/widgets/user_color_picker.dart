// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';

const _size = 32.0;

/// The narrowest column that keeps two swatches apart.
const _minColumnWidth = 36.0;

/// The colors a user can take: [kAvatarPalette], then a free choice.
///
/// They fill the width in one row, or in two on a narrow one. The color stored
/// in [UserSettingsCubit] has a check mark.
class UserColorPicker extends StatelessWidget {
  /// Creates the picker.
  const UserColorPicker({super.key});

  Future<void> _chooseColor(BuildContext context, Color current) async {
    final cubit = context.read<UserSettingsCubit>();
    final color = await showColorPickerDialog(
      context,
      current,
      title: Text(
        context.l10n.colorDialogTitle,
        style: Theme.of(context).textTheme.titleLarge,
      ),
      pickersEnabled: const {
        ColorPickerType.primary: false,
        ColorPickerType.accent: false,
        ColorPickerType.wheel: true,
      },
      enableShadesSelection: false,
      // The wheel needs a pointer, the code works with a keyboard too.
      showColorCode: true,
      copyPasteBehavior: const ColorPickerCopyPasteBehavior(
        copyFormat: ColorPickerCopyFormat.numHexRRGGBB,
      ),
    );
    cubit.setColor(color);
  }

  @override
  Widget build(BuildContext context) {
    return BlocSelector<UserSettingsCubit, UserSettingsState, Color>(
      selector: (settings) => settings.color,
      builder: (context, selected) {
        final custom = !kAvatarPalette.contains(selected);
        final swatches = [
          for (final (index, color) in kAvatarPalette.indexed)
            _Swatch(
              label: context.l10n.colorOption(index + 1, kAvatarPalette.length),
              color: color,
              icon: color == selected ? Icons.check : null,
              onTap: () => context.read<UserSettingsCubit>().setColor(color),
            ),
          _Swatch(
            label: context.l10n.chooseColor,
            color: custom
                ? selected
                : Theme.of(context).colorScheme.surfaceContainerHighest,
            icon: custom ? Icons.check : Icons.colorize,
            onTap: () => _chooseColor(context, selected),
          ),
        ];

        return LayoutBuilder(
          builder: (context, constraints) {
            final columns =
                constraints.maxWidth >= swatches.length * _minColumnWidth
                ? swatches.length
                : swatches.length ~/ 2;
            return Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                for (var i = 0; i < swatches.length; i += columns)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: swatches.sublist(i, i + columns),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

/// A round button filled with [color], showing [icon] if any.
class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.label,
    required this.color,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: icon == Icons.check,
        child: Tooltip(
          message: label,
          child: ColorIndicator(
            width: _size,
            height: _size,
            borderRadius: _size / 2,
            color: color,
            isSelected: icon != null,
            selectedIcon: icon ?? Icons.check,
            onSelect: onTap,
          ),
        ),
      ),
    );
  }
}
