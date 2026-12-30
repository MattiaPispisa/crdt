// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:collection';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf/src/algorithm/fugue/tree.dart';
import 'package:crdt_lf/src/algorithm/fugue/value_node.dart';
import 'package:crdt_lf/src/handler/fugue/element_id_floor.dart';
import 'package:crdt_lf/src/handler/fugue/fugue_cache.dart';
import 'package:crdt_lf/src/handler/fugue/fugue_delta.dart';
import 'package:crdt_lf/src/handler/fugue/fugue_placements.dart';
import 'package:crdt_lf/src/handler/fugue/fugue_restore_runs.dart';
import 'package:crdt_lf/src/handler/fugue/fugue_snapshot.dart';
import 'package:hlc_dart/hlc_dart.dart';

part 'operation.dart';

/// # CRDT List with Fugue implementation and movable elements
///
/// A list CRDT that supports `insert`, `delete`, `update` **and** an explicit
/// `move` operation that preserves the identity of the moved element across
/// concurrent reorderings (see Kleppmann, [Moving Elements in List CRDTs](https://martin.kleppmann.com/2020/04/27/papoc-list-move.html)).
///
/// {@template crdt_fugue_movable_list_handler_algorithm}
/// ## Algorithm
/// Conflict resolution combines:
/// - the Fugue algorithm ([The Art of the Fugue: Minimizing Interleaving in Collaborative Text Editing](https://arxiv.org/abs/2305.00583)) to minimize interleaving;
/// - a **last-writer-wins register** on [OperationId] for the value and
///   for the "current position" of each element. Concurrent moves of the same
///   element converge to a single winning destination instead of duplicating
///   the element, and so do concurrent updates of its value.
/// {@endtemplate}
///
/// ## Identities and positions
/// Every element has a stable [FugueElementID] **identity** assigned at
/// `insert` time (never change). Subsequent `move`/`update`/`delete` operations reference
/// that identity. Each successful `move` allocates a fresh position id that is
/// inserted into the underlying [FugueTree] via the standard Fugue insertion
/// rules; older positions are not removed from the tree but become "orphaned"
/// (their slot is filtered out because the identity now points elsewhere).
///
/// ## Example
/// ```dart
/// final doc = CRDTDocument();
/// final list = CRDTFugueMovableListHandler<String>(doc, 'todos')
///   ..insert(0, 'buy milk')
///   ..insert(1, 'water plants')
///   ..insert(2, 'phone joe')
///   ..move(2, 0);
/// print(list.value); // ['phone joe', 'buy milk', 'water plants']
/// ```
base class CRDTFugueMovableListHandler<T>
    extends Handler<FugueMovableListState<T>>
    with
        RebuiltIdentities<FugueElementID>,
        FugueCache<FugueMovableListState<T>>,
        DeltaProvider<List<T>, SequenceDelta<T>> {
  /// Creates a movable list handler bound to [doc] with the given [id].
  ///
  /// [valueCodec] is an optional codec for encoding/decoding `T` values to
  /// bytes; default is [JsonValueCodec].
  ///
  /// [handlerType] names the **kind** of handler this is.
  /// {@macro handler_type_tag}
  CRDTFugueMovableListHandler(
    BaseCRDTDocument doc,
    String id, {
    required String handlerType,
    ValueCodec<T>? valueCodec,
  }) : this.fromSpec(
          doc,
          id,
          spec: spec<T>(handlerType, valueCodec: valueCodec),
          valueCodec: valueCodec,
        );

  /// {@macro handler_from_spec}
  CRDTFugueMovableListHandler.fromSpec(
    super.doc,
    String id, {
    required super.spec,
    ValueCodec<T>? valueCodec,
  })  : _id = id,
        _valueCodec = valueCodec ?? JsonValueCodec<T>();

  final String _id;
  final ValueCodec<T> _valueCodec;

  @override
  String get id => _id;

  @override
  late final OperationDecoders operationDecoders = {
    OperationType.kindInsert: (body) =>
        _MovableListInsertOperation<T>.fromBodyBytes(this, body),
    OperationType.kindMove: (body) =>
        _MovableListMoveOperation<T>.fromBodyBytes(this, body),
    OperationType.kindUpdate: (body) =>
        _MovableListUpdateOperation<T>.fromBodyBytes(this, body),
    OperationType.kindDelete: (body) =>
        _MovableListDeleteOperation<T>.fromBodyBytes(this, body),
  };

  /// `insert` seeds the two last-writer-wins clocks of an element, and
  /// `move` and `update` race against them, so all three carry a stamp.
  /// `delete` does not: it wins over everything.
  @override
  late final OperationType insertType = OperationType.insert(
    this,
    stamped: true,
  );

  @override
  late final OperationType moveType = OperationType.move(this, stamped: true);

  @override
  late final OperationType updateType = OperationType.update(
    this,
    stamped: true,
  );

  @override
  bool get stateIsOrderIndependent => true;

  /// The current list.
  ///
  /// {@macro collection_value}
  ///
  /// {@macro fixed_value}
  @override
  List<T> get value => cachedOrComputedState().value;

  /// Returns the length of the list.
  int get length => value.length;

  /// Returns the element at the given visible [index].
  T operator [](int index) => value[index];

  /// Inserts [value] at the visible position [index].
  void insert(int index, T value) {
    insertAll(index, [value]);
  }

  /// Inserts all [values] starting at the visible position [index].
  ///
  /// The inserted run is kept contiguous: a concurrent edit at the same
  /// position never interleaves with these elements (the Fugue property).
  void insertAll(int index, Iterable<T> values) {
    final state = cachedOrComputedState();
    final visible = state.visiblePositions;

    final leftOrigin =
        index <= 0 ? FugueElementID.nullID() : visible[index - 1];
    final rightOrigin =
        index >= visible.length ? FugueElementID.nullID() : visible[index];

    final items = <_MovableListInsertItem<T>>[];
    for (final value in values) {
      items.add(
        _MovableListInsertItem<T>(
          identityID: FugueElementID(doc.peerId, nextCounter()),
          positionID: FugueElementID(doc.peerId, nextCounter()),
          value: value,
        ),
      );
    }
    if (items.isEmpty) {
      return;
    }

    doc.registerOperation(
      _MovableListInsertOperation<T>.fromHandler(
        this,
        leftOrigin: leftOrigin,
        rightOrigin: rightOrigin,
        items: items,
      ),
    );
  }

  /// Moves the element currently at visible position [from] so that, after
  /// the move, it appears at visible position [to].
  ///
  /// Indexes are interpreted in the **visible** list (no-op slots are skipped).
  /// Negative `from`, `from` out of range or `from == to` is a no-op.
  ///
  /// Range move is not supported, is an open problem [paper §4: open problem]((https://martin.kleppmann.com/2020/04/27/papoc-list-move.html))
  void move(int from, int to) {
    if (from == to) {
      return;
    }
    final state = cachedOrComputedState();
    final visible = state.visiblePositions;
    if (from < 0 || from >= visible.length) {
      return;
    }

    // Lift the moving slot out and compute origins on the resulting list.
    final movingPosition = visible[from];
    final identityID = _identityForPosition(state, movingPosition);
    if (identityID == null) {
      return;
    }

    final filtered = [...visible]..removeAt(from);
    final clampedTo = to.clamp(0, filtered.length);
    final leftOrigin =
        clampedTo == 0 ? FugueElementID.nullID() : filtered[clampedTo - 1];
    final rightOrigin = clampedTo >= filtered.length
        ? FugueElementID.nullID()
        : filtered[clampedTo];

    final newPositionID = FugueElementID(doc.peerId, nextCounter());

    doc.registerOperation(
      _MovableListMoveOperation<T>.fromHandler(
        this,
        identityID: identityID,
        newPositionID: newPositionID,
        leftOrigin: leftOrigin,
        rightOrigin: rightOrigin,
      ),
    );
  }

  /// Overwrites the value of the element at visible position [index], keeping
  /// the identity of that element.
  ///
  /// Two peers updating the same element converge on one of the two values
  /// instead of keeping both, and the element keeps its place in the list. An
  /// update loses against a concurrent deletion of the same element, and does
  /// nothing when [index] is out of range.
  ///
  /// The winner is the greater [OperationId]: clock first, peer second.
  void update(int index, T value) {
    final identity = _identityAtVisibleIndex(index);
    if (identity == null) {
      return;
    }

    doc.registerOperation(
      _MovableListUpdateOperation<T>.fromHandler(
        this,
        items: [_MovableListUpdateItem<T>(identityID: identity, value: value)],
      ),
    );
  }

  /// Deletes [count] elements starting at visible position [index].
  void delete(int index, [int count = 1]) {
    if (count <= 0) {
      return;
    }
    final state = cachedOrComputedState();
    final visible = state.visiblePositions;
    if (index < 0 || index >= visible.length) {
      return;
    }

    // Collect identities first, so we delete by identity (stable) instead of
    // by visible index (which would drift as items go away).
    final actualCount =
        index + count > visible.length ? visible.length - index : count;
    final items = <_MovableListDeleteItem>[];
    for (var i = 0; i < actualCount; i += 1) {
      final identity = _identityForPosition(state, visible[index + i]);
      if (identity != null) {
        items.add(_MovableListDeleteItem(identityID: identity));
      }
    }
    if (items.isEmpty) {
      return;
    }

    doc.registerOperation(
      _MovableListDeleteOperation<T>.fromHandler(
        this,
        items: items,
      ),
    );
  }

  /// Every operation of this handler names identities, and an element keeps
  /// its value once deleted, so all four kinds invert exactly.
  @override
  bool get invertible => true;

  @override
  List<Operation> invert(Operation operation) {
    final state = cachedOrComputedState();

    if (operation is _MovableListInsertOperation<T>) {
      // Take out the very identities it puts in.
      final items = [
        for (final item in operation.items)
          _MovableListDeleteItem(identityID: item.identityID),
      ];
      return items.isEmpty
          ? const []
          : [_MovableListDeleteOperation<T>.fromHandler(this, items: items)];
    }

    if (operation is _MovableListDeleteOperation<T>) {
      return _invertDelete(state, operation);
    }

    if (operation is _MovableListUpdateOperation<T>) {
      final items = <_MovableListUpdateItem<T>>[];
      for (final item in operation.items) {
        final element = state._elements[item.identityID];
        // An update of an element that is gone changes nothing anyone sees.
        if (element != null && !element.deleted) {
          items.add(
            _MovableListUpdateItem<T>(
              identityID: item.identityID,
              value: element.value,
            ),
          );
        }
      }
      return items.isEmpty
          ? const []
          : [_MovableListUpdateOperation<T>.fromHandler(this, items: items)];
    }

    if (operation is _MovableListMoveOperation<T>) {
      final element = state._elements[operation.identityID];
      if (element == null || element.deleted) {
        return const [];
      }
      // Put the identity back beside the slot it holds now. That slot is
      // orphaned by the move, so it is invisible and cannot shift the result.
      final wasAt = element.position;
      return [
        _MovableListMoveOperation<T>.fromHandler(
          this,
          identityID: operation.identityID,
          newPositionID: FugueElementID(doc.peerId, nextCounter()),
          leftOrigin: wasAt,
          rightOrigin: state._tree.findNextNode(wasAt),
        ),
      ];
    }

    return const [];
  }

  /// The inserts that put back what [operation] is about to take out.
  ///
  /// One insert per block, cut by [fugueRestoreRuns] over the **slots** the
  /// elements hold: a slot stays in the tree once its element is deleted, so
  /// the block lands back where it was taken from.
  ///
  /// They come back under new identities: a deleted element cannot be brought
  /// back to life. [prepareInverse] follows them.
  List<Operation> _invertDelete(
    FugueMovableListState<T> state,
    _MovableListDeleteOperation<T> operation,
  ) {
    final runs = fugueRestoreRuns<FugueElementID, T>(
      ids: [for (final item in operation.items) item.identityID],
      // An element that is gone already is not moved by this delete, so
      // nothing puts it back.
      probe: (identityID) {
        final element = state._elements[identityID];
        if (element == null || element.deleted) {
          return null;
        }
        return (anchor: element.position, value: element.value);
      },
      nextNode: state._tree.findNextNode,
    );

    final inverses = <Operation>[];
    for (final run in runs) {
      final insert = _MovableListInsertOperation<T>.fromHandler(
        this,
        leftOrigin: run.leftOrigin,
        rightOrigin: run.rightOrigin,
        items: [
          for (final item in run.items)
            _MovableListInsertItem<T>(
              identityID: FugueElementID(doc.peerId, nextCounter()),
              positionID: FugueElementID(doc.peerId, nextCounter()),
              value: item.value,
            ),
        ],
      );
      noteRestores(insert, [for (final item in run.items) item.was]);
      inverses.add(insert);
    }
    return inverses;
  }

  @override
  Operation prepareInverse(Operation operation) {
    if (operation is _MovableListInsertOperation<T>) {
      // The undo is happening: from here on, the identities this puts in stand
      // for the ones it puts back. Does nothing for an insert that puts
      // nothing back.
      commitRestores(
        operation,
        [for (final item in operation.items) item.identityID],
      );
      return operation;
    }

    if (operation is _MovableListDeleteOperation<T>) {
      // Take out the whole chain: the identity the inverse names, and every
      // identity that has stood for it since. Deleting one twice costs
      // nothing, so naming them all is safe.
      final identityIDs = expandChains(
        [for (final item in operation.items) item.identityID],
      );
      return identityIDs == null
          ? operation
          : _MovableListDeleteOperation<T>.fromHandler(
              this,
              items: [
                for (final identityID in identityIDs)
                  _MovableListDeleteItem(identityID: identityID),
              ],
            );
    }

    if (operation is _MovableListUpdateOperation<T>) {
      final items = operation.items;
      final identityIDs =
          latestOfAll([for (final item in items) item.identityID]);
      return identityIDs == null
          ? operation
          : _MovableListUpdateOperation<T>.fromHandler(
              this,
              items: [
                for (var i = 0; i < items.length; i += 1)
                  _MovableListUpdateItem<T>(
                    identityID: identityIDs[i],
                    value: items[i].value,
                  ),
              ],
            );
    }

    if (operation is _MovableListMoveOperation<T>) {
      final identityID = latestOf(operation.identityID);
      if (identityID == operation.identityID) {
        return operation;
      }
      return _MovableListMoveOperation<T>.fromHandler(
        this,
        identityID: identityID,
        newPositionID: FugueElementID(doc.peerId, nextCounter()),
        leftOrigin: operation.leftOrigin,
        rightOrigin: operation.rightOrigin,
      );
    }

    return operation;
  }

  // --- Internal helpers ---------------------------------------------------

  /// Returns the identity living at the visible [index], or `null` if the
  /// index is out of range.
  FugueElementID? _identityAtVisibleIndex(int index) {
    final state = cachedOrComputedState();
    final visible = state.visiblePositions;
    if (index < 0 || index >= visible.length) {
      return null;
    }
    return _identityForPosition(state, visible[index]);
  }

  /// Resolves the identity currently bound to [positionID] in [state].
  FugueElementID? _identityForPosition(
    FugueMovableListState<T> state,
    FugueElementID positionID,
  ) {
    for (final node in state._tree.nodes()) {
      if (node.id == positionID) {
        return node.value;
      }
    }
    return null;
  }

  @override
  Iterable<FugueElementID> knownElementIds() sync* {
    // Identities and positions allocated for this peer must all be considered
    // when seeding the counter, otherwise we could re-issue an id already in
    // use.
    final seed = _readSnapshot();
    if (seed != null) {
      yield* seed.slots.map((slot) => slot.id);
      yield* seed.elements.keys;
    }
    for (final op in operations()) {
      if (op is _MovableListInsertOperation<T>) {
        for (final item in op.items) {
          yield item.identityID;
          yield item.positionID;
        }
      } else if (op is _MovableListMoveOperation<T>) {
        yield op.newPositionID;
      }
    }
  }

  @override
  FugueMovableListState<T> computeState() {
    final state = FugueMovableListState<T>.empty();

    final seed = _readSnapshot();
    if (seed != null) {
      state._elements.addAll(seed.elements);
      state._tree.bulkSeed(
        seed.slots,
        const {},
        placements: seed.placements,
      );
    }

    for (final operation in operations()) {
      applyOperation(state, operation);
    }
    return state;
  }

  @override
  void applyOperation(
    FugueMovableListState<T> state,
    Operation operation, {
    DeltaSink<Object?>? sink,
  }) {
    // The visible order is a projection of the tree through the identity map,
    // so nothing the tree reports describes it. Reading it either side of the
    // apply is what makes a `move` recognisable as a move instead of a delete
    // and an insert. Two walks, and only for a watched handler.
    // Both come out of one walk, and both survive the [_markDirty] below: the
    // state builds fresh lists rather than editing these, so holding on to
    // them is free.
    final beforeIds = sink == null ? null : state.visibleIdentities();
    final beforeValues = sink == null ? null : state.value;

    if (operation is _MovableListInsertOperation<T>) {
      // Slots into the Fugue tree (handled by the tree's chained insert);
      // identities into the elements map (first-write-wins on (peer, counter),
      // since counters are unique per peer).
      state._tree.iterableInsertChain(
        leftOrigin: operation.leftOrigin,
        rightOrigin: operation.rightOrigin,
        nodes: operation.items.map(
          (item) => FugueValueNode<FugueElementID>(
            id: item.positionID,
            value: item.identityID,
          ),
        ),
      );
      for (final item in operation.items) {
        state._elements.putIfAbsent(
          item.identityID,
          () => _MovableElement<T>(
            value: item.value,
            // The insert's own stamp, not a zero clock: any later move or
            // update has to have observed this insert, so it always carries a
            // greater stamp. Seeding with a real one keeps the peer in the
            // record, which is what settles a tie.
            valueStamp: operation.stamp!,
            position: item.positionID,
            positionStamp: operation.stamp!,
            deleted: false,
          ),
        );
      }
    } else if (operation is _MovableListMoveOperation<T>) {
      state._tree.insert(
        newID: operation.newPositionID,
        value: operation.identityID,
        leftOrigin: operation.leftOrigin,
        rightOrigin: operation.rightOrigin,
      );
      final element = state._elements[operation.identityID];
      if (element != null) {
        // `compareTo`, not `happenedAfter`: two moves sharing a clock are
        // ordered by peer instead of leaving both sides refusing to move,
        // which used to make the winner depend on the arrival order.
        if (operation.stamp!.compareTo(element.positionStamp) > 0) {
          element
            ..position = operation.newPositionID
            ..positionStamp = operation.stamp!;
        }
      }
    } else if (operation is _MovableListUpdateOperation<T>) {
      for (final item in operation.items) {
        final element = state._elements[item.identityID];
        if (element != null) {
          // Last writer wins, with the peer settling an identical clock.
          if (operation.stamp!.compareTo(element.valueStamp) > 0) {
            element
              ..value = item.value
              ..valueStamp = operation.stamp!;
          }
        }
      }
    } else if (operation is _MovableListDeleteOperation<T>) {
      for (final item in operation.items) {
        final element = state._elements[item.identityID];
        if (element != null) {
          element.deleted = true;
        }
      }
    }
    state._markDirty();

    if (sink != null) {
      sink.add(
        _deltaOf(
          state,
          operation,
          beforeIds: beforeIds!,
          beforeValues: beforeValues!,
        ),
      );
    }
  }

  /// What [operation] did to the list anyone can see.
  ///
  /// Derived from the visible order either side of the apply, not from the
  /// tree: a `move` leaves the old slot in place and puts a new one in, and a
  /// `delete` or an `update` never touches the tree at all.
  SequenceDelta<T> _deltaOf(
    FugueMovableListState<T> state,
    Operation operation, {
    required List<FugueElementID> beforeIds,
    required List<T> beforeValues,
  }) {
    final afterIds = state.visibleIdentities();
    final afterValues = state.value;

    // Lazily: an insert never asks where anything used to be.
    late final placeBefore = <FugueElementID, int>{
      for (var i = 0; i < beforeIds.length; i++) beforeIds[i]: i,
    };

    if (operation is _MovableListInsertOperation<T>) {
      if (operation.items.isEmpty) {
        return SequenceDelta<T>.empty();
      }
      final first = operation.items.first.identityID;
      final at = afterIds.indexOf(first);
      return fugueInsertAtDelta<T>(
        at,
        operation.items.map((item) => item.value).toList(),
      );
    }

    if (operation is _MovableListMoveOperation<T>) {
      final from = placeBefore[operation.identityID];
      final to = afterIds.indexOf(operation.identityID);
      // A move that lost the last-writer-wins comparison, or that asked for
      // the place the element already had, moves nothing.
      if (from == null || to < 0 || from == to) {
        return SequenceDelta<T>.empty();
      }
      return SequenceDelta<T>([SeqMove<T>(from: from, to: to)]);
    }

    if (operation is _MovableListDeleteOperation<T>) {
      final places = <int>{};
      for (final item in operation.items) {
        final at = placeBefore[item.identityID];
        if (at != null) {
          places.add(at);
        }
      }
      return fugueDeleteDelta<T>(places.toList()..sort());
    }

    if (operation is _MovableListUpdateOperation<T>) {
      final entries = <(int, T)>[];
      for (final item in operation.items) {
        final at = placeBefore[item.identityID];
        // An update that lost the comparison leaves the value as it was.
        if (at != null && beforeValues[at] != afterValues[at]) {
          entries.add((at, afterValues[at]));
        }
      }
      return fugueReplaceDelta<T>(entries);
    }

    return SequenceDelta<T>.empty();
  }

  /// {@macro generic_handler_spec}
  static HandlerSpec<CRDTFugueMovableListHandler<T>> spec<T>(
    String type, {
    ValueCodec<T>? valueCodec,
  }) =>
      HandlerSpec<CRDTFugueMovableListHandler<T>>(
        type,
        (doc, id) => CRDTFugueMovableListHandler<T>(
          doc,
          id,
          handlerType: type,
          valueCodec: valueCodec,
        ),
        formats: _formats,
      );

  /// What this build reads for this handler type.
  static const HandlerFormats _formats = HandlerFormats(
    operationKinds: {
      OperationType.kindInsert,
      OperationType.kindMove,
      OperationType.kindUpdate,
      OperationType.kindDelete,
    },
    blobVersions: BlobVersionRange(_firstBlobVersion, _blobVersion),
  );

  /// The version [getSnapshotState] writes at the head of its blob.
  static const int _blobVersion = 2;

  static const int _firstBlobVersion = 1;

  @override
  int get snapshotBlobVersion => _blobVersion;

  @override
  int get minReadableSnapshotBlobVersion => _firstBlobVersion;

  /// Snapshot layout:
  /// - version: u8
  /// - peerCount: uvarint
  /// - repeated `peerCount` times: [PeerId] bytes, in ascending order, each
  ///   peer that a slot, an identity or a stamp below names
  /// - runCount: uvarint
  /// - repeated `runCount` times, over every slot of the tree in order:
  ///   - startID: the id of the first slot
  ///   - length: uvarint
  ///   - placement: uvarint, where the first slot hangs; see [FugueSnapshot]
  ///   - visibility: `ceil(length / 8)` bytes, bit `i` set when slot `i` holds
  ///     a visible element, least significant bit first
  ///   - for each visible slot of the run:
  ///     - identityID
  ///     - positionStamp
  ///     - valueStamp
  ///     - valueLen: uvarint
  ///     - value: [ValueCodec] bytes
  /// - floor: [ElementIdFloor]
  ///
  /// An id is `peerIndex: uvarint`, the index of its peer in the table, then
  /// `counter: uvarint`. A stamp is `peerIndex: uvarint`, then the 8 bytes of
  /// its [HybridLogicalClock].
  ///
  /// A hidden slot, left by a move or by a deleted element, keeps only its
  /// place in the tree.
  ///
  /// Version 1 has no peer table and holds the visible elements only: a count,
  /// then per element the identity, the slot id and the last four fields above.
  /// Its ids are [FugueElementID] bytes and its stamps [OperationId] bytes. It
  /// reads as one chain of right children.
  @override
  Uint8List getSnapshotState() {
    final state = cachedOrComputedState();
    final runs = FuguePlacements.runsOf(state._tree);
    final named = {for (final run in runs) run.startID.replicaID};
    for (final identityID in state.visibleIdentities()) {
      final element = state._elements[identityID]!;
      named
        ..add(identityID.replicaID)
        ..add(element.positionStamp.peerId)
        ..add(element.valueStamp.peerId);
    }
    final peers = _PeerTable(named);
    final out = snapshotHeader();
    peers.write(out);
    UVarint.write(runs.length, out);

    var run = 0;
    final visible = <bool>[];
    final elements = BytesBuilder(copy: false);
    state._tree.forEachNode((slotID, identityID, {required deleted}) {
      final element = state._elementAt(slotID, identityID);
      visible.add(element != null);
      if (element != null) {
        peers
          ..writeID(identityID, elements)
          ..writeStamp(element.positionStamp, elements)
          ..writeStamp(element.valueStamp, elements);
        UVarint.writeBytes(_valueCodec.encode(element.value), elements);
      }
      if (visible.length < runs[run].length) {
        return;
      }
      peers.writeID(runs[run].startID, out);
      UVarint.write(visible.length, out);
      UVarint.write(runs[run].placement, out);
      out
        ..add(FugueSnapshot.packLiveness(visible))
        ..add(elements.takeBytes());
      visible.clear();
      run += 1;
    });

    ElementIdFloor.write(elementIdFloorForSnapshot(), out);
    return out.toBytes();
  }

  /// Decodes the last snapshot, or returns `null` when there is none.
  ///
  /// Also seeds the element id floor from the snapshot trailer, so counters
  /// spent on identities that were deleted and pruned are never reissued.
  _MovableListSeed<T>? _readSnapshot() {
    final snapshot = lastSnapshot();
    if (snapshot == null) {
      return null;
    }

    final header = readSnapshotHeader(snapshot);
    var offset = header.offset;

    int readCount() {
      final record = UVarint.read(snapshot, offset: offset);
      offset = record.nextOffset;
      return record.value;
    }

    final peers = <PeerId>[];
    if (header.version >= 2) {
      final peerCount = readCount();
      for (var i = 0; i < peerCount; i += 1) {
        if (offset + 16 > snapshot.length) {
          throw const FormatException('Truncated movable list peers');
        }
        final peer = PeerId.fromUint8List(snapshot, offset: offset);
        offset += 16;
        if (peers.isNotEmpty && peers.last.compareTo(peer) >= 0) {
          throw const FormatException('Movable list peers out of order');
        }
        peers.add(peer);
      }
    }

    PeerId readPeer() {
      final index = readCount();
      if (index >= peers.length) {
        throw const FormatException('Movable list peer outside the table');
      }
      return peers[index];
    }

    FugueElementID readID() {
      if (header.version >= 2) {
        final peer = readPeer();
        return FugueElementID(peer, readCount());
      }
      final record = FugueElementID.readFromBytes(snapshot, offset: offset);
      offset = record.nextOffset;
      if (record.value.isNull) {
        throw const FormatException('Movable list snapshot with a null id');
      }
      return record.value;
    }

    OperationId readStamp() {
      if (header.version >= 2) {
        final peer = readPeer();
        if (offset + 8 > snapshot.length) {
          throw const FormatException('Truncated movable list stamp');
        }
        final hlc = HybridLogicalClock.fromUint8List(snapshot, offset: offset);
        offset += 8;
        return OperationId(peer, hlc);
      }
      final stamp = OperationId.readFromBytes(snapshot, offset: offset);
      offset += OperationId.byteLength;
      return stamp;
    }

    final runs = <FuguePlacedRun>[];
    final slots = <FugueValueNode<FugueElementID>>[];
    final elements = <FugueElementID, _MovableElement<T>>{};

    void readElement(FugueElementID identityID, FugueElementID slotID) {
      final positionStamp = readStamp();
      final valueStamp = readStamp();
      final valueRecord = UVarint.readBytes(
        snapshot,
        offset: offset,
        what: 'movable list snapshot value',
      );
      offset = valueRecord.nextOffset;

      if (elements.containsKey(identityID)) {
        throw const FormatException('Movable list identity repeated');
      }
      elements[identityID] = _MovableElement<T>(
        value: _valueCodec.decode(valueRecord.value),
        valueStamp: valueStamp,
        position: slotID,
        positionStamp: positionStamp,
        deleted: false,
      );
      slots.add(FugueValueNode(id: slotID, value: identityID));
    }

    final runCount = readCount();
    for (var run = 0; run < runCount; run += 1) {
      if (header.version < 2) {
        final identityID = readID();
        final slotID = readID();
        runs.add((startID: slotID, length: 1, placement: 0));
        readElement(identityID, slotID);
        continue;
      }

      final startID = readID();
      final length = readCount();
      runs.add((startID: startID, length: length, placement: readCount()));

      final visibility = offset;
      offset += (length + 7) ~/ 8;
      if (offset > snapshot.length) {
        throw const FormatException('Truncated movable list visibility');
      }
      for (var i = 0; i < length; i += 1) {
        final slotID = FugueElementID(startID.replicaID, startID.counter! + i);
        if (snapshot[visibility + (i >> 3)] & (1 << (i & 7)) != 0) {
          readElement(readID(), slotID);
        } else {
          slots.add(
            FugueValueNode(id: slotID, value: FugueElementID.nullID()),
          );
        }
      }
    }

    final placements = FuguePlacements.decode(runs);
    seedElementIdFloor(ElementIdFloor.read(snapshot, offset: offset));
    return (slots: slots, elements: elements, placements: placements);
  }

  @override
  List<T> applyDelta(List<T> base, SequenceDelta<T> delta) => delta.apply(base);

  @override
  String toString() {
    return 'CRDTFugueMovableList($id, $value)';
  }
}

