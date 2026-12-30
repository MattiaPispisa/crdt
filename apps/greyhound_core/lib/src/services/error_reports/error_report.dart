// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/plugins.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

@immutable
class ErrorReport {
  const ErrorReport._({
    required this.code,
    required this.type,
    required this.key,
    this.detail,
    this.stackTrace,
    this.fingerprint,
  });

  static ErrorReport? fromEntry(EnLoggerEntry entry) {
    final Object? code = entry.tags['code'];
    if (code is! String || code.isEmpty) {
      return null;
    }
    final Object? tag = entry.tags['detail'];
    final ownText = tag is String ? _withoutIds(tag) : '';
    final error = entry.error;
    final errorText = error != null && _isHarmless(error)
        ? _withoutIds('$error')
        : '';
    final detail = [
      ownText,
      errorText,
    ].where((text) => text.isNotEmpty).join(': ');

    final type = _typeOf(error);
    final uncaught = code == uncaughtCode;
    final signature = uncaught
        ? _stackSignature(entry.stackTrace)
        : _cut(ownText.replaceAll(_number, '<n>'));
    return ErrorReport._(
      code: code,
      type: type,
      detail: detail.isEmpty ? null : _cut(detail),
      stackTrace: entry.stackTrace,
      key: [code, type, signature].join('|'),
      fingerprint: uncaught ? null : List.unmodifiable([code, type, signature]),
    );
  }

  static const uncaughtCode = 'app.uncaught';

  final String code;

  final String type;

  final String? detail;

  final StackTrace? stackTrace;

  final String key;

  final List<String>? fingerprint;
}

const _maxDetailLength = 300;
const _webSignatureLines = 5;

final _uuid = RegExp(
  '[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}'
  r'(?:@\d+(?:\.\d+)?)?',
  caseSensitive: false,
);
final _longHex = RegExp('[0-9a-f]{16,}', caseSensitive: false);
final _roomId = RegExp(
  r'((?:\b(?:room|document|history of):?\s+)+)\S+',
  caseSensitive: false,
);
final _number = RegExp(r'\d+');

final _vmFrame = RegExp(r'^#\d+\s.*\((\S+:\d+(?::\d+)?)\)$');
final _webFrame = RegExp(
  r'^(?:\s*at\s.*?|\S*?)\b([\w.-]+\.(?:js|mjs|dart):\d+:\d+)\)?$',
);

String _withoutIds(String text) => text
    .replaceAll(_uuid, '<id>')
    .replaceAll(_longHex, '<id>')
    .replaceAllMapped(_roomId, (match) => '${match[1]}<id>');

String _cut(String text) => text.length <= _maxDetailLength
    ? text
    : text.substring(0, _maxDetailLength);

bool _isHarmless(Object error) =>
    error is StateError ||
    error is RangeError ||
    error is UnsupportedError ||
    error is CrdtException ||
    error is FragmentReassemblyException;

String _stackSignature(StackTrace? stackTrace) {
  final lines = '${stackTrace ?? ''}'.split('\n');
  final vmPlaces = [
    for (final line in lines) ?_vmFrame.firstMatch(line.trimRight())?[1],
  ];
  if (vmPlaces.isNotEmpty) {
    return vmPlaces.firstWhere(
      (place) =>
          !place.startsWith('dart:') && !place.startsWith('package:flutter/'),
      orElse: () => '',
    );
  }
  return [
    for (final line in lines) ?_webFrame.firstMatch(line.trimRight())?[1],
  ].take(_webSignatureLines).join(' ');
}

String _typeOf(Object? error) => switch (error) {
  null => 'NoError',
  CausallyNotReadyException() => 'CausallyNotReadyException',
  ChangesCycleException() => 'ChangesCycleException',
  DuplicateNodeException() => 'DuplicateNodeException',
  MissingDependencyException() => 'MissingDependencyException',
  UnknownOperationKindException() => 'UnknownOperationKindException',
  HandlerAlreadyRegisteredException() => 'HandlerAlreadyRegisteredException',
  ReadOnlyDocumentException() => 'ReadOnlyDocumentException',
  DocumentDisposedException() => 'DocumentDisposedException',
  ConcurrentSnapshotException() => 'ConcurrentSnapshotException',
  HandlerDeletedException() => 'HandlerDeletedException',
  CrdtException() => 'CrdtException',
  FragmentReassemblyException() => 'FragmentReassemblyException',
  ErrorMessage() => 'ErrorMessage',
  FlutterError() => 'FlutterError',
  PlatformException() => 'PlatformException',
  MissingPluginException() => 'MissingPluginException',
  AssertionError() => 'AssertionError',
  TypeError() => 'TypeError',
  RangeError() => 'RangeError',
  ArgumentError() => 'ArgumentError',
  UnimplementedError() => 'UnimplementedError',
  UnsupportedError() => 'UnsupportedError',
  StateError() => 'StateError',
  NoSuchMethodError() => 'NoSuchMethodError',
  ConcurrentModificationError() => 'ConcurrentModificationError',
  StackOverflowError() => 'StackOverflowError',
  OutOfMemoryError() => 'OutOfMemoryError',
  FormatException() => 'FormatException',
  TimeoutException() => 'TimeoutException',
  _ => '${error.runtimeType}',
};
