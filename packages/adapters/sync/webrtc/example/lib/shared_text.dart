// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// #docregion imports
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:dart_webrtc/dart_webrtc.dart' show createPeerConnection;
import 'package:web/web.dart';

// #enddocregion imports

// #docregion open
/// Opens [documentId] in memory, syncs it peer to peer through the signaling
/// server at [url], and binds its text to [textarea]. [status] shows the
/// connection and the number of linked peers.
Future<CRDTReplica<WebRtcPeerClient>> openSharedText({
  required String url,
  required String documentId,
  required HTMLTextAreaElement textarea,
  required HTMLElement status,
  Map<String, dynamic> configuration = WebRtcPeerConnector.defaultConfiguration,
}) async {
  final replica = await CRDTReplica.open(
    documentId: documentId,
    sync:
        (document) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: createPeerConnection,
          configuration: configuration,
        ),
  );
  final client = replica.client!;
  final text = CRDTFugueTextHandler(replica.document, 'text');

  textarea.onInput.listen((_) {
    if (!replica.isClosed) {
      replica.document.runInTransaction(() => text.change(textarea.value));
    }
  });
  replica.document.updates.listen((_) => _show(textarea, text.value));

  void showStatus() {
    status.textContent =
        '${client.connectionStatusValue.name}, '
        '${client.peersValue.length} peer(s) linked';
  }

  showStatus();
  client.connectionStatus.listen((_) => showStatus());
  client.peers.listen((_) => showStatus());
  return replica;
}
// #enddocregion open

/// Writes [value] into [textarea]. While it has the focus, its selection
/// stays on the same text: an edit before the caret moves it.
void _show(HTMLTextAreaElement textarea, String value) {
  final old = textarea.value;
  if (old == value) {
    return;
  }
  var same = 0;
  while (same < old.length &&
      same < value.length &&
      old.codeUnitAt(same) == value.codeUnitAt(same)) {
    same++;
  }
  final shift = value.length - old.length;
  int keep(int offset) =>
      offset <= same ? offset : (offset + shift).clamp(same, value.length);

  final focused = textarea.matches(':focus');
  final start = keep(textarea.selectionStart);
  final end = keep(textarea.selectionEnd);
  textarea.value = value;
  if (focused) {
    textarea.setSelectionRange(start, end);
  }
}
