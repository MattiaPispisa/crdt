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
import 'package:crdt_lf_sync/src/peer/common/common.dart';
import 'package:crdt_lf_sync/src/plugins/awareness/common/common.dart';
import 'package:test/test.dart';

import '../../utils/in_memory_transport.dart';
import '../../utils/recording_plugin.dart';
import '../../utils/scripted_connector.dart' show ThrowingPlugin;
import '../../utils/wire.dart';

const _documentId = 'doc-1';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

final _codec = JsonMessageCodec<Message>(
  toJson: (message) => message.toJson(),
  fromJson: (json) => PeerMessage.fromJson(json) ?? Message.fromJson(json),
);

PeerHelloMessage _hello({String documentId = _documentId}) => PeerHelloMessage(
      documentId: documentId,
      author: _peerId(99),
      versionVector: VersionVector({}),
    );

/// The data sent on one side of a link.
class _Sent {
  final List<List<int>> data = [];

  void call(List<int> data) => this.data.add(data);

  /// The messages of type [T] sent whole.
  Iterable<T> of<T extends Message>() => data.messages(_codec).whereType<T>();
}

/// A peer that speaks raw frames, to drive one [PeerLink].
class _RawPeer {
  _RawPeer(this.connection) {
    connection.incoming.listen(_data.add);
  }

  final InMemoryConnection connection;
  final List<List<int>> _data = [];

  /// The messages received whole.
  Iterable<Message> get received => _data.messages(_codec);

  Future<void> send(Message message) =>
      connection.send(_codec.encode(message)!);

