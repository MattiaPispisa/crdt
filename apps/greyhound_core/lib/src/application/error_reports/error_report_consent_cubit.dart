// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/services/error_reports/error_report_store.dart';

export 'package:greyhound_core/src/services/error_reports/error_report_store.dart'
    show ErrorReportConsent;

class ErrorReportConsentCubit extends Cubit<ErrorReportConsent> {
  ErrorReportConsentCubit({
    required ErrorReportStore store,
    required Future<void> Function() onRefused,
  }) : _store = store,
       _onRefused = onRefused,
       super(store.readConsent());

  final ErrorReportStore _store;
  final Future<void> Function() _onRefused;

  AppLifecycleListener? _lifecycle;

  void watchVisibility() => _lifecycle ??= AppLifecycleListener(
    onShow: () => emit(_store.readConsent()),
  );

  Future<void> choose({required bool accepted}) async {
    final consent = accepted ? ErrorReportConsent.yes : ErrorReportConsent.no;
    await _store.writeConsent(consent);
    if (!isClosed) {
      emit(consent);
    }
    if (!accepted) {
      await _onRefused();
    }
  }

  @override
  Future<void> close() {
    _lifecycle?.dispose();
    return super.close();
  }
}
