// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/l10n/about_text.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/widgets/rich_i18n_text.dart';

/// The page on what the app is, from [GreyhoundConfig.about].
class AboutScreen extends StatelessWidget {
  /// Creates the page.
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final config = getIt<GreyhoundConfig>();
    final about = config.about.of(context.locale);
    final textTheme = Theme.of(context).textTheme;
    final body = textTheme.bodyLarge;

    return Scaffold(
      appBar: AppBar(title: Text(config.appName)),
      body: SafeArea(
        child: SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final paragraph in about.intro) ...[
                      RichI18nText(paragraph, style: body),
                      const SizedBox(height: 16),
                    ],
                    for (final section in about.sections)
                      _Section(section: section),
                    const SizedBox(height: 24),
                    RichI18nText(about.closing, style: body),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.section});

  final AboutSection section;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final body = textTheme.bodyLarge;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Semantics(
          header: true,
          child: RichI18nText(section.title, style: textTheme.titleLarge),
        ),
        for (final point in section.points)
          Padding(
            padding: const EdgeInsets.only(left: 8, top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('•', style: body),
                const SizedBox(width: 12),
                Expanded(child: RichI18nText(point, style: body)),
              ],
            ),
          ),
      ],
    );
  }
}
