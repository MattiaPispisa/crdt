// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_webrtc_sync_example/shared_text.dart';
import 'package:web/web.dart';

/// Opens the shared text of the page. The signaling server runs on port 8080
/// of the host that served the page.
Future<void> main() async {
  await openSharedText(
    url: 'ws://${window.location.hostname}:8080',
    documentId: 'shared-text',
    textarea: document.querySelector('#text')! as HTMLTextAreaElement,
    status: document.querySelector('#status')! as HTMLElement,
  );
}
