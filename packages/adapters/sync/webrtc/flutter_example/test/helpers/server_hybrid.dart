// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:io';

import 'package:stream_channel/stream_channel.dart';

Future<void> hybridMain(StreamChannel<Object?> channel) async {
  // A process: code run by `spawnHybridUri` cannot import the server, as it
  // does not see the packages of this project.
  final process = await Process.start(Platform.resolvedExecutable, [
    'bin/server.dart',
    '0',
  ], workingDirectory: '../example');
  try {
    final line = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .firstWhere((line) => line.contains('ws://'));
    channel.sink.add(int.parse(line.split(':').last));

    // Ends with the first message, or when the channel closes without one.
    await channel.stream.isEmpty;
  } finally {
    process.kill(ProcessSignal.sigint);
    channel.sink.add(await process.exitCode);
  }
}
