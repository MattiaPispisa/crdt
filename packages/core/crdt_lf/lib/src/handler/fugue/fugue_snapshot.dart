// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf/src/algorithm/fugue/tree.dart';
import 'package:crdt_lf/src/algorithm/fugue/value_node.dart';
import 'package:crdt_lf/src/handler/fugue/element_id_floor.dart';
import 'package:crdt_lf/src/handler/fugue/fugue_placements.dart';
import 'package:crdt_lf/src/snapshot/blob_version.dart';

/// Everything a Fugue snapshot blob holds, once decoded.
class FugueSnapshotData<T> {
  /// Creates the decoded form of a blob.
  const FugueSnapshotData({
    required this.nodes,
    required this.stamps,
    required this.live,
    required this.placements,
    required this.floor,
  });

  /// The elements, in sequence order, tombstones among them.
  final List<FugueValueNode<T>> nodes;

  /// The last-writer-wins stamps of the elements an update overwrote.
  final Map<FugueElementID, OperationId> stamps;

  /// Which of [nodes] are still in the sequence: one flag per node, in the
  /// same order, so the two are read together.
  final List<bool> live;

  /// The elements of [nodes] that are not the right child of the one before,
  /// in sequence order. Empty for a version 1 blob.
  final List<FuguePlacement> placements;

  /// The highest counter each peer is known to have spent.
  final Map<PeerId, int> floor;
}

/// The binary blob a Fugue sequence handler puts in a snapshot.
///
/// Layout:
/// - `version: u8`
/// - `runCount: uvarint`
/// - repeated `runCount` times:
///   - `startID:` [FugueElementID] bytes
///   - `length: uvarint` — elements `c0 … c0 + length - 1`
///   - `placement: uvarint`, from version 2 — where the first element hangs:
///     `0` for the right child of the element before it, or of the root at the
///     start; otherwise `1 + 2 * parent + side`, where `parent` is `0` for the
///     root or `1 +` the index of the parent in the sequence, tombstones
///     included, and `side` is `0` for left and `1` for right
///   - `liveness:` `ceil(length / 8)` bytes, bit `i` set when element `i` is
///     still in the sequence, least significant bit first
///   - `blobLen: uvarint`
///   - `blob: bytes` — the run values, encoded by the handler
/// - `stampCount: uvarint`
/// - repeated `stampCount` times, by element id from version 2:
///   - `nodeID:` [FugueElementID] bytes
///   - `stamp:` [OperationId.byteLength] bytes
/// - `livenessCount: uvarint`
/// - repeated `livenessCount` times: the same pair
/// - `floor:` [ElementIdFloor]
///
/// The liveness table is a **hole in the layout**, kept so the byte offsets
/// stay put. This build writes it empty and skips it on the way in. It used to
/// carry, per tombstone, the stamp of the command that removed it; nothing ever
/// read one, because a deletion wins over everything, so the table cost more
/// than the elements it described. The bits that say which elements are gone
/// live in each run's `liveness` bitmap, not here.
///
/// A **run** is a stretch of elements, adjacent in sequence order, written by
/// the same peer with consecutive counters, each the right child of the one
/// before. Version 1 does not record the parents: it reads as one chain of
/// right children. A single peer typing into a document produces one run for
/// the whole text, so the ids cost a handful of bytes instead of one id per
/// element.
///
/// Tombstones sit in the runs too, holding the value they were deleted with.
/// An element that leaves the sequence keeps its identity, its place and its
/// content. It also keeps the run whole: a deletion in the middle of one
/// costs a bit of the bitmap rather than a second id.
///
/// The values of a run go out as one blob, framed by the handler that owns
/// them. See `FugueSequenceHandler.encodeRun`.
class FugueSnapshot {
  /// The version this build writes.
  static const int version = 2;

  /// The oldest version this build reads.
  static const int oldestVersion = 1;

  /// Encodes the whole sequence of [tree], tombstones included, plus [floor].
  ///
  /// [encodeRun] turns the values of one run into a blob; it is the inverse
  /// of the `decodeRun` passed to [read].
  static Uint8List write<T>({
    required FugueTree<T> tree,
    required Map<PeerId, int> floor,
    required Uint8List Function(List<T> values) encodeRun,
  }) {
    final runs = FuguePlacements.runsOf(tree);
    final out = BytesBuilder(copy: false)..addByte(version);
    UVarint.write(runs.length, out);

    var run = 0;
    final values = <T>[];
    final live = <bool>[];
    tree.forEachNode((id, value, {required deleted}) {
      values.add(value);
      live.add(!deleted);
      if (values.length < runs[run].length) {
        return;
      }
      out.add(runs[run].startID.toBytes());
      UVarint.write(values.length, out);
      UVarint.write(runs[run].placement, out);
      out.add(packLiveness(live));
      UVarint.writeBytes(encodeRun(values), out);
      values.clear();
      live.clear();
      run += 1;
    });

    _writeStamps(tree.stamps, out);
    // The liveness table is a hole in the layout: empty, and only here so the
    // floor keeps its offset. See the class doc.
    UVarint.write(0, out);

    ElementIdFloor.write(floor, out);
    return out.toBytes();
  }

