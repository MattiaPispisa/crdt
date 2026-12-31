// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:ui';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:flutter/foundation.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:json_annotation/json_annotation.dart';

part 'peer_state.g.dart';

/// The presence of a remote peer: who it is, and its text cursor.
@immutable
@JsonSerializable(explicitToJson: true)
class PeerState {
  /// Creates the presence of a peer.
  const PeerState({required this.name, required this.color, this.cursor});

  /// Reads what [toJson] wrote.
  factory PeerState.fromJson(Map<String, dynamic> json) =>
      _$PeerStateFromJson(json);

  /// The name of the peer.
  @JsonKey(defaultValue: kDefaultUserName)
  final String name;

  /// The color of the peer; saved as ARGB.
  @JsonKey(fromJson: Color.new, toJson: _argbOf, defaultValue: _defaultColor)
  final Color color;

  /// The cursor; `null` while the peer is out of the text.
  final PeerCursor? cursor;

  /// What [PeerState.fromJson] reads.
  Map<String, dynamic> toJson() => _$PeerStateToJson(this);

  static int _argbOf(Color color) => color.toARGB32();

  static Color _defaultColor() => const Color(0xFF888888);
}

/// The text cursor of a peer, at positions that survive the edits.
@immutable
@JsonSerializable(explicitToJson: true, includeIfNull: false)
class PeerCursor {
  /// Creates a cursor at [base].
  const PeerCursor({required this.base, this.extent});

  /// Reads what [toJson] wrote.
  factory PeerCursor.fromJson(Map<String, dynamic> json) =>
      _$PeerCursorFromJson(json);

  /// Where the cursor, or the selection, starts.
  final FugueElementID base;

  /// Where the selection ends; `null` without a selection.
  final FugueElementID? extent;

  /// What [PeerCursor.fromJson] reads.
  Map<String, dynamic> toJson() => _$PeerCursorToJson(this);
}