class _PeerTable {
  _PeerTable(Set<PeerId> peers) : _peers = peers.toList()..sort() {
    for (var i = 0; i < _peers.length; i += 1) {
      _indexes[_peers[i]] = i;
    }
  }

  final List<PeerId> _peers;
  final Map<PeerId, int> _indexes = {};

  void write(BytesBuilder out) {
    UVarint.write(_peers.length, out);
    for (final peer in _peers) {
      out.add(peer.toUint8List());
    }
  }

  void writeID(FugueElementID id, BytesBuilder out) {
    UVarint.write(_indexes[id.replicaID]!, out);
    UVarint.write(id.counter!, out);
  }

  void writeStamp(OperationId stamp, BytesBuilder out) {
    UVarint.write(_indexes[stamp.peerId]!, out);
    out.add(stamp.hlc.toUint8List());
  }
}

typedef _MovableListSeed<T> = ({
  List<FugueValueNode<FugueElementID>> slots,
  Map<FugueElementID, _MovableElement<T>> elements,
  List<FuguePlacement> placements,
});

/// State of a [CRDTFugueMovableListHandler].
///
/// Holds two pieces:
/// - a [FugueTree] of `FugueElementID` slots: each tree node represents a
///   position in the document, and the node's value is the **identity** that
///   "lives at" that position. The tree provides the interleaving-aware total
///   order from the Fugue algorithm.
/// - a `Map<identityID, MovableElement>` keyed by stable element identity,
///   carrying the LWW value and LWW current position of each element.
///
/// The visible list is the result of walking the tree in traversal order and
/// keeping only the slots whose identity still points back to them (i.e. the
/// LWW-winning position of the identity) and whose identity has not been
/// deleted.
class FugueMovableListState<T> {
  FugueMovableListState._({
    required FugueTree<FugueElementID> tree,
    required Map<FugueElementID, _MovableElement<T>> elements,
  })  : _tree = tree,
        _elements = elements;

