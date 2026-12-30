// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/l10n/l10n_extension.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:url_launcher/url_launcher.dart';

class ErrorReportConsentCard extends StatelessWidget {
  const ErrorReportConsentCard({required this.privacyUrl, super.key});

  final String? privacyUrl;

  @override
  Widget build(BuildContext context) {
    final choose = _chooserOf(context);
    final l10n = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    return BlocBuilder<ErrorReportConsentCubit, ErrorReportConsent>(
      builder: (context, consent) => consent != ErrorReportConsent.notAsked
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
                          onPressed: () => choose(accepted: true),
                          child: Text(l10n.errorReportsAccept),
                        ),
                        OutlinedButton(
                          onPressed: () => choose(accepted: false),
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

class ErrorReportConsentSwitch extends StatelessWidget {
  const ErrorReportConsentSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final choose = _chooserOf(context);
    return BlocBuilder<ErrorReportConsentCubit, ErrorReportConsent>(
      builder: (context, consent) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(context.l10n.errorReportsSubtitle),
        value: consent == ErrorReportConsent.yes,
        onChanged: (value) => choose(accepted: value),
      ),
    );
  }
}

void Function({required bool accepted}) _chooserOf(BuildContext context) {
  final logger = loggerFor(LogScope.settings);
  final cubit = context.read<ErrorReportConsentCubit>();

  Future<void> choose({required bool accepted}) async {
    try {
      await cubit.choose(accepted: accepted);
    } on Object catch (error) {
      logger.warning('Cannot save the choice about the error reports: $error');
    }
  }

  return ({required accepted}) => unawaited(choose(accepted: accepted));
}
