// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:greyhound_worker/greyhound_worker.dart';
import 'package:ninja_greyhound_server/src/access_code.dart';
import 'package:ninja_greyhound_server/src/attempts.dart';
import 'package:ninja_greyhound_server/src/join_opening.dart';

// The app pings every 60 s: two missed pings and a margin.
const _silenceLimit = Duration(seconds: 150);

// This server logs nothing: `logError` is not used.
WorkerRoom createSignalingRoom(KeyValueStorage storage, LogError logError) =>
    HibernatingRoom(
      createHost: (room) => SignalingHost(
        authorize: accessCodeCheck(room, Attempts()),
      ),
      openingType: SignalingMessageType.signalingJoin.value,
      rebuildOpening: rebuildJoinOpening,
      silenceLimit: _silenceLimit,
      savesAddress: true,
      onError: (_, __) {},
    );
