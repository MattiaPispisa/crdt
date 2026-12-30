// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:url_launcher/url_launcher.dart';

/// Asks for the consent to the error reports, until the user answers.
class ErrorReportConsentCard extends StatelessWidget {
  /// A card with a link to [privacyUrl], when there is one.
  const ErrorReportConsentCard({required this.privacyUrl, super.key});

  /// The page with the privacy policy.
  final String? privacyUrl;

  @override
  Widget build(BuildContext context) {
    final settings = context.read<UserSettingsCubit>();
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    return BlocSelector<UserSettingsCubit, UserSettingsState, bool>(
      selector: (state) => state.errorReports != null,
      builder: (context, answered) => answered
          ? const SizedBox.shrink()
          : Card.outlined(
              margin: const EdgeInsets.only(bottom: 24),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.errorReportsQuestion,
                      style: textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(l10n.errorReportsExplanation),
                    if (privacyUrl case final url?)
                      TextButton(
                        style: TextButton.styleFrom(padding: EdgeInsets.zero),
                        onPressed: () => launchUrl(
                          Uri.parse(url),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: Text(l10n.linkPrivacy),
                      )
                    else
                      const SizedBox(height: 12),
                    OverflowBar(
                      spacing: 8,
                      overflowSpacing: 4,
                      children: [
                        OutlinedButton(
                          onPressed: () =>
                              settings.setErrorReports(value: true),
                          child: Text(l10n.errorReportsAccept),
                        ),
                        OutlinedButton(
                          onPressed: () =>
                              settings.setErrorReports(value: false),
                          child: Text(l10n.errorReportsRefuse),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Turns the error reports on and off.
class ErrorReportConsentSwitch extends StatelessWidget {
  /// A switch for the settings.
  const ErrorReportConsentSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.read<UserSettingsCubit>();
    return BlocSelector<UserSettingsCubit, UserSettingsState, bool>(
      selector: (state) => state.errorReports ?? false,
      builder: (context, enabled) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(context.l10n.errorReportsSubtitle),
        value: enabled,
        onChanged: (value) => settings.setErrorReports(value: value),
      ),
    );
  }
}
