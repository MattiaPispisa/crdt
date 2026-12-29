// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('browser')
library;

import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:crdt_webrtc_sync_example/shared_text.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

import 'helpers/wait_for.dart';

/// No ICE servers, so the test runs offline (see `dart_test.yaml`).
const _offline = <String, dynamic>{'iceServers': <Object>[]};

/// Types [value] into [textarea], the way a user does.
void _type(HTMLTextAreaElement textarea, String value) {
  textarea
    ..value = value
    ..dispatchEvent(Event('input'));
}

typedef _Page =
    ({
      HTMLTextAreaElement textarea,
      HTMLElement status,
      CRDTReplica<WebRtcPeerClient> replica,
    });

/// Waits until the textarea of [page] shows [text].
Future<void> _shows(_Page page, String text) =>
    waitFor(page.replica.document.updates, () => page.textarea.value == text);

void main() {
  late String url;

  setUp(() async {
    final server = spawnHybridUri('helpers/server_hybrid.dart');
    url = 'ws://127.0.0.1:${await server.stream.first}';
  });

  Future<_Page> open() async {
    final textarea = HTMLTextAreaElement();
    final status = HTMLParagraphElement();
    document.body!
      ..append(status)
      ..append(textarea);
    final replica = await openSharedText(
      url: url,
      documentId: 'shared-text',
      textarea: textarea,
      status: status,
      configuration: _offline,
    );
    addTearDown(() async {
      await replica.close();
      textarea.remove();
      status.remove();
    });
    return (textarea: textarea, status: status, replica: replica);
  }

  test('two pages edit one text', () async {
    final alice = await open();
    final bob = await open();

    for (final page in [alice, bob]) {
      await waitFor(
        page.replica.client!.peers,
        () => page.status.textContent == 'connected, 1 peer(s) linked',
      );
    }

    _type(alice.textarea, 'Hello');
    await _shows(bob, 'Hello');

    _type(bob.textarea, 'Hello, world');
    await _shows(alice, 'Hello, world');
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('a remote edit before the caret moves it', () async {
    final alice = await open();
    final bob = await open();
    final client = bob.replica.client!;
    await waitFor(client.peers, () => client.peersValue.length == 1);

    _type(alice.textarea, 'world');
    await _shows(bob, 'world');
    bob.textarea
      ..focus()
      ..setSelectionRange(2, 4);

    _type(alice.textarea, 'Hello, world');
    await _shows(bob, 'Hello, world');

    expect(bob.textarea.selectionStart, 9);
    expect(bob.textarea.selectionEnd, 11);
  }, timeout: const Timeout(Duration(minutes: 1)));
}
