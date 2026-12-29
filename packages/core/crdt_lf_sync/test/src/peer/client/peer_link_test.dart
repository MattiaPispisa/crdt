// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/incompatibility.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_authenticator.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_link.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_strings.dart';
import 'package:crdt_lf_sync/src/peer/common/common.dart';
import 'package:crdt_lf_sync/src/plugins/awareness/common/common.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';
import '../../utils/in_memory_transport.dart';
import '../../utils/original_fault.dart';
import '../../utils/peer_ids.dart';
import '../../utils/reaches_text.dart';
import '../../utils/recording_plugin.dart';
import '../../utils/scripted_connector.dart';
import '../../utils/wire.dart';

const _documentId = 'doc-1';

/// Less than every timeout of a link.
const _atOnce = Duration(seconds: 1);

PeerHelloMessage _hello({String documentId = _documentId}) => PeerHelloMessage(
      documentId: documentId,
      author: testPeerId(99),
      versionVector: VersionVector({}),
    );

/// The data sent on one side of a link.
class _Sent {
  final List<List<int>> data = [];

  void call(List<int> data) => this.data.add(data);

  /// The messages of type [T] sent whole.
  Iterable<T> of<T extends Message>() =>
      data.messages(wireCodec).whereType<T>();
}

/// A peer that speaks raw frames, to drive one [PeerLink].
class _RawPeer {
  _RawPeer(this.connection) {
    connection.incoming.listen((data) {
      _data.add(data);
      _arrivals.add(null);
    });
  }

  final InMemoryConnection connection;
  final List<List<int>> _data = [];

  // Sync: a listener never misses an arrival that [received] does not show.
  final StreamController<void> _arrivals = StreamController.broadcast(
    sync: true,
  );

  /// The messages received whole.
  Iterable<Message> get received => _data.messages(wireCodec);

  /// The first message of type [T], received or still to come.
  Future<T> first<T extends Message>() async {
    await waitFor(_arrivals.stream, () => received.any((m) => m is T));
    return received.whereType<T>().first;
  }

  Future<void> send(Message message) =>
      connection.send(wireCodec.encode(message)!);

  Future<void> hello({
    PeerId? author,
    String documentId = _documentId,
    int protocolVersion = Protocol.protocolVersion,
  }) {
    return send(
      PeerHelloMessage(
        documentId: documentId,
        author: author ?? testPeerId(99),
        versionVector: VersionVector({}),
        protocolVersion: protocolVersion,
      ),
    );
  }
}

/// Sends [sends] as its secret, and accepts only the secret [expects] when
/// set.
class _SecretAuthenticator implements PeerAuthenticator {
  _SecretAuthenticator({this.sends, this.expects});

  final String? sends;
  final String? expects;
  final List<Map<String, dynamic>?> seen = [];
  final List<PeerAuthContext> sendContexts = [];
  final List<PeerAuthContext> acceptContexts = [];

  @override
  Future<Map<String, dynamic>?> credentials(PeerAuthContext context) async {
    sendContexts.add(context);
    return {'secret': sends};
  }

  @override
  Future<bool> accept(
    PeerAuthContext context,
    Map<String, dynamic>? credentials,
  ) async {
    acceptContexts.add(context);
    seen.add(credentials);
    if (expects == 'throw') {
      throw StateError('broken authenticator');
    }
    return expects == null || credentials?['secret'] == expects;
  }
}

/// Lets [duration] of fake time pass.
Future<void> _elapse(Duration duration) => Future<void>.delayed(duration);

