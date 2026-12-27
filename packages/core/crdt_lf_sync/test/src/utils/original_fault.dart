// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/session_host.dart';
import 'package:test/test.dart';

/// An error with its own stack trace, to find both again in an event.
class OriginalFault {
  OriginalFault([Object? error])
      : error = error ?? StateError('the original error'),
        stackTrace = StackTrace.fromString('the original trace');

  final Object error;
  final StackTrace stackTrace;

  Never raise() => Error.throwWithStackTrace(error, stackTrace);

  /// Matches a [ServerEvent] or a [SessionEventGeneric] that carries this
  /// error and its stack trace.
  Matcher get isCarried => predicate<Object?>(
        (event) {
          final (error, stackTrace) = switch (event) {
            ServerEvent() => (event.error, event.stackTrace),
            SessionEventGeneric() => (event.error, event.stackTrace),
            _ => (null, null),
          };
          return identical(error, this.error) &&
              '$stackTrace'.contains('the original trace');
        },
        'carries the original error and stack trace',
      );
}
