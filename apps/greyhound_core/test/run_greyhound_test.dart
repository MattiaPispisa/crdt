// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:greyhound_core/src/screens/home_screen.dart';
import 'package:greyhound_core/src/widgets/export_menu.dart';
import 'package:hive/hive.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';

import 'helpers/memory_storage.dart';
import 'helpers/recording_report_sink.dart';
import 'helpers/test_config.dart';

/// Pumps frames, with real time for the disk between them, until [condition].
Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 100 && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue);
}

void main() {
  testWidgets('keeps the rooms an older version saved in the settings', (
    tester,
  ) async {
    HydratedBloc.storage = MemoryStorage({
      'UserSettings': {
        'name': 'Ada',
        'recentRooms': <Object>[
          {'roomId': 'abc123', 'openedAt': 1000},
        ],
      },
    });

    await tester.pumpWidget(const GreyhoundApp());
    // Else this router, too, receives the link of the next test.
    addTearDown(getIt<GoRouter>().dispose);
    await tester.pump();

    expect(find.text('Ada'), findsOneWidget);
    expect(find.text('abc123'), findsOneWidget);
  });

  testWidgets('runs the configured app, with its data in the application '
      'support folder', (tester) async {
    final support = Directory.systemTemp.createTempSync('greyhound_core');
    addTearDown(() => support.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        if (call.method != 'getApplicationSupportDirectory') {
          throw PlatformException(code: call.method);
        }
        // A link that arrives while the app is starting.
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/navigation',
          const JSONMethodCodec().encodeMethodCall(
            const MethodCall('pushRouteInformation', {
              'location': 'https://example.com/app/#/rooms',
            }),
          ),
          (_) {},
        );
        return support.path;
      },
    );
    // `runGreyhound` registers the services itself.
    await getIt.reset();

    final flutterHook = FlutterError.onError;
    final platformHook = PlatformDispatcher.instance.onError;

    await tester.runAsync(() => runGreyhound(otherConfig));
    await tester.pump();

    // No error report to send: nobody listens for the uncaught errors.
    expect(FlutterError.onError, same(flutterHook));
    expect(PlatformDispatcher.instance.onError, same(platformHook));

    expect(getIt<GoRouter>().state.uri.toString(), '/rooms');
    getIt<GoRouter>().go('/');
    await _pumpUntil(tester, () => tester.any(find.byType(HomeScreen)));
    expect(find.byType(HomeScreen), findsOneWidget);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, 'Other App');
    for (final (theme, brightness) in [
      (app.theme, Brightness.light),
      (app.darkTheme, Brightness.dark),
    ]) {
      expect(
        theme!.colorScheme,
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF2C3E6B),
          brightness: brightness,
        ),
      );
    }

    getIt<GoRouter>().go('/room/abc123');
    await _pumpUntil(tester, () => tester.any(find.byType(ExportMenu)));

    expect(
      tester.widget<ExportMenu>(find.byType(ExportMenu)).fallbackName,
      'other-abc123',
    );
    expect(
      support.listSync().map((file) => file.uri.pathSegments.last),
      containsAll(['hydrated_box.hive', 'other_documents.hive']),
    );

    // Leaving the room closes its storage.
    getIt<GoRouter>().go('/');
    await _pumpUntil(tester, () => !Hive.isBoxOpen('other_documents'));
  });

  testWidgets('listens for the uncaught errors before the storage opens, with '
      'a sink', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => throw PlatformException(code: 'no folder'),
    );
    await getIt.reset();
    final flutterHook = FlutterError.onError;
    final platformHook = PlatformDispatcher.instance.onError;
    Object? failure;
    final bool changed;
    try {
      await tester.runAsync(() async {
        try {
          await runGreyhound(reportingConfig(RecordingReportSink()));
        } on Object catch (error) {
          failure = error;
        }
      });
      changed =
          FlutterError.onError != flutterHook &&
          PlatformDispatcher.instance.onError != platformHook;
    } finally {
      FlutterError.onError = flutterHook;
      PlatformDispatcher.instance.onError = platformHook;
    }
    addTearDown(getIt<GoRouter>().dispose);

    expect(failure, isNotNull);
    expect(changed, isTrue);
  });

  testWidgets('sends the errors after a restart with a saved yes, and stops '
      'on a no', (tester) async {
    final support = Directory.systemTemp.createTempSync('greyhound_core');
    addTearDown(() => support.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => support.path,
    );
    // The session before this one.
    await tester.runAsync(() async {
      final storage = await HydratedStorage.build(
        storageDirectory: HydratedStorageDirectory(support.path),
      );
      await storage.write('OtherUserSettings.errorReportsConsent', 'yes');
      await storage.close();
    });
    await getIt.reset();
    // An app starts once: the test before this one registered them.
    Hive.resetAdapters();
    final sink = RecordingReportSink();
    final flutterHook = FlutterError.onError;
    final platformHook = PlatformDispatcher.instance.onError;
    try {
      await tester.runAsync(() => runGreyhound(reportingConfig(sink)));
    } finally {
      FlutterError.onError = flutterHook;
      PlatformDispatcher.instance.onError = platformHook;
    }
    addTearDown(getIt<GoRouter>().dispose);
    await tester.pump();

    loggerFor(LogScope.app).error('message', tags: {'code': 'a'});
    await _pumpUntil(tester, () => sink.calls.contains('send a'));

    final consent = tester
        .element(find.byType(MaterialApp))
        .read<ErrorReportConsentCubit>();
    expect(consent.state, ErrorReportConsent.yes);

    // Not in `runAsync`: the storage also waits for writes of the fake clock.
    unawaited(consent.choose(accepted: false));
    await _pumpUntil(tester, () => sink.calls.contains('close'));
    expect(sink.calls, ['open', 'send a', 'close']);
  });

  for (final (name, config, unhandledErrors) in [
    (
      'in an error zone, with a sink',
      reportingConfig(RecordingReportSink()),
      1,
    ),
    ('as before, without a sink', otherConfig, 0),
  ]) {
    testWidgets('runs $name', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => throw PlatformException(code: 'no folder'),
      );
      await getIt.reset();
      final flutterHook = FlutterError.onError;
      final platformHook = PlatformDispatcher.instance.onError;
      final failures = <Object>[];
      final unhandled = <Object>[];
      try {
        await tester.runAsync(
          () => runZonedGuarded(() async {
            try {
              await runGreyhound(config, inErrorZone: true);
            } on Object catch (error) {
              failures.add(error);
            }
            await pumpEventQueue();
          }, (error, _) => unhandled.add(error))!,
        );
      } finally {
        FlutterError.onError = flutterHook;
        PlatformDispatcher.instance.onError = platformHook;
      }
      addTearDown(getIt<GoRouter>().dispose);

      expect(failures, hasLength(1));
      // The zone passes the error on, for the platform to print it.
      expect(unhandled, hasLength(unhandledErrors));
    });
  }
}