  /// Creates an empty state.
  factory FugueMovableListState.empty() {
    return FugueMovableListState<T>._(
      tree: FugueTree<FugueElementID>.empty(),
      elements: <FugueElementID, _MovableElement<T>>{},
    );
  }

  final FugueTree<FugueElementID> _tree;
  final Map<FugueElementID, _MovableElement<T>> _elements;

  /// rebuilt (lazy) after every applyOperation
  List<T>? _cachedValues;

  /// rebuilt (lazy) after every applyOperation
  List<FugueElementID>? _cachedVisiblePositions;

  /// rebuilt (lazy) after every applyOperation
  List<FugueElementID>? _cachedIdentities;

  void _markDirty() {
    _cachedValues = null;
    _cachedVisiblePositions = null;
    _cachedIdentities = null;
  }

  /// The element [slotID] shows, or `null` when the slot is hidden: its
  /// [identityID] is deleted, or has moved to another slot.
  _MovableElement<T>? _elementAt(
    FugueElementID slotID,
    FugueElementID identityID,
  ) {
    final element = _elements[identityID];
    return element == null || element.deleted || element.position != slotID
        ? null
        : element;
  }

  void _resolveVisible() {
    if (_cachedValues != null &&
        _cachedVisiblePositions != null &&
        _cachedIdentities != null) {
      return;
    }

    final values = <T>[];
    final positions = <FugueElementID>[];
    final identities = <FugueElementID>[];
    for (final node in _tree.nodes()) {
      final identity = node.value;
      final element = _elementAt(node.id, identity);
      if (element == null) {
        continue;
      }
      values.add(element.value);
      positions.add(node.id);
      identities.add(identity);
    }
    _cachedValues = UnmodifiableListView(values);
    _cachedVisiblePositions = positions;
    _cachedIdentities = identities;
  }

