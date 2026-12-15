import 'package:aura_app/main.dart';
import 'package:aura_app/src/platform/android/android_app.dart';
import 'package:aura_app/src/platform/android/android_inference_bridge.dart';
import 'package:aura_app/src/screens/app_startup_gate.dart';
import 'package:aura_app/src/screens/boot_menu_screen.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('aura/llm');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  late List<MethodCall> calls;
  String? loadError;
  var nano = true;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('aura_android_');
    calls = [];
    loadError = null;
    nano = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'dataDir':
          return dir.path;
        case 'load':
          if (loadError != null) throw PlatformException(code: loadError!);
          return {
            'evaluatorReady': nano,
            'actorReady': true,
            'contextTokens': 4096,
          };
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });

  int loads() => calls.where((c) => c.method == 'load').length;

  Future<AuraApp> start({bool failing = false}) async {
    final app = await createAndroidApp();
    if (!failing) await app.initializeModels!();
    return app;
  }

  test('usa la cartella dell\'app e salta la configurazione desktop', () async {
    final app = await start();
    expect(app.notifier.appDataPath, dir.path);
    expect(app.initialStartupDestination, StartupDestination.boot);
    expect(calls.firstWhere((c) => c.method == 'load').arguments['modelPath'],
        '${dir.path}/models/gemma-4-E4B-it.litertlm');
  });

  test('con Nano la versione sconosciuta resta dichiarata tale', () async {
    final notifier = (await start()).notifier;
    expect(notifier.isBootstrapped, isTrue);
    expect(notifier.evaluatorModelId, 'gemini-nano');
    expect(notifier.actorModelId, 'gemma-4-e4b-it');
    final provenance = notifier.logger.sessionProvenance!;
    expect(provenance.runtimeBackend, 'android_litert_lm');
    expect(provenance.actorModelSha256, AndroidModelSpec.sha256);
    expect(provenance.actorModelId, contains(AndroidModelSpec.revision));
    expect(provenance.evaluatorModelId, 'gemini-nano');
    expect(provenance.evaluatorModelSha256, isEmpty);
    expect(provenance.isStructurallyValid, isTrue);
    expect(provenance.isScientificallyComplete, isFalse);
    expect(provenance.datasetSource, DatasetSource.developerEvaluation);
  });

  test('senza Nano E4B copre entrambi i ruoli', () async {
    nano = false;
    final notifier = (await start()).notifier;
    expect(notifier.evaluatorModelId, 'gemma-4-e4b-it');
    expect(notifier.logger.sessionProvenance!.evaluatorModelSha256,
        AndroidModelSpec.sha256);
  });

  test('modello mancante: errore visibile, nessun motore di ripiego', () async {
    loadError = 'modelMissing';
    final app = await start(failing: true);
    await expectLater(
        app.initializeModels!(),
        throwsA(isA<RuntimeException>().having((e) => e.failure.message,
            'messaggio', 'Modello non presente sul telefono.')));
    expect(app.notifier.isBootstrapped, isFalse);
    expect(app.notifier.bridge, isA<AndroidInferenceBridge>());
  });

  test('lo spegnimento scarica i modelli', () async {
    final notifier = (await start()).notifier;
    await notifier.shutdown();
    expect(calls.last.method, 'unload');
  });

  group('schermata di avvio', () {
    Future<GameControllerNotifier> pump(WidgetTester tester) async {
      final notifier = (await tester.runAsync(start))!.notifier;
      calls.clear();
      return notifier;
    }

    Widget gate(GameControllerNotifier notifier,
            Future<ModelInitializationResult> Function() initialize) =>
        GameControllerProvider(
          notifier: notifier,
          child: MaterialApp(
            home: AppStartupGate(
              notifier: notifier,
              initialStartupDestination: StartupDestination.boot,
              engineLabel: 'MOTORE DI PROVA',
              initializeModels: initialize,
            ),
          ),
        );

    testWidgets('mostra il motore dichiarato e l\'errore, poi riprova',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var attempts = 0;
      final notifier = (await tester.runAsync(createAndroidApp))!.notifier;
      await tester.pumpWidget(gate(notifier, () async {
        attempts++;
        throw StateError('Modello non presente sul telefono.');
      }));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.textContaining('MOTORE DI PROVA'), findsOneWidget);
      expect(find.textContaining('Modello non presente sul telefono.'),
          findsOneWidget);
      expect(attempts, 1);
      await tester.tap(find.byType(BootMenuScreen));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(attempts, 2);
    });

    testWidgets('tornando dalla partita non ricarica i modelli',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final notifier = await pump(tester);
      await tester.pumpWidget(gate(notifier, () async {
        fail('I modelli sono già caricati.');
      }));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('AURA_INIT>'), findsNothing);
      expect(loads(), 0);
    });
  });
}