  Future<void> hello({
    PeerId? author,
    String documentId = _documentId,
    int protocolVersion = Protocol.protocolVersion,
  }) {
    return send(
      PeerHelloMessage(
        documentId: documentId,
        author: author ?? _peerId(99),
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

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> _settle([int milliseconds = 50]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

void main() {
  group('PeerLink', () {
    late List<CRDTDocument> documents;
    late List<PeerLink> links;
    late Map<PeerLink, List<SyncFault>> faults;

    setUp(() {
      documents = [];
      links = [];
      faults = {};
    });

    tearDown(() async {
      for (final link in links) {
        await link.close();
      }
      for (final document in documents) {
        document.dispose();
      }
    });

    CRDTDocument doc(int n, {PeerId? peerId}) {
      final document = CRDTDocument(
        peerId: peerId ?? _peerId(n),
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

    test('converges from empty, then sends live edits both ways', () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'hello');
      final textB = text(b);

      final linked = await connect(a, b);
      expect(linked.opened, [true, true]);
      expect(linked.a.state, PeerLinkState.open);
      expect(linked.a.remotePeer, b.peerId);
      expect(linked.b.remotePeer, a.peerId);

      await _waitUntil(() => textB.value == 'hello');

      textB.insert(5, ' world');
      await _waitUntil(() => textA.value == 'hello world');
      textA.insert(0, '> ');
      await _waitUntil(() => textB.value == '> hello world');

      expect(linked.sentByA.of<PeerChangeMessage>(), hasLength(1));
      expect(linked.sentByB.of<PeerChangeMessage>(), hasLength(1));
    });

    test('converges diverged histories to the same text', () async {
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

      await _waitUntil(
        () => textA.value == expected && textB.value == expected,
      );
      expect(expected, hasLength(10));
      expect(linked.a.lastFault, isNull);
      expect(linked.b.lastFault, isNull);
    });

    test('sends the snapshot to a peer that lacks pruned changes', () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'hello');
      a.takeSnapshot();
      textA.insert(5, ' world');
      final textB = text(b);

      final linked = await connect(a, b);

      await _waitUntil(() => textB.value == 'hello world');
      final state = linked.sentByA.of<PeerStateMessage>().single;
      expect(state.snapshot!.id, a.snapshot!.id);
      expect(state.changes, hasLength(1));
    });

    test('sends no snapshot to a peer that holds the pruned changes', () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'hello');
      b.importChanges(a.exportChanges());
      a.takeSnapshot();
      textA.insert(5, ' world');
      final textB = text(b);

      final linked = await connect(a, b);

      await _waitUntil(() => textB.value == 'hello world');
      final state = linked.sentByA.of<PeerStateMessage>().single;
      expect(state.snapshot, isNull);
      expect(state.changes, hasLength(1));
    });

    test('sends the snapshot even when its latest changes are in the log',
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

      await _waitUntil(() => textB.value == 'hello world');
      final state = linked.sentByA.of<PeerStateMessage>().single;
      expect(state.snapshot, isNotNull);
    });

    test('concurrent snapshots are a fault, and close the link with a refusal',
        () async {
      final a = doc(1);
      final b = doc(2);
      text(a).insert(0, 'apple');
      a.takeSnapshot();
      final textB = text(b)..insert(0, 'berry');
      b.takeSnapshot();

      final linked = await connect(a, b);
      await Future.wait([linked.a.done, linked.b.done])
          .timeout(const Duration(seconds: 5));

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
      expect(linked.a.refusal!.code, PeerProtocol.errorConcurrentSnapshot);
      expect(linked.b.refusal!.code, PeerProtocol.errorConcurrentSnapshot);
      // No change of the other peer lands on the missing history.
      expect(textB.value, 'berry');
      expect(
        linked.sentByA.of<PeerStateMessage>().where((s) => s.snapshot != null),
        hasLength(1),
      );
    });

    test(
        'a peer that cannot read the document gets incompatibility, the '
        'other closes only that link', () async {
      final a = doc(1);
      final b = doc(2);
      final c = doc(3);
      final listA = CRDTListHandler<String>(a, 'list', handlerType: 'todos')
        ..insert(0, 'milk');
      final listC = CRDTListHandler<String>(c, 'list', handlerType: 'todos');

      final linkedB = await connect(
        a,
        b,
        capabilitiesB: DocumentCapabilities({
          'notes': const HandlerFormats(operationKinds: {0}),
        }),
      );
      final linkedC = await connect(a, c);

      await linkedB.b.done;
      await linkedB.a.done;
      expect(linkedB.b.incompatibility!.isMissingOperationKinds, isTrue);
      expect(linkedB.b.incompatibility!.message, contains('todos'));
      expect(linkedB.b.refusal!.code, Protocol.errorUnsupportedClient);
      expect(linkedB.a.incompatibility, isNull);
      expect(linkedB.a.refusal!.code, Protocol.errorUnsupportedClient);
      expect(b.isEmpty, isTrue);

      expect(linkedC.opened, [true, true]);
      await _waitUntil(() => listC.value.join() == 'milk');
      listA.insert(1, 'bread');
      await _waitUntil(() => listC.value.join(',') == 'milk,bread');
      expect(linkedC.a.state, PeerLinkState.open);
    });

    test('refuses a peer with the same peer id', () async {
      final a = doc(1);
      final b = doc(2, peerId: _peerId(1));

      final linked = await connect(a, b);

      expect(linked.opened, [false, false]);
      expect(linked.a.refusal!.code, PeerProtocol.errorSamePeerId);
      expect(linked.b.refusal!.code, PeerProtocol.errorSamePeerId);
      expect(linked.a.incompatibility, isNull);
      expect(linked.a.state, PeerLinkState.closed);
    });

    test('an authenticator reads the credentials of the other hello', () async {
      const secret = {'secret': 'secret'};
      final authA = _SecretAuthenticator(sends: 'secret', expects: 'secret');
      final authB = _SecretAuthenticator(sends: 'secret', expects: 'secret');

      final linked = await connect(doc(1), doc(2), authA: authA, authB: authB);

      expect(linked.opened, [true, true]);
      expect(authA.seen, [secret]);
      expect(authB.seen, [secret]);
      expect(linked.sentByA.of<PeerHelloMessage>().single.auth, secret);
    });

    test('an authenticator gets the document and both peers', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final expecting = _SecretAuthenticator();
      final peer = link(
        pipe.local,
        doc(1),
        expectedPeer: _peerId(2),
        authenticator: expecting,
      );
      final open = _SecretAuthenticator();
      final otherPipe = InMemoryLink();
      final otherRaw = _RawPeer(otherPipe.remote);
      final other = link(otherPipe.local, doc(1), authenticator: open);

      final opened = Future.wait([peer.open(), other.open()]);
      await raw.hello(author: _peerId(2));
      await otherRaw.hello(author: _peerId(3));
      expect(await opened, [true, true]);

      void expectContext(PeerAuthContext context, PeerId? remotePeer) {
        expect(context.documentId, _documentId);
        expect(context.localPeer, _peerId(1));
        expect(context.remotePeer, remotePeer);
      }

      expectContext(expecting.sendContexts.single, _peerId(2));
      expectContext(expecting.acceptContexts.single, _peerId(2));
      expectContext(open.sendContexts.single, null);
      expectContext(open.acceptContexts.single, _peerId(3));
    });

    test('an authenticator that refuses closes the link', () async {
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

    test('an authenticator that throws closes the link, with no refusal',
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
      test('credentials $name close the link before the hello', () async {
        final pipe = InMemoryLink();
        final raw = _RawPeer(pipe.remote);
        final peer = link(pipe.local, doc(1), authenticator: authenticator);

        expect(await peer.open(), isFalse);
        final fault = await onlyFault(peer);
        expect(fault.reason, contains('credentials'));
        expect(fault.kind, SyncFaultKind.connection);
        expect(raw.received, isEmpty);
      });
    }

    test('a large state goes through fragments', () async {
      final a = doc(1);
      final b = doc(2);
      final large = List.filled(30 * 1024, 'x').join();
      text(a).insert(0, large);
      final textB = text(b);

      // A whole frame would overflow the queue.
      final linked = await connect(a, b, maxBufferSize: 128 * 1024);

      await _waitUntil(() => textB.value.length == large.length);
      expect(linked.sentByA.data.fragments.length, greaterThan(2));
      expect(linked.a.state, PeerLinkState.open);
    });

    test('a hello over maxFrameSize goes as fragments, the link opens',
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

    test('a hello that keeps arriving past handshakeTimeout opens the link',
        () async {
      const handshakeTimeout = Duration(milliseconds: 200);
      final pipe = InMemoryLink();
      final peer = link(
        pipe.local,
        doc(1),
        handshakeTimeout: handshakeTimeout,
      );
      final hello = _codec.encode(
        PeerHelloMessage(
          documentId: _documentId,
          author: _peerId(99),
          versionVector: VersionVector({}),
          auth: {'secret': 'x' * 10000},
        ),
      )!;

      final watch = Stopwatch()..start();
      final opened = peer.open();
      final fragmenter =
          FrameFragmenter(maxFrameSize: FrameFragmenter.minFrameSize);
      for (final fragment in fragmenter.split(hello)) {
        await _settle(40);
        await pipe.remote.send(fragment);
      }

      expect(await opened, isTrue);
      expect(watch.elapsed, greaterThan(handshakeTimeout));
    });

    test('a hello over the receiver maxMessageSize closes both links',
        () async {
      final linked = await connect(
        doc(1),
        doc(2),
        authA: _SecretAuthenticator(sends: 'x' * 8000),
        maxFrameSizeA: FrameFragmenter.minFrameSize,
        maxMessageSizeB: 4096,
      );
      await Future.wait([linked.a.done, linked.b.done])
          .timeout(const Duration(seconds: 2));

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
      test('$code is kept when the link closes during a slow accept', () async {
        final authenticator = _SlowAuthenticator();
        final pipe = InMemoryLink();
        final raw = _RawPeer(pipe.remote);
        final peer = link(pipe.local, doc(1), authenticator: authenticator);

        final opened = peer.open();
        await raw.hello();
        await _waitUntil(() => authenticator.asked);
        await raw.send(
          ErrorMessage(documentId: _documentId, code: code, message: 'no'),
        );
        await pipe.remote.close();

        await peer.done.timeout(const Duration(seconds: 2));
        authenticator.answer.complete(true);
        expect(await opened, isFalse);
        expect(peer.refusal?.code, code);
        expect(
          peer.incompatibility?.code,
          SyncIncompatibility.isTerminalCode(code) ? code : null,
        );
      });
    }

    test('a state over the receiver maxMessageSize goes in several messages',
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

      await _waitUntil(() => textB.value == textA.value);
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

    test('a change over the receiver maxMessageSize is one fault, never sent',
        () async {
      final a = doc(1);
      final b = doc(2);
      final textA = text(a)..insert(0, 'x' * 3000);
      final faults = <SyncFault>[];

      final linked = await connect(
        a,
        b,
        pingIntervalB: const Duration(milliseconds: 10),
        maxMessageSizeB: 16 * 1024,
      );
      linked.a.faults.listen(faults.add);
      textA.insert(0, 'y' * 3000);

      // Each ping of b asks a for the missing changes.
      await _waitUntil(() => linked.sentByB.of<PingMessage>().length >= 5);
      expect(linked.sentByA.of<PeerStateMessage>(), isEmpty);
      expect(linked.sentByA.of<PeerChangeMessage>(), isEmpty);
      expect(linked.a.lastFault!.reason, contains('maxMessageSize'));
      expect(faults, hasLength(1));
      expect(linked.b.lastFault, isNull);
      expect(linked.a.state, PeerLinkState.open);
    });

    test('a snapshot over the receiver maxMessageSize is a fault, never sent',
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
      await _waitUntil(() => linked.sentByB.of<PingMessage>().length >= 3);
      expect(linked.sentByA.of<PeerStateMessage>(), isEmpty);
      expect(linked.a.lastFault!.error.toString(), contains('snapshot'));
    });

    test('a fragmented message over maxMessageSize is a fault, answered',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1), maxMessageSize: 4096);
      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      final other = doc(2, peerId: _peerId(99));
      text(other).insert(0, 'x' * 500);
      final frame = _codec.encode(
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

      await _waitUntil(() => raw.received.whereType<ErrorMessage>().isNotEmpty);
      expect(
        raw.received.whereType<ErrorMessage>().single.code,
        Protocol.errorMessageTooLarge,
      );
      expect(peer.lastFault!.error, isA<FragmentReassemblyException>());
      expect(peer.state, PeerLinkState.open);
    });

    test('sends only the changes its document writes, never forwards',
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
      await _waitUntil(() => textA.value == 'from c');
      await _settle();

      expect(textB.value, isEmpty);
      expect(ab.sentByA.of<PeerChangeMessage>(), isEmpty);
      expect(ab.sentByA.of<PeerStateMessage>(), isEmpty);
    });

    test('a ping from a peer that is behind gets the missing changes',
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
      await _waitUntil(() => textB.value == 'from c');

      final pings = linked.sentByB.of<PingMessage>();
      expect(pings, isNotEmpty);
      expect(pings.first.versionVector, isNotNull);
      expect(linked.sentByA.of<PongMessage>(), isNotEmpty);
      expect(linked.sentByA.of<PeerStateMessage>(), hasLength(1));

      // b caught up: its next pings get only a pong.
      await _settle(80);
      expect(linked.sentByA.of<PeerStateMessage>(), hasLength(1));
    });

    test('a change with a gap waits for the ping that closes it', () async {
      final a = doc(1);
      final b = doc(2);
      final c = doc(3);
      final textA = text(a);
      final textB = text(b);
      text(c).insert(0, 'c');

      await connect(
        a,
        b,
        pingIntervalB: const Duration(milliseconds: 40),
      );

      // a writes on top of a change b does not have.
      a.importChanges(c.exportChanges());
      textA.insert(1, 'a');
      await _waitUntil(() => textB.value == 'ca');
    });

    test('the hello of the peer that never comes times out', () async {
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
      expect(hello.author, _peerId(1));
      expect(hello.capabilities!.complete, isFalse);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, isA<TimeoutException>());
      expect(fault.stackTrace, isNotNull);
    });

