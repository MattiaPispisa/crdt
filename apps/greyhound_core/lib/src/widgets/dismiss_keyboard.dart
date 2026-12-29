// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

/// Closes the keyboard on a tap that nothing else takes.
class DismissKeyboard extends StatelessWidget {
  /// Wraps [child].
  const DismissKeyboard({required this.child, super.key});

  /// What the taps land on.
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    excludeFromSemantics: true,
    onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
    child: child,
  );
}
