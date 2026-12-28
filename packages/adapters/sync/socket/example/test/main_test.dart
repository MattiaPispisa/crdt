// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/web_socket_client.dart';
import 'package:crdt_socket_sync_example/src/example_ids.dart';
import 'package:test/test.dart';

/// The example server, on a free port: `lib/main.dart` takes a fixed one.
const _kScript = '''
import 'package:crdt_socket_sync_example/src/run.dart' as server;

void main() => server.run(port: 0, host: '127.0.0.1', verbose: false);
''';

/// The first start compiles the server.
const _kLimit = Duration(minutes: 1);

void main() {
  test(
    'the example server starts, serves a client and stops on SIGINT',
    () async {
      // The server writes its database in the folder it runs in.
      final folder = await Directory.systemTemp.createTemp('socket_example');
      addTearDown(() => folder.delete(recursive: true));
      final script = File('${folder.path}/main.dart');
      await script.writeAsString(_kScript);
      final packages = (await Isolate.packageConfig)!.toFilePath();

      final server = await Process.start(Platform.resolvedExecutable, [
        '--packages=$packages',
        script.path,
      ], workingDirectory: folder.path);
      addTearDown(() async {
        server.kill(ProcessSignal.sigkill);
        await server.exitCode;
      });
      server.stderr.transform(utf8.decoder).listen(printOnFailure);

      final lines =
          server.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .asBroadcastStream();
      final listening = RegExp(r'Listening on [^:]+:(\d+)');
      final line = await lines.firstWhere(listening.hasMatch).timeout(_kLimit);
      lines.listen(printOnFailure);
      final port = listening.firstMatch(line)!.group(1);

      final document = CRDTDocument(
        peerId: PeerId.generate(),
        documentId: ExampleDocumentIds.todoList,
      );
      final client = WebSocketClient(
        url: 'ws://127.0.0.1:$port',
        document: document,
        author: document.peerId,
      );
      addTearDown(client.dispose);
      expect(await client.connect().timeout(_kLimit), isTrue);

      expect(server.kill(ProcessSignal.sigint), isTrue);
      expect(await server.exitCode.timeout(_kLimit), 0);
    },
    // Windows cannot send SIGINT to a process.
    testOn: 'vm && !windows',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