void main() {
  group('PeerLink', () {
    late List<CRDTDocument> documents;
    late List<PeerLink> links;
    late Map<PeerLink, List<SyncFault>> faults;

    /// A test in fake time, which closes its links and documents.
    void linkTest(String description, Future<void> Function() body) {
      test(description, () {
        return inFakeTime(() async {
          documents = [];
          links = [];
          faults = {};

          await body();

          for (final link in links) {
            await link.close();
          }
          for (final document in documents) {
            document.dispose();
          }
        });
      });
    }

    CRDTDocument doc(int n, {PeerId? peerId}) {
      final document = CRDTDocument(
        peerId: peerId ?? testPeerId(n),
        documentId: _documentId,
      );
      documents.add(document);
      return document;
    }

    CRDTFugueTextHandler text(CRDTDocument document) =>
        CRDTFugueTextHandler(document, 'text');

    /// Closes [link] with the test, and records its faults.
    PeerLink track(PeerLink link) {
      links.add(link);
      link.faults.listen((faults[link] = []).add);
      return link;
    }

    /// The only fault of [link], once every event is delivered.
    Future<SyncFault> onlyFault(PeerLink link) async {
      await pumpEventQueue();
      return faults[link]!.single;
    }

    PeerLink link(
      TransportConnection connection,
      CRDTDocument document, {
      PeerId? expectedPeer,
      PeerAuthenticator? authenticator,
      DocumentCapabilities? capabilities,
      Duration? handshakeTimeout,
      Duration? pingInterval,
      Duration? pingTimeout,
      int? maxBufferSize,
      int? maxFrameSize,
      int? maxMessageSize,
      List<ClientSyncPlugin>? plugins,
      Compressor? compressor,
    }) {
      return track(
        PeerLink(
          connection: connection,
          document: document,
          expectedPeer: expectedPeer,
          authenticator: authenticator,
          capabilities: capabilities,
          handshakeTimeout: handshakeTimeout,
          pingInterval: pingInterval,
          pingTimeout: pingTimeout,
          maxBufferSize: maxBufferSize,
          maxFrameSize: maxFrameSize,
          maxMessageSize: maxMessageSize,
          plugins: plugins,
          compressor: compressor,
        ),
      );
    }

    /// Links [a] and [b], opens both and returns the links and what each
    /// side sent.
    Future<
        ({
          PeerLink a,
          PeerLink b,
          _Sent sentByA,
          _Sent sentByB,
          List<bool> opened,
        })> connect(
      CRDTDocument a,
      CRDTDocument b, {
      PeerAuthenticator? authA,
      PeerAuthenticator? authB,
      DocumentCapabilities? capabilitiesB,
      Duration? pingIntervalA,
      Duration? pingIntervalB,
      int? maxBufferSize,
      int? maxFrameSizeA,
      int? maxMessageSizeB,
    }) async {
      final sentByA = _Sent();
      final sentByB = _Sent();
      final pipe =
          InMemoryLink(onLocalSend: sentByA.call, onRemoteSend: sentByB.call);
      final linkA = link(
        pipe.local,
        a,
        authenticator: authA,
        pingInterval: pingIntervalA,
        maxBufferSize: maxBufferSize,
        maxFrameSize: maxFrameSizeA,
      );
      final linkB = link(
        pipe.remote,
        b,
        authenticator: authB,
        capabilities: capabilitiesB,
        pingInterval: pingIntervalB,
        maxBufferSize: maxBufferSize,
        maxMessageSize: maxMessageSizeB,
      );
      final opened = await Future.wait([linkA.open(), linkB.open()]);
      return (
        a: linkA,
        b: linkB,
        sentByA: sentByA,
        sentByB: sentByB,
        opened: opened,
      );
    }

    linkTest('converges from empty, then sends live edits both ways', () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'hello');
      final textB = text(b);

      final linked = await connect(a, b);
      expect(linked.opened, [true, true]);
      expect(linked.a.state, PeerLinkState.open);
      expect(linked.a.remotePeer, b.peerId);
      expect(linked.b.remotePeer, a.peerId);

      await reachesText(textB, 'hello');

      textB.insert(5, ' world');
      await reachesText(textA, 'hello world');
      textA.insert(0, '> ');
      await reachesText(textB, '> hello world');

      expect(linked.sentByA.of<PeerChangeMessage>(), hasLength(1));
      expect(linked.sentByB.of<PeerChangeMessage>(), hasLength(1));
    });

    linkTest('converges diverged histories to the same text', () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'apple');
      final textB = text(b)..insert(0, 'berry');

      // The text both peers must reach: every change in one document.
      final reference = doc(3)
        ..importChanges([...a.exportChanges(), ...b.exportChanges()]);
      final expected = text(reference).value;

      final linked = await connect(a, b);
      expect(linked.opened, [true, true]);

      await reachesText(textA, expected);
      await reachesText(textB, expected);
      expect(expected, hasLength(10));
      expect(linked.a.lastFault, isNull);
      expect(linked.b.lastFault, isNull);
    });

    linkTest('sends the snapshot to a peer that lacks pruned changes',
        () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'hello');
      a.takeSnapshot();
      textA.insert(5, ' world');
      final textB = text(b);

      final linked = await connect(a, b);

      await reachesText(textB, 'hello world');
      final state = linked.sentByA.of<PeerStateMessage>().single;
      expect(state.snapshot!.id, a.snapshot!.id);
      expect(state.changes, hasLength(1));
    });

    linkTest('sends no snapshot to a peer that holds the pruned changes',
        () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'hello');
      b.importChanges(a.exportChanges());
      a.takeSnapshot();
      textA.insert(5, ' world');
      final textB = text(b);

      final linked = await connect(a, b);

      await reachesText(textB, 'hello world');
      final state = linked.sentByA.of<PeerStateMessage>().single;
      expect(state.snapshot, isNull);
      expect(state.changes, hasLength(1));
    });

    linkTest('sends the snapshot even when its latest changes are in the log',
        () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'hello');
      a.takeSnapshot();
      textA.insert(5, ' world');
      // The latest change stays in the log, the pruned one it follows does
      // not, and nothing in the change says so.
      a.takeSnapshot(pruneHistory: false);
      final textB = text(b);

      final linked = await connect(a, b);

      await reachesText(textB, 'hello world');
      final state = linked.sentByA.of<PeerStateMessage>().single;
      expect(state.snapshot, isNotNull);
    });

    linkTest(
        'concurrent snapshots are a fault, and close the link with a refusal',
        () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'apple');
      a.takeSnapshot();
      textA.insert(5, 's');
      final textB = text(b)..insert(0, 'berry');
      b.takeSnapshot();
      textB.insert(5, '!');

      final linked = await connect(a, b);
      await Future.wait([linked.a.done, linked.b.done]);

      // The side that imports first refuses; the other may only hear of it.
      final reported = [await onlyFault(linked.a), await onlyFault(linked.b)];
      for (final fault in reported) {
        expect(fault.kind, SyncFaultKind.refusal);
      }
      final refused =
          reported.where((fault) => fault.error is ConcurrentSnapshotException);
      expect(refused, isNotEmpty);
      for (final fault in refused) {
        expect(fault.reason, contains('must not prune'));
        expect(fault.stackTrace, isNotNull);
      }
      for (final side in [linked.a, linked.b]) {
        final refusal = side.refusal!;
        expect(refusal.code, PeerProtocol.errorConcurrentSnapshot);
        expect(refusal.message, contains('${a.peerId}'));
        expect(refusal.message, contains('${b.peerId}'));
      }
      // No change of the other peer lands on the missing history.
      expect(textA.value, 'apples');
      expect(textB.value, 'berry!');
      expect(
        linked.sentByA.of<PeerStateMessage>().where((s) => s.snapshot != null),
        hasLength(1),
      );
    });

    linkTest('a peer that cannot read the document gets incompatibility',
        () async {
      final a = doc(1);
      final b = doc(2);
      CRDTListHandler<String>(a, 'list', handlerType: 'todos')
          .insert(0, 'milk');

      final linked = await connect(
        a,
        b,
        capabilitiesB: DocumentCapabilities({
          'notes': const HandlerFormats(operationKinds: {0}),
        }),
      );

      await Future.wait([linked.a.done, linked.b.done]);
      expect(linked.b.incompatibility!.isMissingOperationKinds, isTrue);
      expect(linked.b.incompatibility!.message, contains('todos'));
      expect(linked.b.refusal!.code, Protocol.errorUnsupportedClient);
      expect(linked.a.incompatibility, isNull);
      expect(linked.a.refusal!.code, Protocol.errorUnsupportedClient);
      expect(b.isEmpty, isTrue);
    });

    linkTest('refuses a peer with the same peer id', () async {
      final a = doc(1);
      final b = doc(2, peerId: testPeerId(1));

      final linked = await connect(a, b);

      expect(linked.opened, [false, false]);
      expect(linked.a.refusal!.code, PeerProtocol.errorSamePeerId);
      expect(linked.b.refusal!.code, PeerProtocol.errorSamePeerId);
      expect(linked.a.incompatibility, isNull);
      expect(linked.a.state, PeerLinkState.closed);
    });

    linkTest('an authenticator reads the credentials of the other hello',
        () async {
      const secret = {'secret': 'secret'};
      final authA = _SecretAuthenticator(sends: 'secret', expects: 'secret');
      final authB = _SecretAuthenticator(sends: 'secret', expects: 'secret');

      final linked = await connect(doc(1), doc(2), authA: authA, authB: authB);

      expect(linked.opened, [true, true]);
      expect(authA.seen, [secret]);
      expect(authB.seen, [secret]);
      expect(linked.sentByA.of<PeerHelloMessage>().single.auth, secret);
    });

    linkTest('an authenticator gets the document and both peers', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final expecting = _SecretAuthenticator();
      final peer = link(
        pipe.local,
        doc(1),
        expectedPeer: testPeerId(2),
        authenticator: expecting,
      );
      final open = _SecretAuthenticator();
      final otherPipe = InMemoryLink();
      final otherRaw = _RawPeer(otherPipe.remote);
      final other = link(otherPipe.local, doc(1), authenticator: open);

      final opened = Future.wait([peer.open(), other.open()]);
      await raw.hello(author: testPeerId(2));
      await otherRaw.hello(author: testPeerId(3));
      expect(await opened, [true, true]);

      void expectContext(PeerAuthContext context, PeerId? remotePeer) {
        expect(context.documentId, _documentId);
        expect(context.localPeer, testPeerId(1));
        expect(context.remotePeer, remotePeer);
      }

      expectContext(expecting.sendContexts.single, testPeerId(2));
      expectContext(expecting.acceptContexts.single, testPeerId(2));
      expectContext(open.sendContexts.single, null);
      expectContext(open.acceptContexts.single, testPeerId(3));
    });

    linkTest('an authenticator that refuses closes the link', () async {
      final a = doc(1);
      final b = doc(2);
      text(a).insert(0, 'private');
      final textB = text(b);

      final linked = await connect(
        a,
        b,
        authA: _SecretAuthenticator(expects: 'secret'),
        authB: _SecretAuthenticator(sends: 'wrong'),
      );

      await linked.b.done;
      expect(linked.opened.first, isFalse);
      expect(linked.a.refusal!.code, PeerProtocol.errorPeerRefused);
      expect(linked.b.refusal!.code, PeerProtocol.errorPeerRefused);
      expect(linked.sentByA.of<PeerStateMessage>(), isEmpty);
      expect(textB.value, isEmpty);
      for (final side in [linked.a, linked.b]) {
        final fault = await onlyFault(side);
        expect(fault.kind, SyncFaultKind.refusal);
        expect(fault.error, same(side.refusal));
      }
    });

    linkTest('an authenticator that throws closes the link, with no refusal',
        () async {
      final linked = await connect(
        doc(1),
        doc(2),
        authA: _SecretAuthenticator(expects: 'throw'),
      );

      await linked.b.done;
      expect(linked.opened.first, isFalse);
      expect(linked.a.refusal, isNull);
      expect(linked.b.refusal, isNull);
      final fault = await onlyFault(linked.a);
      expect(fault.error, isA<StateError>());
      expect(fault.kind, SyncFaultKind.connection);
    });

    for (final (name, authenticator) in [
      ('that throw', _ThrowingCredentials()),
      ('that JSON cannot hold', _UnencodableCredentials()),
    ]) {
      linkTest('credentials $name close the link before the hello', () async {
        final pipe = InMemoryLink();
        final raw = _RawPeer(pipe.remote);
        final peer = link(pipe.local, doc(1), authenticator: authenticator);

        expect(await peer.open(), isFalse);
        expect(peer.state, PeerLinkState.closed);
        final fault = await onlyFault(peer);
        expect(fault.reason, contains('credentials'));
        expect(fault.kind, SyncFaultKind.connection);
        expect(raw.received, isEmpty);
      });
    }

    linkTest('a large state goes through fragments', () async {
      final a = doc(1);
      final b = doc(2);
      final large = List.filled(30 * 1024, 'x').join();
      text(a).insert(0, large);
      final textB = text(b);

      // A whole frame would overflow the queue.
      final linked = await connect(a, b, maxBufferSize: 128 * 1024);

      await reachesText(textB, large);
      expect(linked.sentByA.data.fragments.length, greaterThan(2));
      expect(linked.a.state, PeerLinkState.open);
    });

    linkTest('a hello over maxFrameSize goes as fragments, the link opens',
        () async {
      final auth = 'x' * 4000;
      final linked = await connect(
        doc(1),
        doc(2),
        authA: _SecretAuthenticator(sends: auth),
        authB: _SecretAuthenticator(expects: auth),
        maxFrameSizeA: FrameFragmenter.minFrameSize,
      );

      expect(linked.opened, [true, true]);
      expect(linked.sentByA.data.fragments.length, greaterThan(3));
      expect(linked.sentByA.of<PeerHelloMessage>(), isEmpty);
    });

    linkTest('a hello that keeps arriving past handshakeTimeout opens the link',
        () async {
      const handshakeTimeout = Duration(milliseconds: 200);
      final pipe = InMemoryLink();
      final peer = link(
        pipe.local,
        doc(1),
        handshakeTimeout: handshakeTimeout,
      );
      final hello = wireCodec.encode(
        PeerHelloMessage(
          documentId: _documentId,
          author: testPeerId(99),
          versionVector: VersionVector({}),
          auth: {'secret': 'x' * 10000},
        ),
      )!;

      final fragments =
          FrameFragmenter(maxFrameSize: FrameFragmenter.minFrameSize)
              .split(hello);
      const gap = Duration(milliseconds: 40);
      expect(gap * fragments.length, greaterThan(handshakeTimeout));

      final opened = peer.open();
      for (final fragment in fragments) {
        await _elapse(gap);
        await pipe.remote.send(fragment);
      }

      expect(await opened, isTrue);
    });

    linkTest('a hello over the receiver maxMessageSize closes both links',
        () async {
      final linked = await connect(
        doc(1),
        doc(2),
        authA: _SecretAuthenticator(sends: 'x' * 8000),
        maxFrameSizeA: FrameFragmenter.minFrameSize,
        maxMessageSizeB: 4096,
      );
      await Future.wait([linked.a.done, linked.b.done]);

      expect(linked.opened.last, isFalse);
      for (final side in [linked.a, linked.b]) {
        expect(side.refusal?.code, PeerProtocol.errorHelloTooLarge);
        final fault = await onlyFault(side);
        expect(fault.reason, contains('maxMessageSize'));
        expect(fault.kind, SyncFaultKind.refusal);
        expect(side.incompatibility, isNull);
      }
      expect(PeerProtocol.refusalErrors, contains('HELLO_TOO_LARGE'));
    });

    for (final code in [
      PeerProtocol.errorPeerRefused,
      Protocol.errorUnsupportedClient,
    ]) {
      linkTest('$code is kept when the link closes during a slow accept',
          () async {
        final authenticator = _SlowAuthenticator();
        final pipe = InMemoryLink();
        final raw = _RawPeer(pipe.remote);
        final peer = link(pipe.local, doc(1), authenticator: authenticator);

        final opened = peer.open();
        await raw.hello();
        await authenticator.asked.future;
        await raw.send(
          ErrorMessage(documentId: _documentId, code: code, message: 'no'),
        );
        await pipe.remote.close();

        await peer.done;
        authenticator.answer.complete(true);
        expect(await opened, isFalse);
        expect(peer.refusal?.code, code);
        expect(
          peer.incompatibility?.code,
          SyncIncompatibility.isTerminalCode(code) ? code : null,
        );
      });
    }

    linkTest('a refusal during a slow accept keeps the link closed', () async {
      final authenticator = _SlowAuthenticator();
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final openedWith = <PeerId>[];
      final peer = track(
        PeerLink(
          connection: pipe.local,
          document: doc(1),
          authenticator: authenticator,
          onOpen: openedWith.add,
        ),
      );

      final opened = peer.open();
      await raw.hello();
      await authenticator.asked.future;
      final refused = peer.faults.first;
      await raw.send(
        const ErrorMessage(
          documentId: _documentId,
          code: PeerProtocol.errorPeerRefused,
          message: 'no',
        ),
      );
      await refused;
      authenticator.answer.complete(true);

      await peer.done;
      expect(openedWith, isEmpty);
      expect(await opened, isFalse);
      expect((await onlyFault(peer)).kind, SyncFaultKind.refusal);
    });

    linkTest(
        'a state over the receiver maxMessageSize goes in several messages',
        () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a);
      // About 2.8 KB of base64 each, 110 KB in all: fragmented when whole.
      for (var i = 0; i < 40; i++) {
        textA.insert(0, '$i'.padLeft(100, '-'));
      }
      final textB = text(b);

      final linked = await connect(a, b, maxMessageSizeB: 32 * 1024);

      await reachesText(textB, textA.value);
      final states = linked.sentByA.of<PeerStateMessage>();
      expect(states.length, greaterThan(3));
      expect(states.expand((s) => s.changes), hasLength(40));
      expect(
        linked.sentByA.of<PeerHelloMessage>().single.maxMessageSize,
        Protocol.maxMessageSize,
      );
      expect(linked.a.lastFault, isNull);
      expect(linked.b.lastFault, isNull);
    });

    linkTest(
        'each change over the receiver maxMessageSize is one fault, never sent',
        () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'x' * 3000);

      final linked = await connect(
        a,
        b,
        pingIntervalB: const Duration(milliseconds: 10),
        maxMessageSizeB: 16 * 1024,
      );
      textA.insert(0, 'y' * 3000);

      // Each ping of b asks a for the missing changes.
      await _elapse(const Duration(milliseconds: 100));
      expect(
        linked.sentByB.of<PingMessage>().length,
        greaterThanOrEqualTo(5),
      );
      expect(linked.sentByA.data.fragments, isEmpty);
      expect(linked.sentByA.of<PeerStateMessage>(), isEmpty);
      expect(linked.sentByA.of<PeerChangeMessage>(), isEmpty);
      expect(faults[linked.a], hasLength(2));
      for (final (index, change) in a.exportChanges().indexed) {
        final fault = faults[linked.a]![index];
        expect(fault.reason, contains('maxMessageSize'));
        expect('${fault.error}', contains('${change.id}'));
      }
      expect(faults[linked.b], isEmpty);
      expect(linked.a.state, PeerLinkState.open);
    });

    linkTest(
        'a snapshot over the receiver maxMessageSize is a fault, never sent',
        () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'x' * 30000);
      a.takeSnapshot();
      textA.insert(0, 'y');

      final linked = await connect(
        a,
        b,
        pingIntervalB: const Duration(milliseconds: 10),
        maxMessageSizeB: 16 * 1024,
      );

      // Without the snapshot, its later changes would land on nothing.
      await _elapse(const Duration(milliseconds: 100));
      expect(
        linked.sentByB.of<PingMessage>().length,
        greaterThanOrEqualTo(5),
      );
      expect(linked.sentByA.data.fragments, isEmpty);
      expect(linked.sentByA.of<PeerStateMessage>(), isEmpty);
      final fault = await onlyFault(linked.a);
      expect(fault.reason, contains('maxMessageSize'));
      expect(fault.error.toString(), contains('snapshot'));
      expect(faults[linked.b], isEmpty);
      expect(linked.a.state, PeerLinkState.open);
    });

    linkTest('a fragmented message over maxMessageSize is a fault, answered',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1), maxMessageSize: 4096);
      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      final other = doc(2, peerId: testPeerId(99));
      text(other).insert(0, 'x' * 500);
      final frame = wireCodec.encode(
        PeerChangeMessage(
          documentId: _documentId,
          change: other.exportChanges().single,
        ),
      )!;
      final fragmenter =
          FrameFragmenter(maxFrameSize: FrameFragmenter.minFrameSize);
      for (final fragment in fragmenter.split(frame)) {
        await pipe.remote.send(fragment);
      }

      final answer = await raw.first<ErrorMessage>();
      expect(answer.code, Protocol.errorMessageTooLarge);
      expect(peer.lastFault!.error, isA<FragmentReassemblyException>());
      expect(peer.state, PeerLinkState.open);
    });

    linkTest('sends only the changes its document writes, never forwards',
        () async {
      final a = doc(1);
      final b = doc(2);
      final c = doc(3);
      final textA = text(a);
      final textB = text(b);
      final textC = text(c);

      final ab = await connect(a, b);
      await connect(a, c);

      textC.insert(0, 'from c');
      await reachesText(textA, 'from c');
      // Shorter than the ping interval: a ping of b would ask for the edit.
      await _elapse(Protocol.pingInterval ~/ 2);

      expect(textB.value, isEmpty);
      expect(ab.sentByA.of<PeerChangeMessage>(), isEmpty);
      expect(ab.sentByA.of<PeerStateMessage>(), isEmpty);
    });

    linkTest('a ping from a peer that is behind gets the missing changes',
        () async {
      final a = doc(1);
      final b = doc(2);
      final c = doc(3);
      final textB = text(b);
      text(c).insert(0, 'from c');

      final linked = await connect(
        a,
        b,
        pingIntervalB: const Duration(milliseconds: 20),
      );

      // Not written by a: nothing sends it to b, but the ping.
      a.importChanges(c.exportChanges());
      await reachesText(textB, 'from c');

      final pings = linked.sentByB.of<PingMessage>();
      expect(pings, isNotEmpty);
      expect(pings.first.versionVector, isNotNull);
      expect(linked.sentByA.of<PongMessage>(), isNotEmpty);
      expect(linked.sentByA.of<PeerStateMessage>(), hasLength(1));

      // b caught up: its next pings get only a pong.
      await _elapse(const Duration(milliseconds: 100));
      expect(linked.sentByA.of<PeerStateMessage>(), hasLength(1));
    });

    linkTest('a change with a gap waits for the ping that closes it', () async {
      final a = doc(1);
      final b = doc(2);
      final c = doc(3);
      final textA = text(a);
      final textB = text(b);
      text(c).insert(0, 'c');

      final linked = await connect(
        a,
        b,
        pingIntervalB: const Duration(milliseconds: 40),
      );

      // a writes on top of a change b does not have.
      a.importChanges(c.exportChanges());
      textA.insert(1, 'a');

      await _elapse(const Duration(milliseconds: 30));
      expect(linked.sentByA.of<PeerChangeMessage>(), hasLength(1));
      expect(linked.sentByB.of<PingMessage>(), isEmpty);
      expect(textB.value, isEmpty);

      await reachesText(textB, 'ca');
      expect(faults[linked.b], isEmpty);
    });

    linkTest('the hello of the peer that never comes times out', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(
        pipe.local,
        doc(1),
        handshakeTimeout: const Duration(milliseconds: 50),
      );

      expect(await peer.open(), isFalse);
      expect(peer.state, PeerLinkState.closed);
      final hello = raw.received.whereType<PeerHelloMessage>().single;
      expect(hello.author, testPeerId(1));
      expect(hello.capabilities!.complete, isFalse);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, isA<TimeoutException>());
      expect(fault.stackTrace, isNotNull);
    });

    linkTest('a hello whose send never completes still times out', () async {
      final connection = FakeTransportConnection()..gate = Completer<void>();
      final peer = PeerLink(
        connection: connection,
        document: doc(1),
        handshakeTimeout: const Duration(milliseconds: 50),
      );
      links.add(peer);

      expect(
        await peer.open(),
        isFalse,
      );
      expect(peer.state, PeerLinkState.closed);
      expect(connection.sent, hasLength(1));
    });

    linkTest('a peer that stops answering is closed by the ping timeout',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(
        pipe.local,
        doc(1),
        pingInterval: const Duration(milliseconds: 20),
        pingTimeout: const Duration(milliseconds: 60),
      );

      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      await peer.done;
      expect(raw.received.whereType<PingMessage>(), isNotEmpty);
      expect(peer.refusal, isNull);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, isA<TimeoutException>());
      expect(fault.reason, contains('${testPeerId(99)}'));
    });

    linkTest('a newer protocol version makes this peer incompatible', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello(protocolVersion: Protocol.protocolVersion + 1);

      expect(await opened, isFalse);
      expect(peer.incompatibility!.isProtocolVersionMismatch, isTrue);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.refusal);
      expect(fault.error, same(peer.incompatibility));
      expect(raw.received.single, isA<PeerHelloMessage>());
    });

    linkTest('an older protocol version is refused, this peer stays compatible',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello(protocolVersion: Protocol.protocolVersion - 1);

      expect(await opened, isFalse);
      expect(peer.incompatibility, isNull);
      expect(peer.refusal!.code, Protocol.errorUnsupportedProtocolVersion);
      final reply = await raw.first<ErrorMessage>();
      expect(reply.code, Protocol.errorUnsupportedProtocolVersion);
    });

    linkTest('a terminal error from the peer makes this peer incompatible',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.send(
        const ErrorMessage(
          documentId: _documentId,
          code: Protocol.errorUnsupportedProtocolVersion,
          message: 'update',
        ),
      );

      expect(await opened, isFalse);
      expect(peer.incompatibility!.message, 'update');
      expect(peer.refusal!.message, 'update');
    });

    linkTest('a hello for another document is refused', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello(documentId: 'other');

      expect(await opened.timeout(_atOnce), isFalse);
      expect(peer.refusal!.code, Protocol.errorDocumentNotFound);
      expect(peer.incompatibility, isNull);
    });

    linkTest('a hello of an unexpected peer is refused before any state',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final document = doc(1);
      text(document).insert(0, 'private');
      final peer = link(pipe.local, document, expectedPeer: testPeerId(2));

      final opened = peer.open();
      await raw.hello(author: testPeerId(3));

      expect(await opened, isFalse);
      expect(peer.refusal!.code, PeerProtocol.errorPeerRefused);
      final fault = await onlyFault(peer);
      expect(fault.reason, 'check the peer of a link');
      expect(fault.kind, SyncFaultKind.refusal);
      expect(raw.received.whereType<PeerStateMessage>(), isEmpty);
    });

    linkTest('an unreadable frame or error is a fault, the link stays open',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      final reported = peer.faults.take(3).toList();
      await pipe.remote.send(utf8.encode('not json'));
      await pipe.remote.send(utf8.encode('{"type": 59, "documentId": ""}'));
      await raw.send(
        const ErrorMessage(
          documentId: _documentId,
          code: Protocol.errorInvalidMessage,
          message: 'bad frame',
        ),
      );

      expect(
        (await reported).map((fault) => fault.reason),
        [PeerStrings.readFrame, PeerStrings.readFrame, PeerStrings.peerError],
      );
      expect(faults[peer]!.last.error, isA<ErrorMessage>());
      expect(peer.state, PeerLinkState.open);
    });

    AwarenessUpdateMessage presence(
      String name, {
      String documentId = _documentId,
    }) {
      return AwarenessUpdateMessage(
        documentId: documentId,
        state: ClientAwareness(clientId: 'raw', metadata: {'name': name}),
      );
    }

    final pluginFrame =
        utf8.encode('{"type": 100, "documentId": "$_documentId"}');

    linkTest('a plugin frame that no plugin reads is ignored', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      final reported = peer.faults.first;
      await pipe.remote.send(pluginFrame);
      // Its fault shows that the frame before it is done.
      await pipe.remote.send(utf8.encode('not json'));

      expect((await reported).error, isA<FormatException>());
      expect(peer.state, PeerLinkState.open);
    });

    linkTest('a plugin frame that its plugin cannot read is a fault', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final plugin = RecordingPlugin();
      final peer = link(pipe.local, doc(1), plugins: [plugin]);

      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      await pipe.remote.send(pluginFrame);

      final fault = await onlyFault(peer);
      expect(fault.reason, PeerStrings.readFrame);
      expect(fault.error, isA<TypeError>());
      expect(plugin.received, isEmpty);
      expect(peer.state, PeerLinkState.open);
    });

    linkTest('a plugin gets the messages of its document, on an open link',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final gotOne = Completer<void>();
      final plugin = RecordingPlugin()..onReceived = gotOne.complete;
      final peer = link(pipe.local, doc(1), plugins: [plugin]);

      final opened = peer.open();
      await raw.send(presence('before the hello'));
      await raw.hello();
      await raw.send(presence('other document', documentId: 'doc-2'));
      await raw.send(presence('open'));
      expect(await opened, isTrue);

      await gotOne.future;
      final message = plugin.received.single as AwarenessUpdateMessage;
      expect(message.state.metadata, {'name': 'open'});
    });

    linkTest('a message no plugin can encode throws, the link stays open',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));
      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      await expectLater(peer.sendMessage(presence('lost')), throwsStateError);
      expect(peer.state, PeerLinkState.open);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.data);
      expect('$fault', isNot(contains('lost')));
    });

    linkTest('closes when the connection closes', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      await pipe.remote.close();
      await peer.done;
      expect(peer.state, PeerLinkState.closed);
      await pumpEventQueue();
      expect(faults[peer], isEmpty);
    });

    linkTest(
        'a connection that closes before the link opens is a failed attempt',
        () async {
      final pipe = InMemoryLink();
      final peer = link(pipe.local, doc(1), expectedPeer: testPeerId(2));

      final opened = peer.open();
      await pipe.remote.close();

      expect(await opened, isFalse);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, isA<TransportClosedException>());
      expect(fault.reason, contains('${testPeerId(2)}'));
    });

    linkTest('closes on a transport error', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      final cause = StateError('ice failed');
      final trace = StackTrace.current;
      pipe.breakLink(cause, trace);
      await peer.done;
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, same(cause));
      expect(fault.stackTrace, same(trace));
    });

    linkTest(
        'a send that fails on a live connection closes the link, one fault',
        () async {
      final connection = FakeTransportConnection();
      final document = doc(1);
      final peer = link(connection, document);
      final opened = peer.open();
      connection.receive(wireCodec.encode(_hello())!);
      expect(await opened, isTrue);

      final cause = StateError('broken pipe');
      connection.sendFault = OriginalFault(cause);
      text(document).insert(0, 'x');

      await peer.done;
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, same(cause));
      expect(fault.stackTrace, isNotNull);
    });

    linkTest('a refusal whose send fails is one fault', () async {
      final connection = FakeTransportConnection();
      final peer = link(connection, doc(1));
      final helloSent = connection.sends.first;
      final opened = peer.open();
      await helloSent;
      connection
        ..sendFault = OriginalFault(StateError('broken pipe'))
        ..receive(wireCodec.encode(_hello(documentId: 'other'))!);

      expect(await opened, isFalse);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.refusal);
      expect(fault.error, same(peer.refusal));
    });

    linkTest('a link that ends with a send pending is no fault', () async {
      final connection = FakeTransportConnection();
      final document = doc(1);
      final peer = link(connection, document);
      final opened = peer.open();
      connection.receive(wireCodec.encode(_hello())!);
      expect(await opened, isTrue);

      connection.gate = Completer<void>();
      final changeSent = connection.sends.first;
      text(document).insert(0, 'x');
      await changeSent;
      // The peer goes: the send fails before `incoming` ends.
      connection.isConnected = false;
      connection.gate!.completeError(StateError('the channel is closed'));
      await pumpEventQueue();
      expect(peer.state, PeerLinkState.open);

      await connection.close();
      await peer.done;
      await pumpEventQueue();
      expect(faults[peer], isEmpty);
    });

    linkTest('a message whose encoding throws is a fault, the link stays open',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1), plugins: [RecordingPlugin()]);
      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      const message = AwarenessUpdateMessage(
        documentId: _documentId,
        state: ClientAwareness(clientId: 'raw', metadata: {'key': Object()}),
      );
      final thrown = throwsA(isA<JsonUnsupportedObjectError>());
      await expectLater(peer.sendMessage(message), thrown);

      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.data);
      expect(fault.error, isA<JsonUnsupportedObjectError>());
      expect(fault.stackTrace, isNotNull);
      expect(peer.state, PeerLinkState.open);
    });

    linkTest('a plugin that throws on a message is a fault, the others get it',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final broken = ThrowingPlugin();
      final plugin = RecordingPlugin();
      final peer = link(pipe.local, doc(1), plugins: [broken, plugin]);
      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      await raw.send(presence('hi'));

      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.plugin);
      expect(fault.error, same(broken.error));
      expect(plugin.received, hasLength(1));
      expect(peer.state, PeerLinkState.open);
    });

    linkTest('an onOpen that throws is a fault, the link keeps syncing',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final error = StateError('onOpen');
      final peer = track(
        PeerLink(
          connection: pipe.local,
          document: doc(1),
          onOpen: (_) => throw error,
        ),
      );
      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      await raw.send(Message.ping(documentId: _documentId, timestamp: 7));

      expect((await onlyFault(peer)).error, same(error));
      expect(raw.received.whereType<PongMessage>(), hasLength(1));
    });

    for (final step in ['credentials', 'accept']) {
      linkTest('$step that throws after the link closed is no fault', () async {
        final pipe = InMemoryLink();
        final raw = _RawPeer(pipe.remote);
        final authenticator = _LateThrowingAuthenticator(step);
        final peer = link(pipe.local, doc(1), authenticator: authenticator);
        final opened = peer.open();
        await raw.hello();
        await authenticator.reached.future;

        await peer.close();
        authenticator.fail.complete();

        expect(await opened, isFalse);
        await pumpEventQueue();
        expect(faults[peer], isEmpty);
        expect(peer.lastFault, isNull);
      });
    }

    linkTest('messages that overflow a queue that does not move close the link',
        () async {
      final connection = FakeTransportConnection()..gate = Completer<void>();
      final a = doc(1);
      final textA = text(a);
      final peer = PeerLink(
        connection: connection,
        document: a,
        maxBufferSize: 8 * 1024,
      );
      track(peer);

      final opened = peer.open();
      connection.receive(wireCodec.encode(_hello())!);
      expect(await opened, isTrue);

      for (var i = 0; i < 100; i++) {
        textA.insert(0, 'x');
      }

      await peer.done;
      expect(connection.sent, hasLength(1));
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, isA<OutboundBufferOverflow>());
    });

    linkTest('a change it cannot encode closes the link, a data fault',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final document = doc(1);
      final compressor = _BreakableCompressor();
      final peer = link(pipe.local, document, compressor: compressor);
      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      compressor.isBroken = true;
      text(document).insert(0, 'x');

      await peer.done;
      expect(raw.received.whereType<PeerChangeMessage>(), isEmpty);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.data);
      expect(fault.error, same(compressor.error));
      expect(fault.reason, contains('${testPeerId(99)}'));
    });

    linkTest('a link that ends as it sends its first state never opened',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final document = doc(1);
      text(document).insert(0, 'x');
      final compressor = _BreakableCompressor();
      final openedWith = <PeerId>[];
      final peer = track(
        PeerLink(
          connection: pipe.local,
          document: document,
          compressor: compressor,
          onOpen: openedWith.add,
        ),
      );
      final opened = peer.open();
      await raw.first<PeerHelloMessage>();
      compressor.isBroken = true;
      await raw.hello();

      expect(await opened, isFalse);
      expect((await onlyFault(peer)).error, same(compressor.error));
      expect(openedWith, isEmpty);
    });

    linkTest('a state or a change of another document is ignored', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final document = doc(1);
      final value = text(document);
      final peer = link(pipe.local, document);
      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      final other = doc(2, peerId: testPeerId(99));
      final otherText = text(other)..insert(0, 'a');
      final state = other.exportChanges();
      final before = other.getVersionVector();
      otherText.insert(1, 'b');
      final change = other.exportChangesNewerThan(before).single;
      Future<void> sendAs(String documentId) async {
        await raw.send(
          PeerStateMessage(documentId: documentId, changes: state),
        );
        await raw.send(
          PeerChangeMessage(documentId: documentId, change: change),
        );
      }

      await sendAs('doc-2');
      await pumpEventQueue();
      expect(value.value, isEmpty);
      expect(faults[peer], isEmpty);

      await sendAs(_documentId);
      await reachesText(value, 'ab');
    });

    linkTest('a second hello on an open link is ignored', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final document = doc(1);
      text(document).insert(0, 'hello');
      final authenticator = _SecretAuthenticator();
      final peer = link(pipe.local, document, authenticator: authenticator);
      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      await raw.hello(author: testPeerId(3));
      await raw.hello(documentId: 'other');
      await pumpEventQueue();

      expect(peer.state, PeerLinkState.open);
      expect(peer.remotePeer, testPeerId(99));
      expect(authenticator.seen, hasLength(1));
      expect(raw.received.whereType<PeerStateMessage>(), hasLength(1));
      expect(faults[peer], isEmpty);
    });

    linkTest('a hello that comes before the credentials waits for this one',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final document = doc(1);
      text(document).insert(0, 'hello');
      final authenticator = _SlowCredentials();
      final peer = link(pipe.local, document, authenticator: authenticator);

      final opened = peer.open();
      await raw.hello();
      await pumpEventQueue();
      expect(authenticator.seen, isEmpty);

      authenticator.ready.complete();
      expect(await opened, isTrue);
      await raw.first<PeerStateMessage>();
      expect(raw.received.first, isA<PeerHelloMessage>());
    });

    linkTest('a link that closes before its credentials are ready ends at once',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final authenticator = _SlowCredentials();
      final peer = link(pipe.local, doc(1), authenticator: authenticator);

      final opened = peer.open();
      await peer.close();
      authenticator.ready.complete();

      expect(await opened.timeout(_atOnce), isFalse);
      expect(raw.received, isEmpty);
    });

    linkTest('a hello too large after another message is refused too',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1), maxMessageSize: 4096);
      final hello = wireCodec.encode(
        PeerHelloMessage(
          documentId: _documentId,
          author: testPeerId(99),
          versionVector: VersionVector({}),
          auth: {'secret': 'x' * 8000},
        ),
      )!;

      final opened = peer.open();
      await raw.send(Message.ping(documentId: _documentId, timestamp: 7));
      final fragmenter =
          FrameFragmenter(maxFrameSize: FrameFragmenter.minFrameSize);
      for (final fragment in fragmenter.split(hello)) {
        await pipe.remote.send(fragment);
      }

      expect(await opened, isFalse);
      expect(peer.refusal?.code, PeerProtocol.errorHelloTooLarge);
    });

    linkTest('sendMessage sends nothing unless the link is open', () async {
      final connection = FakeTransportConnection();
      final peer = link(connection, doc(1), plugins: [RecordingPlugin()]);

      final helloSent = connection.sends.first;
      final opened = peer.open();
      await helloSent;
      await peer.sendMessage(presence('early'));
      expect(connection.sent, hasLength(1));

      connection.receive(wireCodec.encode(_hello())!);
      expect(await opened, isTrue);
      await peer.sendMessage(presence('open'));
      expect(connection.sent, hasLength(2));

      await peer.close();
      await peer.sendMessage(presence('late'));
      expect(connection.sent, hasLength(2));
    });

    linkTest('a refusal that comes once the link closed is not kept', () async {
      final connection = FakeTransportConnection(sync: true);
      final peer = link(connection, doc(1));
      final opened = peer.open();
      connection.receive(wireCodec.encode(_hello())!);
      expect(await opened, isTrue);

      final closed = peer.close();
      connection.receive(
        wireCodec.encode(
          const ErrorMessage(
            documentId: _documentId,
            code: PeerProtocol.errorPeerRefused,
            message: 'no',
          ),
        )!,
      );
      await closed;

      expect(peer.refusal, isNull);
    });

    linkTest('close drops the messages that wait', () async {
      final connection = FakeTransportConnection();
      final document = doc(1);
      final value = text(document);
      final peer = link(connection, document);
      final opened = peer.open();
      connection.receive(wireCodec.encode(_hello())!);
      expect(await opened, isTrue);

      connection.gate = Completer<void>();
      final firstSent = connection.sends.first;
      value
        ..insert(0, 'a')
        ..insert(1, 'b');
      await firstSent;
      final closed = peer.close();
      connection.gate!.complete();
      await closed;

      expect(
        connection.sent.messages(wireCodec).whereType<PeerChangeMessage>(),
        hasLength(1),
      );
    });

    for (final isOpen in [true, false]) {
      final name = isOpen ? 'an open link' : 'a link still opening';
      test('$name that closes leaves no timer and no listener', () {
        return fakeTime((time) async {
          final document = _ListenedDocument();
          final connection = FakeTransportConnection();
          late final PeerLink peer;
          late final Future<bool> opened;
          var faultsEnded = false;
          await time.complete(() async {
            peer = PeerLink(connection: connection, document: document);
            peer.faults.listen(null, onDone: () => faultsEnded = true);
            final helloSent = connection.sends.first;
            opened = peer.open();
            await helloSent;
            if (isOpen) {
              connection.receive(wireCodec.encode(_hello())!);
              await opened;
            }
          });
          expect(peer.state == PeerLinkState.open, isOpen);
          expect(time.async.pendingTimers, hasLength(1));
          expect(document.changes.hasListener, isTrue);

          await time.complete(peer.close);
          expect(await time.complete(() => opened), isOpen);
          await time.flush();

          expect(time.async.pendingTimers, isEmpty);
          expect(document.changes.hasListener, isFalse);
          expect(faultsEnded, isTrue);
          document.dispose();
        });
      });
    }

    linkTest('open runs once', () async {
      final peer = link(InMemoryLink().local, doc(1));
      unawaited(peer.open());

      expect(peer.open, throwsStateError);
      await peer.close();
    });
  });
}