    test('a hello whose send never completes still times out', () async {
      final connection = _StuckConnection();
      final peer = PeerLink(
        connection: connection,
        document: doc(1),
        handshakeTimeout: const Duration(milliseconds: 50),
      );
      links.add(peer);

      expect(
        await peer.open().timeout(
              const Duration(seconds: 2),
              onTimeout: () => fail('open() never returned'),
            ),
        isFalse,
      );
      expect(peer.state, PeerLinkState.closed);
      expect(connection.sent, hasLength(1));
    });

    test('a peer that stops answering is closed by the ping timeout', () async {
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

      await peer.done.timeout(const Duration(seconds: 2));
      expect(raw.received.whereType<PingMessage>(), isNotEmpty);
      expect(peer.refusal, isNull);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, isA<TimeoutException>());
      expect(fault.reason, contains('${_peerId(99)}'));
    });

    test('a newer protocol version makes this peer incompatible', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello(protocolVersion: Protocol.protocolVersion + 1);

      expect(await opened, isFalse);
      expect(peer.incompatibility!.isProtocolVersionMismatch, isTrue);
      expect(raw.received.whereType<ErrorMessage>(), isEmpty);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.refusal);
      expect(fault.error, same(peer.incompatibility));
    });

    test('an older protocol version is refused, this peer stays compatible',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello(protocolVersion: Protocol.protocolVersion - 1);

      expect(await opened, isFalse);
      expect(peer.incompatibility, isNull);
      expect(peer.refusal!.code, Protocol.errorUnsupportedProtocolVersion);
      await _waitUntil(() => raw.received.whereType<ErrorMessage>().isNotEmpty);
    });

    test('a terminal error from the peer makes this peer incompatible',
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

    test('a hello for another document is refused', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello(documentId: 'other');

      expect(await opened, isFalse);
      expect(peer.refusal!.code, Protocol.errorDocumentNotFound);
      expect(peer.incompatibility, isNull);
    });

    test('a hello of an unexpected peer is refused before any state', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final document = doc(1);
      text(document).insert(0, 'private');
      final peer = link(pipe.local, document, expectedPeer: _peerId(2));

      final opened = peer.open();
      await raw.hello(author: _peerId(3));

      expect(await opened, isFalse);
      expect(peer.refusal!.code, PeerProtocol.errorPeerRefused);
      final fault = await onlyFault(peer);
      expect(fault.reason, 'check the peer of a link');
      expect(fault.kind, SyncFaultKind.refusal);
      await _settle();
      expect(raw.received.whereType<PeerStateMessage>(), isEmpty);
    });

    test('an unreadable frame or error is a fault, the link stays open',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));
      final faults = <SyncFault>[];
      peer.faults.listen(faults.add);

      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      await pipe.remote.send(utf8.encode('not json'));
      await pipe.remote.send(utf8.encode('{"type": 59, "documentId": ""}'));
      await raw.send(
        const ErrorMessage(
          documentId: _documentId,
          code: Protocol.errorInvalidMessage,
          message: 'bad frame',
        ),
      );

      await _waitUntil(() => faults.length == 3);
      expect(faults.last.error, isA<ErrorMessage>());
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

    for (final (label, plugins, expectedFaults) in [
      ('no plugin', <ClientSyncPlugin>[], 1),
      // The error of the plugin's codec, then the protocol frame.
      ('a plugin that cannot read it', [RecordingPlugin()], 2),
    ]) {
      test('an unreadable plugin frame is ignored, with $label', () async {
        final pipe = InMemoryLink();
        final raw = _RawPeer(pipe.remote);
        final peer = link(pipe.local, doc(1), plugins: plugins);
        final faults = <SyncFault>[];
        peer.faults.listen(faults.add);

        final opened = peer.open();
        await raw.hello();
        expect(await opened, isTrue);

        await pipe.remote
            .send(utf8.encode('{"type": 100, "documentId": "$_documentId"}'));
        // The fault of a protocol frame shows that the first one is done.
        await pipe.remote.send(utf8.encode('{"type": 59, "documentId": ""}'));
        await _waitUntil(() => faults.length >= expectedFaults);
        expect(faults, hasLength(expectedFaults));
        expect(peer.state, PeerLinkState.open);
      });
    }

    test('a plugin gets the messages of its document, on an open link',
        () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final plugin = RecordingPlugin();
      final peer = link(pipe.local, doc(1), plugins: [plugin]);

      final opened = peer.open();
      await raw.send(presence('before the hello'));
      await raw.hello();
      await raw.send(presence('other document', documentId: 'doc-2'));
      await raw.send(presence('open'));
      expect(await opened, isTrue);

      await _waitUntil(() => plugin.received.isNotEmpty);
      final message = plugin.received.single as AwarenessUpdateMessage;
      expect(message.state.metadata, {'name': 'open'});
    });

    test('a message no plugin can encode throws, the link stays open',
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

    test('closes when the connection closes', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      await pipe.remote.close();
      await peer.done.timeout(const Duration(seconds: 2));
      expect(peer.state, PeerLinkState.closed);
      await pumpEventQueue();
      expect(faults[peer], isEmpty);
    });

    test('a connection that closes before the link opens is a failed attempt',
        () async {
      final pipe = InMemoryLink();
      final peer = link(pipe.local, doc(1), expectedPeer: _peerId(2));

      final opened = peer.open();
      await pipe.remote.close();

      expect(await opened, isFalse);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, isA<TransportClosedException>());
      expect(fault.reason, contains('${_peerId(2)}'));
    });

    test('closes on a transport error', () async {
      final pipe = InMemoryLink();
      final raw = _RawPeer(pipe.remote);
      final peer = link(pipe.local, doc(1));

      final opened = peer.open();
      await raw.hello();
      expect(await opened, isTrue);

      final cause = StateError('ice failed');
      final trace = StackTrace.current;
      pipe.breakLink(cause, trace);
      await peer.done.timeout(const Duration(seconds: 2));
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, same(cause));
      expect(fault.stackTrace, same(trace));
    });

    test('a send that fails on a live connection closes the link, one fault',
        () async {
      final connection = _GatedConnection();
      final document = doc(1);
      final peer = link(connection, document);
      final opened = peer.open();
      connection.receive(_hello());
      expect(await opened, isTrue);

      final cause = StateError('broken pipe');
      connection.sendError = cause;
      text(document).insert(0, 'x');

      await peer.done.timeout(const Duration(seconds: 2));
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, same(cause));
      expect(fault.stackTrace, isNotNull);
    });

    test('a refusal whose send fails is one fault', () async {
      final connection = _GatedConnection();
      final peer = link(connection, doc(1));
      final opened = peer.open();
      await pumpEventQueue();
      connection
        ..sendError = StateError('broken pipe')
        ..receive(_hello(documentId: 'other'));

      expect(await opened, isFalse);
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.refusal);
      expect(fault.error, same(peer.refusal));
    });

    test('a link that ends with a send pending is no fault', () async {
      final connection = _GatedConnection();
      final document = doc(1);
      final peer = link(connection, document);
      final opened = peer.open();
      connection.receive(_hello());
      expect(await opened, isTrue);

      connection.gate = Completer<void>();
      text(document).insert(0, 'x');
      await pumpEventQueue();
      // The peer goes: the send fails before `incoming` ends.
      connection.isConnected = false;
      connection.gate!.completeError(StateError('the channel is closed'));
      await pumpEventQueue();
      expect(peer.state, PeerLinkState.open);

      await connection.close();
      await peer.done.timeout(const Duration(seconds: 2));
      await pumpEventQueue();
      expect(faults[peer], isEmpty);
    });

    test('a message whose encoding throws is a fault, the link stays open',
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

    test('a plugin that throws on a message is a fault, the others get it',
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

    for (final step in ['credentials', 'accept']) {
      test('$step that throws after the link closed is no fault', () async {
        final pipe = InMemoryLink();
        final raw = _RawPeer(pipe.remote);
        final authenticator = _LateThrowingAuthenticator(step);
        final peer = link(pipe.local, doc(1), authenticator: authenticator);
        final opened = peer.open();
        await raw.hello();
        await pumpEventQueue();

        await peer.close();
        authenticator.fail.complete();

        expect(await opened, isFalse);
        await pumpEventQueue();
        expect(faults[peer], isEmpty);
        expect(peer.lastFault, isNull);
      });
    }

    test('messages that overflow a queue that does not move close the link',
        () async {
      final connection = _StuckConnection();
      final a = doc(1);
      final textA = text(a);
      final peer = PeerLink(
        connection: connection,
        document: a,
        maxBufferSize: 8 * 1024,
      );
      track(peer);

      final opened = peer.open();
      connection.receive(
        PeerHelloMessage(
          documentId: _documentId,
          author: _peerId(99),
          versionVector: VersionVector({}),
        ),
      );
      expect(await opened, isTrue);

      for (var i = 0; i < 100; i++) {
        textA.insert(0, 'x');
      }

      await peer.done.timeout(const Duration(seconds: 2));
      expect(connection.sent, hasLength(1));
      final fault = await onlyFault(peer);
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, isA<OutboundBufferOverflow>());
    });

    test('open runs once', () async {
      final peer = link(InMemoryLink().local, doc(1));
      unawaited(peer.open());

      expect(peer.open, throwsStateError);
      await peer.close();
    });
  });
}

