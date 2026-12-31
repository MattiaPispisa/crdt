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
  Widget build(BuildContext context) =>
      BlocSelector<UserSettingsCubit, UserSettingsState, bool>(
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
                      const _Question(),
                      if (privacyUrl case final url?) _PrivacyLink(url),
                      const SizedBox(height: 12),
                      const _Answers(),
                    ],
                  ),
                ),
              ),
      );
}

class _Question extends StatelessWidget {
  const _Question();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.errorReportsQuestion,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(l10n.errorReportsExplanation),
      ],
    );
  }
}

class _PrivacyLink extends StatelessWidget {
  const _PrivacyLink(this.url);

  final String url;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(padding: EdgeInsets.zero),
    onPressed: () =>
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    child: Text(context.l10n.linkPrivacy),
  );
}

class _Answers extends StatelessWidget {
  const _Answers();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return OverflowBar(
      spacing: 8,
      overflowSpacing: 4,
      children: [
        _Answer(l10n.errorReportsAccept, value: true),
        _Answer(l10n.errorReportsRefuse, value: false),
      ],
    );
  }
}

class _Answer extends StatelessWidget {
  const _Answer(this.label, {required this.value});

  final String label;
  final bool value;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: () =>
        context.read<UserSettingsCubit>().setErrorReports(value: value),
    child: Text(label),
  );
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
