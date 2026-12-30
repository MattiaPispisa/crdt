// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/greyhound_core.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry/sentry.dart';

ErrorReportSink? createSentrySink({
  required bool isRelease,
  required String dsn,
}) => isRelease && dsn.isNotEmpty ? SentrySink(dsn: dsn) : null;

class SentrySink implements ErrorReportSink {
  SentrySink({required String dsn, http.Client? httpClient})
    : _dsn = dsn,
      _httpClient = httpClient;

  final String _dsn;
  final http.Client? _httpClient;

  @override
  Future<void> open() async {
    final app = await PackageInfo.fromPlatform();
    late final SentryOptions options;
    await Sentry.init((o) {
      options = o;
      _configure(o, app);
    });
    options.transport = _EventTransport(options.transport);
  }

  @override
  Future<bool> send(ErrorReport report) async {
    final id = await Sentry.captureEvent(
      SentryEvent(throwable: _ReportCarrier(report)),
      stackTrace: report.stackTrace,
    );
    return id != const SentryId.empty();
  }

  @override
  Future<void> close() => Sentry.close();

  void _configure(SentryOptions options, PackageInfo app) {
    final build = app.buildNumber;
    options
      ..dsn = _dsn
      ..environment = 'production'
      ..release = [
        'ninja_greyhound@${app.version}',
        if (build.isNotEmpty) build,
      ].join('+')
      ..dist = build.isEmpty ? null : build
      ..sendDefaultPii = false
      ..sendClientReports = false
      ..enablePrintBreadcrumbs = false
      ..captureFailedRequests = false
      ..attachStacktrace = false
      ..maxBreadcrumbs = 0
      ..beforeSend = _onlyAllowedFields;
    options.integrations.whereType<IsolateErrorIntegration>().toList().forEach(
      options.removeIntegration,
    );
    if (_httpClient case final client?) {
      options.httpClient = client;
    }
  }
}

class _ReportCarrier {
  _ReportCarrier(this.report);

  final ErrorReport report;
}

class _EventTransport implements Transport {
  _EventTransport(this._transport);

  final Transport _transport;

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    for (final item in envelope.items) {
      if (item.originalObject case SentryEvent(:final sdk?) && final event) {
        return _transport.send(SentryEnvelope.fromEvent(event, sdk));
      }
    }
    return null;
  }
}

SentryEvent? _onlyAllowedFields(SentryEvent event, Hint hint) {
  final Object? carrier = event.throwable;
  if (carrier is! _ReportCarrier) {
    return null;
  }
  final report = carrier.report;
  final sdk = event.sdk;
  final osName = event.contexts.operatingSystem?.name;
  final userAgent = event.request?.headers['User-Agent'];
  return SentryEvent(
    eventId: event.eventId,
    timestamp: event.timestamp,
    platform: event.platform,
    sdk: sdk == null ? null : SdkVersion(name: sdk.name, version: sdk.version),
    release: event.release,
    dist: event.dist,
    environment: event.environment,
    level: SentryLevel.error,
    tags: {'code': report.code},
    fingerprint: report.fingerprint,
    contexts: Contexts(
      operatingSystem: osName == null
          ? null
          : SentryOperatingSystem(name: osName),
    ),
    request: userAgent == null
        ? null
        : SentryRequest(headers: {'User-Agent': userAgent}),
    exceptions: [
      SentryException(
        type: report.type,
        value: [report.code, ?report.detail].join(': '),
        stackTrace: _onlyKnownFrames(event.exceptions?.firstOrNull?.stackTrace),
      ),
    ],
  );
}

const _asyncGap = '<asynchronous suspension>';

SentryStackTrace? _onlyKnownFrames(SentryStackTrace? stackTrace) {
  final frames = [
    for (final frame in stackTrace?.frames ?? const <SentryStackFrame>[])
      if (frame.absPath == _asyncGap)
        SentryStackFrame(absPath: _asyncGap)
      else if (frame.fileName != null && frame.lineNo != null)
        SentryStackFrame(
          fileName: frame.fileName,
          package: frame.package,
          function: frame.function,
          lineNo: frame.lineNo,
          colNo: frame.colNo,
          absPath: _withoutHost(frame.absPath),
          inApp: frame.inApp,
          platform: frame.platform,
        ),
  ];
  return frames.any((frame) => frame.lineNo != null)
      ? SentryStackTrace(frames: frames)
      : null;
}

String? _withoutHost(String? path) =>
    path == null || path.contains('://') ? null : path;