  static void _writeStamps(
    Map<FugueElementID, OperationId> stamps,
    BytesBuilder out,
  ) {
    UVarint.write(stamps.length, out);
    // Equal states must give equal bytes: `mergeSnapshot` compares them.
    final entries = stamps.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    for (final entry in entries) {
      out
        ..add(entry.key.toBytes())
        ..add(entry.value.toUint8List());
    }
  }

  /// Packs one bit per flag of [live], least significant bit first.
  static Uint8List packLiveness(List<bool> live) {
    final packed = Uint8List((live.length + 7) >> 3);
    for (var i = 0; i < live.length; i += 1) {
      if (live[i]) {
        packed[i >> 3] |= 1 << (i & 7);
      }
    }
    return packed;
  }

  /// Decodes a blob written by [write].
  ///
  /// [decodeRun] must return exactly as many values as the run declares.
  ///
  /// Throws a [FormatException] on a version this build does not read, on a
  /// buffer that ends inside the blob, and on placements that do not give back
  /// the sequence.
  static FugueSnapshotData<T> read<T>(
    Uint8List bytes, {
    required List<T> Function(Uint8List blob, int length) decodeRun,
  }) {
    final head = SnapshotBlob.read(
      bytes,
      min: oldestVersion,
      max: version,
      name: 'Fugue',
    );
    var offset = head.offset;

    final runCountRec = UVarint.read(bytes, offset: offset);
    offset = runCountRec.nextOffset;

    final nodes = <FugueValueNode<T>>[];
    final live = <bool>[];
    final runs = <FuguePlacedRun>[];
    for (var run = 0; run < runCountRec.value; run += 1) {
      final startRec = FugueElementID.readFromBytes(bytes, offset: offset);
      offset = startRec.nextOffset;
      if (startRec.value.isNull) {
        throw const FormatException('Fugue snapshot run without an id');
      }

      final lengthRec = UVarint.read(bytes, offset: offset);
      offset = lengthRec.nextOffset;

      if (head.version >= 2) {
        final placementRec = UVarint.read(bytes, offset: offset);
        offset = placementRec.nextOffset;
        runs.add(
          (
            startID: startRec.value,
            length: lengthRec.value,
            placement: placementRec.value,
          ),
        );
      }

      final livenessBytes = (lengthRec.value + 7) >> 3;
      if (offset + livenessBytes > bytes.length) {
        throw const FormatException('Truncated Fugue snapshot liveness');
      }
      final liveness = Uint8List.sublistView(
        bytes,
        offset,
        offset + livenessBytes,
      );
      offset += livenessBytes;

      final blobRecord = UVarint.readBytes(
        bytes,
        offset: offset,
        what: 'Fugue snapshot run',
      );
      final values = decodeRun(blobRecord.value, lengthRec.value);
      offset = blobRecord.nextOffset;

      if (values.length != lengthRec.value) {
        throw FormatException(
          'Fugue snapshot run declares ${lengthRec.value} elements but '
          'decodes to ${values.length}',
        );
      }

      final start = startRec.value;
      for (var i = 0; i < values.length; i += 1) {
        final id = FugueElementID(start.replicaID, start.counter! + i);
        nodes.add(FugueValueNode<T>(id: id, value: values[i]));
        live.add(liveness[i >> 3] & (1 << (i & 7)) != 0);
      }
    }

    final placements = FuguePlacements.decode(runs);
    final stamps = _readStamps(bytes, offset);
    // A blob from an older build can carry entries here. They are stepped over
    // rather than decoded: the floor comes after them.
    final afterLiveness = _skipStamps(bytes, stamps.nextOffset);

    return FugueSnapshotData<T>(
      nodes: nodes,
      stamps: stamps.value,
      live: live,
      placements: placements,
      floor: ElementIdFloor.read(bytes, offset: afterLiveness),
    );
  }

  /// The offset just past the stamp table starting at [offset], without
  /// building it. The ids are variable-width, so they are still parsed.
  static int _skipStamps(Uint8List bytes, int offset) {
    final countRec = UVarint.read(bytes, offset: offset);
    var cursor = countRec.nextOffset;
    for (var i = 0; i < countRec.value; i += 1) {
      cursor = FugueElementID.readFromBytes(bytes, offset: cursor).nextOffset +
          OperationId.byteLength;
    }
    return cursor;
  }

  static _StampsReadResult _readStamps(Uint8List bytes, int offset) {
    final countRec = UVarint.read(bytes, offset: offset);
    var cursor = countRec.nextOffset;

    final stamps = <FugueElementID, OperationId>{};
    for (var i = 0; i < countRec.value; i += 1) {
      final idRec = FugueElementID.readFromBytes(bytes, offset: cursor);
      cursor = idRec.nextOffset;
      stamps[idRec.value] = OperationId.readFromBytes(bytes, offset: cursor);
      cursor += OperationId.byteLength;
    }
    return _StampsReadResult(stamps, cursor);
  }
}

/// A decoded stamp table and where it ends.
class _StampsReadResult {
  const _StampsReadResult(this.value, this.nextOffset);

  final Map<FugueElementID, OperationId> value;
  final int nextOffset;
}