  /// Returns the public list value.
  List<T> get value {
    _resolveVisible();
    return _cachedValues!;
  }

  /// The identity of every visible element, in order.
  ///
  /// It comes out of the same walk that resolves [value], so a watched handler
  /// pays one traversal per operation rather than one for the values and
  /// another for the identities.
  ///
  /// The list is rebuilt from scratch whenever the state moves, so a caller
  /// that keeps a reference keeps the order as it was — which is what makes
  /// "before" and "after" comparable without copying either one.
  List<FugueElementID> visibleIdentities() {
    _resolveVisible();
    return _cachedIdentities!;
  }

  /// Returns the visible positions in traversal order.
  List<FugueElementID> get visiblePositions {
    _resolveVisible();
    return _cachedVisiblePositions!;
  }
}

/// Per-identity state in a [CRDTFugueMovableListHandler].
class _MovableElement<T> {
  _MovableElement({
    required this.value,
    required this.valueStamp,
    required this.position,
    required this.positionStamp,
    required this.deleted,
  });

  /// The value currently associated with this identity, picked by LWW on
  /// concurrent `update` operations.
  T value;

  /// The stamp of the write that put [value] here.
  ///
  /// A stamp rather than a clock: two peers can write in the same tick, and
  /// the peer is what settles which of the two wins on both of them.
  OperationId valueStamp;

  /// The position currently associated with this identity, picked by LWW on
  /// concurrent `move`/`insert` operations.
  FugueElementID position;

  /// The stamp of the write that put this identity at [position].
  OperationId positionStamp;

  /// Whether this identity has been deleted.
  bool deleted;
}