/// A connection whose sends never complete.
class _StuckConnection implements TransportConnection {
  final StreamController<List<int>> _incoming = StreamController.broadcast();
  final List<List<int>> sent = [];

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  bool get isConnected => !_incoming.isClosed;

  @override
  Future<void> send(List<int> data) {
    sent.add(data);
    return Completer<void>().future;
  }

  void receive(Message message) => _incoming.add(_codec.encode(message)!);

  @override
  Future<void> close() => _incoming.close();
}

/// A connection whose sends wait for [gate] and throw [sendError], when set.
class _GatedConnection implements TransportConnection {
  final StreamController<List<int>> _incoming = StreamController.broadcast();
  Completer<void>? gate;
  Error? sendError;

  @override
  bool isConnected = true;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  Future<void> send(List<int> data) async {
    await gate?.future;
    if (sendError case final error?) {
      throw error;
    }
  }

  void receive(Message message) => _incoming.add(_codec.encode(message)!);

  @override
  Future<void> close() => _incoming.close();
}

/// Throws from [step] once [fail] completes.
class _LateThrowingAuthenticator implements PeerAuthenticator {
  _LateThrowingAuthenticator(this.step);

  final String step;
  final Completer<void> fail = Completer<void>();

  Future<void> _run(String current) async {
    if (current == step) {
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
  bool asked = false;

  @override
  Future<bool> accept(
    PeerAuthContext context,
    Map<String, dynamic>? credentials,
  ) {
    asked = true;
    return answer.future;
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
