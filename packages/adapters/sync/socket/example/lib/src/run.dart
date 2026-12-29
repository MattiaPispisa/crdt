// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_socket_sync/web_socket_server.dart';
import 'package:crdt_socket_sync_example/src/example_ids.dart';
import 'package:crdt_socket_sync_example/src/registry.dart';
import 'package:en_logger/en_logger.dart' as l;
import 'package:hive/hive.dart';

const _kDefaultDbLocation = './db';
const _kDefaultPort = 8080;
final _kDefaultHost = InternetAddress.anyIPv4.host;
const _kDocumentId = '30669830-9256-4320-9ed5-f1860cd47d9f';
final _kDocumentPeerId = PeerId.parse('97a6b8b3-fffc-4ebe-8dd4-f94e6a01c52f');

late CRDTHiveBackend _backend;
late PersistentServerRegistry _registry;
late WebSocketServer _server;

Future<void> run({
  int? port,
  String? host,
  List<ServerSyncPlugin>? plugins,
  Compressor? compressor,
  bool verbose = true,
}) async {
  // setup logger
  final logger = l.EnLogger(
    defaultPrefixFormat: const l.PrefixFormat.snakeSquare(),
  )..addHandler(
    l.DevLogHandler.custom(
      logCallback: (
        String message, {
        DateTime? time,
        int? sequenceNumber,
        int level = 0,
        String name = '',
        Zone? zone,
        Object? error,
        StackTrace? stackTrace,
      }) {
        stdout.writeln(message);
      },
    ),
  );

  // db initialization
  Hive.init(_kDefaultDbLocation);
  CRDTHive.initialize();
  _backend = await CRDTHive.open();
  _registry = await openHiveRegistry(
    backend: _backend,
    logger: logger.getConfiguredInstance(prefix: 'Registry'),
  );

  await _setupDocument();
  await _setupExampleDocuments();

  if (verbose) {
    await showPersistence(
      registry: _registry,
      logger: logger.getConfiguredInstance(prefix: 'Registry'),
    );
  }

  _server = WebSocketServer(
    serverFactory:
        () => HttpServer.bind(host ?? _kDefaultHost, port ?? _kDefaultPort),
    serverRegistry: _registry,
    plugins: plugins ?? [ServerAwarenessPlugin()],
    // Optional gzip compression (see GzipCompression). When enabled here, every
    // connecting client must inject the same compressor — compression is
    // symmetric. Defaults to NoCompression when null.
    compressor: compressor,
  );
  _setupSigintHandler(logger: logger.getConfiguredInstance(prefix: 'Bin'));

  await _startServer(
    logger: logger.getConfiguredInstance(prefix: 'WebSocketServer'),
    verbose: verbose,
  );
}

/// setup a document with id [_kDocumentId] and register a handler for the
/// list of todos.
///
/// The same handler is used across all sync examples.
Future<void> _setupDocument() async {
  final hasDocument = await _registry.hasDocument(_kDocumentId);

  if (!hasDocument) {
    await _registry.addDocument(_kDocumentId, author: _kDocumentPeerId);
  }

  final document = (await _registry.getDocument(_kDocumentId))!;
  CRDTListHandler<Map<String, dynamic>>(
    document,
    ExampleHandlerIds.todoList,
    handlerType: ExampleHandlerTypes.todoList,
  );
}

/// Registers the three sync-example documents (todo / sortable / document),
/// each with its root handler, so the Flutter example clients can connect.
///
/// Keep the ids/handler ids in sync with
/// shared_examples_infrastructure/lib/examples/ids.dart.
Future<void> _setupExampleDocuments() async {
  Future<CRDTDocument> ensure(String documentId) async {
    if (!await _registry.hasDocument(documentId)) {
      await _registry.addDocument(documentId);
    }
    return (await _registry.getDocument(documentId))!;
  }

  CRDTListHandler<Map<String, dynamic>>(
    await ensure(ExampleDocumentIds.todoList),
    ExampleHandlerIds.todoList,
    handlerType: ExampleHandlerTypes.todoList,
  );
  CRDTFugueMovableListHandler<Map<String, dynamic>>(
    await ensure(ExampleDocumentIds.sortableTodoList),
    ExampleHandlerIds.sortableTodoList,
    handlerType: ExampleHandlerTypes.sortableTodoList,
  );
  final document = await ensure(ExampleDocumentIds.document);
  document
    ..register(CRDTRegisterHandler.spec<bool>(ExampleHandlerTypes.done))
    ..register(CRDTMapRefHandler.spec)
    ..register(CRDTFugueTextHandler.spec)
    ..handler(CRDTMovableListRefHandler.spec, ExampleHandlerIds.document);
}

void _setupSigintHandler({required l.EnLogger logger}) {
  ProcessSignal.sigint.watch().listen((signal) async {
    logger.info('\n⏹️  Received SIGINT, shutting down gracefully...');
    await _server.stop();
    await _registry.close();
    await _backend.close();
    logger.info('✅ Server stopped.');
    exit(0);
  });
}

Future<void> _startServer({
  required l.EnLogger logger,
  required bool verbose,
}) async {
  try {
    _server.serverEvents.listen((event) {
      if (event.type == ServerEventType.clientPingRequest && !verbose) {
        // ignore ping requests just to not spam the logs
        return;
      }

      final message = event.data?['message'] as Map<String, dynamic>?;
      if (message != null) {
        final awarenessMessage = AwarenessMessage.fromJson(message);
        if (awarenessMessage != null) {
          if (verbose) {
            logger.info('➡ Awareness message: ${awarenessMessage.toJson()}');
          }
          return;
        }
      }

      if (event.type == ServerEventType.error) {
        final trace = event.stackTrace == null ? '' : '\n${event.stackTrace}';
        logger.error('❌ Server error: ${event.message}$trace');
        return;
      }

      logger.info('➡ Server event: $event');
    });

    if (!await _server.start()) {
      // The event of the server says why.
      logger.error('❌ Failed to start server');
      exit(1);
    }
    logger
      ..info('✅ CRDT WebSocket Server started successfully!')
      ..info('📡 Listening on ${_server.host}:${_server.port}')
      ..info('💡 Press Ctrl+C to stop the server')
      ..info('🔄 Server is running... waiting for connections');

    // Keep the server running indefinitely

    final completer = Completer<void>();
    await completer.future;
    return;
  } catch (e) {
    logger.error('❌ Failed to start server: $e');
    exit(1);
  }
}
