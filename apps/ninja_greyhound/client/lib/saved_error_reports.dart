// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// The error reports of one day, as this device saves them.
class SavedErrorReports {
  /// Creates the object to save the reports named [keys], sent on [day].
  const SavedErrorReports({required this.day, this.keys = const []});

  /// Reads what [toJson] wrote; `null` when [json] is something else.
  static SavedErrorReports? tryFromJson(Object? json) => switch (json) {
    {_dayKey: final String day, _keysKey: final List<Object?> keys} =>
      SavedErrorReports(day: day, keys: keys.whereType<String>().toList()),
    _ => null,
  };

  static const _dayKey = 'day';
  static const _keysKey = 'keys';
  static const _maxPerDay = 5;

  /// The day of the reports, in UTC: `2027-01-31`.
  final String day;

  /// One key for each error reported.
  final List<String> keys;

  /// Whether the error of [key] can still be sent on this [day]: each one goes
  /// once, and at most five in all.
  bool canSend(String key) => keys.length < _maxPerDay && !keys.contains(key);

  /// These reports and the one of [key].
  SavedErrorReports withKey(String key) =>
      SavedErrorReports(day: day, keys: [...keys, key]);

  /// What [tryFromJson] reads.
  Map<String, Object> toJson() => {_dayKey: day, _keysKey: keys};
}