/// A document that tells whether something listens to its [changes].
class _ListenedDocument extends CRDTDocument {
  _ListenedDocument() : super(peerId: testPeerId(1), documentId: _documentId);

  final StreamController<Change> changes = StreamController.broadcast();

  @override
  Stream<Change> get localChanges => changes.stream;
}

/// Leaves the data as it is, until it [isBroken]: then it throws [error].
class _BreakableCompressor implements Compressor {
  final Error error = StateError('broken compressor');
  bool isBroken = false;

  @override
  List<int> compress(List<int> data) => isBroken ? throw error : data;

  @override
  List<int> decompress(List<int> data) => data;
}

/// Throws from [step] once [fail] completes.
class _LateThrowingAuthenticator implements PeerAuthenticator {
  _LateThrowingAuthenticator(this.step);

  final String step;
  final Completer<void> reached = Completer<void>();
  final Completer<void> fail = Completer<void>();

  Future<void> _run(String current) async {
    if (current == step) {
      reached.complete();
      await fail.future;
      throw StateError('late');
    }
  }

  @override
  Future<Map<String, dynamic>?> credentials(PeerAuthContext context) async {
    await _run('credentials');
    return null;
  }

  @override
  Future<bool> accept(
    PeerAuthContext context,
    Map<String, dynamic>? credentials,
  ) async {
    await _run('accept');
    return true;
  }
}

/// Accepts a peer once [answer] completes.
class _SlowAuthenticator extends _SecretAuthenticator {
  final Completer<bool> answer = Completer<bool>();
  final Completer<void> asked = Completer<void>();

  @override
  Future<bool> accept(
    PeerAuthContext context,
    Map<String, dynamic>? credentials,
  ) {
    asked.complete();
    return answer.future;
  }
}

/// Has its credentials once [ready] completes.
class _SlowCredentials extends _SecretAuthenticator {
  final Completer<void> ready = Completer<void>();

  @override
  Future<Map<String, dynamic>?> credentials(PeerAuthContext context) async {
    await ready.future;
    return null;
  }
}

class _ThrowingCredentials extends _SecretAuthenticator {
  @override
  Future<Map<String, dynamic>?> credentials(PeerAuthContext context) async =>
      throw StateError('no key');
}

class _UnencodableCredentials extends _SecretAuthenticator {
  @override
  Future<Map<String, dynamic>?> credentials(PeerAuthContext context) async =>
      {'key': Object()};
}
