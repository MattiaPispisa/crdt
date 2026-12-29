// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:test/test.dart';

void main() {
  group('DAG', () {
    late DAG dag;
    late PeerId author;
    late OperationId id1;
    late OperationId id2;
    late OperationId id3;
    late OperationId id4;

    setUp(() {
      dag = DAG.empty();
      author = PeerId.generate();

      final hlc1 = HybridLogicalClock(l: 1, c: 1);
      final hlc2 = HybridLogicalClock(l: 1, c: 2);
      final hlc3 = HybridLogicalClock(l: 1, c: 3);
      final hlc4 = HybridLogicalClock(l: 1, c: 4);

      id1 = OperationId(author, hlc1);
      id2 = OperationId(author, hlc2);
      id3 = OperationId(author, hlc3);
      id4 = OperationId(author, hlc4);
    });

    test('empty constructor creates empty DAG', () {
      expect(dag.nodeCount, equals(0));
      expect(dag.frontiers, isEmpty);
    });

    test('a DAG built from nodes derives its version vector from them', () {
      // The constructor is public and takes the nodes ready-made. Its version
      // vector cannot come from anywhere else, so it has to be the newest
      // clock per peer, not the last one iterated.
      final other = PeerId.generate();
      final otherId = OperationId(other, HybridLogicalClock(l: 1, c: 9));
      final built = DAG(
        nodes: {
          id1: DAGNode(id1),
          // Deliberately not in clock order: the newest must win, not the last.
          id3: DAGNode(id3, parents: {id1}),
          id2: DAGNode(id2, parents: {id1}),
          otherId: DAGNode(otherId),
        },
        frontiers: Frontiers(),
      );

      expect(built.versionVector[author], equals(id3.hlc));
      expect(built.versionVector[other], equals(otherId.hlc));
    });

    test('addNode adds a root node', () {
      dag.addNode(id1, {});
      expect(dag.nodeCount, equals(1));
      expect(dag.containsNode(id1), isTrue);
      expect(dag.frontiers, equals({id1}));
    });

    test('addNode adds a node with dependencies', () {
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1})
        ..addNode(id3, {id2});

      expect(dag.nodeCount, equals(3));
      expect(dag.containsNode(id1), isTrue);
      expect(dag.containsNode(id2), isTrue);
      expect(dag.containsNode(id3), isTrue);
      expect(dag.frontiers, equals({id3}));
    });

    test('addNode throws when adding duplicate node', () {
      dag.addNode(id1, {});
      expect(
        () => dag.addNode(id1, {}),
        throwsA(isA<DuplicateNodeException>()),
      );
    });

    test('should clear all nodes', () {
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1})
        ..clear();
      expect(dag.nodeCount, equals(0));
      expect(dag.containsNode(id1), isFalse);
    });

    test('addNode throws when dependency does not exist', () {
      expect(
        () => dag.addNode(id1, {id2}),
        throwsA(isA<MissingDependencyException>()),
      );
    });

    test('getNode returns correct node', () {
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1});

      final node1 = dag.getNode(id1);
      final node2 = dag.getNode(id2);

      expect(node1, isNotNull);
      expect(node2, isNotNull);
      expect(node1!.id, equals(id1));
      expect(node2!.id, equals(id2));
      expect(node2.hasParent(id1), isTrue);
      expect(node1.hasChild(id2), isTrue);
    });

    test('getNode returns null for non-existent node', () {
      expect(dag.getNode(id1), isNull);
    });

    test('isReady checks if dependencies exist', () {
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1});

      expect(dag.isReady({}), isTrue);
      expect(dag.isReady({id1}), isTrue);
      expect(dag.isReady({id2}), isTrue);
      expect(dag.isReady({id3}), isFalse);
    });

    test('getAncestors returns all ancestors', () {
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1})
        ..addNode(id3, {id2})
        ..addNode(id4, {id2});

      final ancestors1 = dag.getAncestors(id1);
      final ancestors2 = dag.getAncestors(id2);
      final ancestors3 = dag.getAncestors(id3);
      final ancestors4 = dag.getAncestors(id4);

      expect(ancestors1, equals({id1}));
      expect(ancestors2, equals({id1, id2}));
      expect(ancestors3, equals({id1, id2, id3}));
      expect(ancestors4, equals({id1, id2, id4}));
    });

    test('getAncestors throws for non-existent node', () {
      expect(
        () => dag.getAncestors(id1),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('getLCA finds lowest common ancestors', () {
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1})
        ..addNode(id3, {id2})
        ..addNode(id4, {id2});

      final lca1 = dag.getLCA({id3}, {id4});
      final lca2 = dag.getLCA({id1}, {id3});
      final lca3 = dag.getLCA({id3}, {id1});
      final lca4 = dag.getLCA({}, {id1});
      final lca5 = dag.getLCA({id1}, {});

      expect(lca1, equals({id2}));
      expect(lca2, equals({id1}));
      expect(lca3, equals({id1}));
      expect(lca4, isEmpty);
      expect(lca5, isEmpty);
    });

    test('merge combines two DAGs', () {
      // Create first DAG
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1});

      // Create second DAG
      final otherDag = DAG.empty()
        ..addNode(id3, {})
        ..addNode(id4, {id3});

      // Merge DAGs
      dag.merge(otherDag);

      expect(dag.nodeCount, equals(4));
      expect(dag.containsNode(id1), isTrue);
      expect(dag.containsNode(id2), isTrue);
      expect(dag.containsNode(id3), isTrue);
      expect(dag.containsNode(id4), isTrue);
      expect(dag.frontiers, equals({id4}));
    });

    test('prune removes nodes older than the given version vector', () {
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1})
        ..addNode(id3, {id2})
        ..addNode(id4, {id2})
        ..prune(VersionVector({author: id2.hlc}));

      expect(dag.nodeCount, equals(2));
      expect(dag.containsNode(id3), isTrue);
      expect(dag.containsNode(id4), isTrue);
      expect(dag.containsNode(id1), isFalse);
      expect(dag.containsNode(id2), isFalse);
    });

    test('prune keeps in the version an author with newer nodes', () {
      final gone = OperationId(
        PeerId.generate(),
        HybridLogicalClock(l: 1, c: 1),
      );
      dag
        ..addNode(gone, {})
        ..addNode(id1, {gone})
        ..addNode(id2, {id1})
        ..prune(VersionVector({gone.peerId: gone.hlc, author: id1.hlc}));

      expect(Map.fromEntries(dag.versionVector.entries), {author: id2.hlc});
    });

    test('prune removes a child while keeping the parent', () {
      // Build a small DAG where a child belongs to a different peer than its
      // parent, so we can prune the child without pruning the parent.
      final peerA = PeerId.parse('11111111-1111-4111-8111-111111111111');
      final peerB = PeerId.parse('22222222-2222-4222-8222-222222222222');

      final parent = OperationId(peerA, HybridLogicalClock(l: 1, c: 1));
      final child = OperationId(peerB, HybridLogicalClock(l: 1, c: 2));

      dag
        ..addNode(parent, {})
        ..addNode(child, {parent})
        // Prune only peerB up to child.hlc -> removes the child.
        // peerA is not included, so the parent is kept.
        ..prune(VersionVector({peerB: child.hlc}));

      expect(dag.containsNode(parent), isTrue);
      expect(dag.containsNode(child), isFalse);
      // The parent should no longer reference the removed child.
      expect(dag.getNode(parent)!.hasChild(child), isFalse);
    });

    test('prune keeps concurrent heads of different peers', () {
      final peerB = PeerId.generate();
      final peerC = PeerId.generate();

      final root = OperationId(author, HybridLogicalClock(l: 1, c: 1));
      final headA = OperationId(author, HybridLogicalClock(l: 1, c: 2));
      final headB = OperationId(peerB, HybridLogicalClock(l: 1, c: 3));
      final headC = OperationId(peerC, HybridLogicalClock(l: 1, c: 4));

      dag
        ..addNode(root, {})
        ..addNode(headA, {root})
        ..addNode(headB, {root})
        ..addNode(headC, {root})
        ..prune(VersionVector({author: root.hlc}));

      expect(
        dag.frontiers,
        equals({headA, headB, headC}),
        reason: 'All concurrent heads must survive the prune,'
            ' even if their HLCs are totally ordered.',
      );
    });

    test('getAncestorsOfAll traverses from multiple sources', () {
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1})
        ..addNode(id3, {id1})
        ..addNode(id4, {id2});

      expect(
        dag.getAncestorsOfAll([id3, id4]),
        equals({id1, id2, id3, id4}),
      );
      final missing = OperationId(author, HybridLogicalClock(l: 9, c: 9));
      expect(
        () => dag.getAncestorsOfAll([missing]),
        throwsArgumentError,
      );
    });

    test('toString returns correct string representation', () {
      dag
        ..addNode(id1, {})
        ..addNode(id2, {id1});

      final expected = 'DAG(nodes: [\nDAGNode(id: $id1, parents: [], '
          'children: [$id2])\nDAGNode(id: $id2, parents: [$id1],'
          ' children: [])\n], frontiers: $id2)';
      expect(dag.toString(), equals(expected));
    });
  });
}
