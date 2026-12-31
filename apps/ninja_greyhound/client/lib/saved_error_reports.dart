// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:json_annotation/json_annotation.dart';

part 'saved_error_reports.g.dart';

/// The error reports of one day, as this device saves them.
@JsonSerializable()
class SavedErrorReports {
  /// Creates the object to save the reports named [keys], sent on [day].
  const SavedErrorReports({required this.day, this.keys = const []});

  /// Reads what [toJson] wrote.
  factory SavedErrorReports.fromJson(Map<String, dynamic> json) =>
      _$SavedErrorReportsFromJson(json);

  /// The day of the reports.
  final DateTime day;

  /// One key for each error reported.
  final List<String> keys;

  /// A copy of these reports with the given fields replaced.
  SavedErrorReports copyWith({DateTime? day, List<String>? keys}) =>
      SavedErrorReports(day: day ?? this.day, keys: keys ?? this.keys);

  /// What [SavedErrorReports.fromJson] reads.
  Map<String, dynamic> toJson() => _$SavedErrorReportsToJson(this);
}
