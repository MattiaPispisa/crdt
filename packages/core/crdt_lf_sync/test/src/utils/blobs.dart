// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';

/// The wire form of every change of a fresh document that holds [text].
List<String> blobsOfText(String text) {
  final peer = CRDTDocument(peerId: PeerId.generate());
  CRDTFugueTextHandler(peer, 'content').insert(0, text);
  return peer
      .exportChanges()
      .map((change) => base64Encode(change.toBytes()))
      .toList();
}
