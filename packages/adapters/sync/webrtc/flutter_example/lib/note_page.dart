// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_flutter/crdt_lf_flutter.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:flutter/material.dart';

import 'open_note.dart';

/// A page that edits one note with the other peers of its room.
class NotePage extends StatefulWidget {
  /// Creates the page of the note, introduced to its peers by the signaling
  /// server at [url].
  const NotePage({
    required this.url,
    this.configuration = WebRtcPeerConnector.defaultConfiguration,
    super.key,
  });

  /// The address of the signaling server.
  final String url;

  /// The RTC configuration of each link: the STUN and TURN servers.
  final Map<String, dynamic> configuration;

  @override
  State<NotePage> createState() => _NotePageState();
}

class _NotePageState extends State<NotePage> {
  // #docregion lifecycle
  late final Future<CRDTReplica<WebRtcPeerClient>> _replica = openNote(
    widget.url,
    configuration: widget.configuration,
  );

  @override
  void dispose() {
    unawaited(_replica.then((replica) => replica.close()));
    super.dispose();
  }
  // #enddocregion lifecycle

  // #docregion bind
  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _replica,
      builder: (context, snapshot) {
        final replica = snapshot.data;
        if (replica == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: const Text('Note'),
            actions: [LinkedPeers(client: replica.client!)],
          ),
          body: CrdtProvider.value(
            value: replica.document,
            child: CrdtTextFieldBuilder(
              id: 'note',
              builder:
                  (context, controller) => TextField(
                    controller: controller,
                    maxLines: null,
                    decoration: const InputDecoration(
                      hintText: 'Write here',
                      contentPadding: EdgeInsets.all(16),
                    ),
                  ),
            ),
          ),
        );
      },
    );
  }
  // #enddocregion bind
}

// #docregion status
/// Shows the number of peers linked to [client], or its connection status until
/// it is in the room.
class LinkedPeers extends StatelessWidget {
  /// Creates a chip that follows the links of [client].
  const LinkedPeers({required this.client, super.key});

  /// The client to follow.
  final WebRtcPeerClient client;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder(
      stream: client.connectionStatus,
      builder:
          (context, _) => StreamBuilder(
            stream: client.peers,
            builder:
                (context, _) => Chip(
                  label: Text(
                    client.connectionStatusValue.isConnected
                        ? '${client.peersValue.length} peer(s) linked'
                        : client.connectionStatusValue.name,
                  ),
                ),
          ),
    );
  }
}
// #enddocregion status
