// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/l10n/labels.dart';
import 'package:greyhound_core/src/routing/app_navigation.dart';
import 'package:greyhound_core/src/widgets/credit_line.dart';
import 'package:greyhound_core/src/widgets/footer_link.dart';

/// Credits and project links, plus an entry point to the settings page.
class AppFooter extends StatelessWidget {
  const AppFooter({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final config = getIt<GreyhoundConfig>();
    final linkStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.primary,
    );
    // Android draws the app behind its navigation bar.
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            const CreditLine(),
            for (final link in ProjectLink.values)
              if (link.urlIn(config) case final url?)
                FooterLink(
                  label: projectLinkLabel(context, link),
                  url: url,
                  style: linkStyle,
                ),
            InkWell(
              onTap: context.goSettings,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.settings_outlined,
                    size: 14,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(context.l10n.settings, style: linkStyle),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
