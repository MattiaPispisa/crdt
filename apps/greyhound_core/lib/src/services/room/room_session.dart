// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_lf_sync/replica.dart';
import 'package:flutter/foundation.dart';

import 'package:greyhound_core/src/services/awareness/awareness_service.dart';
import 'package:greyhound_core/src/services/room/room_access.dart';

/// An open room, with everything the UI needs to draw it.
///
/// Built by `RoomHost` and handed out by `RoomBuilder`. Nothing here is the
/// caller's to dispose: the room owns all of it for as long as it is open.
class RoomSession {
  /// Creates a session over an already open room.
  const RoomSession({
    required this.roomId,
    required this.document,
    required this.text,
    required this.undo,
    required this.awareness,
    required this.status,
    required this.persistence,
    required this.key,
    required this.refusal,
    required this.reopen,
  });

  /// The room this session is for.
  ///
  /// It is the document id **and** the key peers meet under: every client
  /// of the room uses the same one.
  final String roomId;

  /// The document, already holding what the last session left on this device.
  final CRDTDocument document;

  /// The body of the note, the one handler this room has.
  final CRDTFugueTextHandler text;

  /// The undo history of [text].
  ///
  /// It belongs to the room rather than to a pane, so it outlives the layout
  /// switches that take the editor out of the tree.
  final CRDTUndoManager undo;

  /// The remote cursors and who is in the room.
  final AwarenessService awareness;

  /// The state of the connection right now.
  final ValueListenable<ConnectionStatus> status;

  /// What writes the document down as it changes.
  ///
  /// `null` on a device that could not read its storage: the room still works,
  /// it just starts empty and keeps nothing for the next launch. Call
  /// [CRDTDocumentPersistence.compact] on it to stop the log from growing,
  /// unless the peers sync directly: they need the whole history.
  final CRDTDocumentPersistence? persistence;

  /// The key the room was opened with; `null` in an app whose rooms need none.
  final RoomKey? key;

  /// Why the server keeps this device out of the room right now; `null` while
  /// it does not.
  final ValueListenable<RoomRefusalReason?> refusal;

  /// Closes the room, then opens it again from the storage of this device.
  ///
  /// With `password` it opens with that one from now on, and the key saved on
  /// this device is replaced once the server lets it in. This session ends: the
  /// pages get a new one. Calls made while the room is reopening are safe.
  final Future<void> Function({String? password}) reopen;
}
