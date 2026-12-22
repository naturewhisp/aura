import 'package:aura_app/main.dart';
import 'package:aura_app/src/platform/android/android_app.dart';
import 'package:aura_app/src/platform/android/android_inference_bridge.dart';
import 'package:aura_app/src/platform/android/android_setup_screen.dart';
import 'package:aura_app/src/platform/embedded_engine.dart';
import 'package:aura_app/src/screens/app_startup_gate.dart';
import 'package:aura_app/src/screens/boot_menu_screen.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_app/src/widgets/audio_reactive_background.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';
import 'dart:io';

import '../support/fake_update_installer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('aura/llm');
  const modelChannel = MethodChannel('aura/model');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory dir;
  late List<MethodCall> calls;
  String? loadError;
  var nano = true;
  var present = true;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('aura_android_');
    calls = [];
    loadError = null;
    nano = true;
    present = true;
    File('${dir.path}/android_engine_mode.txt').writeAsStringSync('standard');
    File('${dir.path}/android_adult_confirmed.txt').writeAsStringSync('1');
    messenger.setMockMethodCallHandler(modelChannel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'status' => {'present': present, 'hasOpenCl': true, 'phase': 'idle'},
        'nanoStatus' => 'available',
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'dataDir':
          return dir.path;
        case 'load':
          if (loadError != null) throw PlatformException(code: loadError!);
          return {
            'nanoReady': nano,
            'e4bReady': true,
            'contextTokens': 4096,
          };
        case 'loadNanoOnly':
          if (loadError != null) throw PlatformException(code: loadError!);
          return {'nanoReady': true, 'e4bReady': false, 'contextTokens': 0};
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(modelChannel, null);
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });

  int loads() => calls.where((c) => c.method == 'load').length;

  Future<AuraApp> start({bool failing = false}) async {
    final app = await createAndroidApp();
    if (!failing) await app.embeddedEngine!.initialize();
    return app;
  }

  Future<void> thermal(int status) => messenger.handlePlatformMessage(
      'aura/app',
      const StandardMethodCodec()
          .encodeMethodCall(MethodCall('thermalStatus', status)),
      (_) {});

  test('il calore riduce gli effetti e poi li ripristina', () async {
    final conditions = (await start()).embeddedEngine!.conditions!;
    await thermal(1);
    expect(conditions.overheated, isFalse);
    await thermal(2);
    expect(conditions.overheated, isTrue);
    expect(conditions.notices.single, contains('Telefono caldo'));
    await thermal(0);
    expect(conditions.notices, isEmpty);
  });

  test('un turno con la quota esaurita registra chi ha valutato', () async {
    final notifier = (await start()).notifier;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'generate') return null;
      if (call.arguments['modelId'] == 'gemini-nano') {
        throw PlatformException(code: 'quota');
      }
      return '{"semantic_category":"moral_imperative","delta_alert":0,'
          '"delta_imperative":5,"delta_control":0,"delta_dissonance":0,'
          '"creativity_index":2,"injection_risk":0}';
    });
    await notifier.submitTurn('Le persone là fuori contano su di te.');
    final entry = notifier.logger.entries.single;
    expect(entry.evaluatorModel, 'gemini-nano');
    expect(entry.actualEvaluator, 'gemma-4-e4b-it');
    expect(entry.usedRuleFallback, isFalse);
    expect(
        entry.generationProvenance!.actualEvaluatorModelId, 'gemma-4-e4b-it');
    expect(notifier.logger.sessionProvenance!.evaluatorModelId, 'gemini-nano');
  });

  test('annullare il turno riporta all\'ultimo concluso', () async {
    final notifier = (await start()).notifier;
    final before = notifier.gameStateNotifier.value;
    final pending = Completer<Object?>();
    final asked = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call);
      if (call.method != 'generate') return Future.value();
      if (!asked.isCompleted) asked.complete();
      return pending.future;
    });
    notifier.abandonTurn();
    expect(calls.map((c) => c.method), isNot(contains('cancel')));
    final turn = notifier.submitTurn('Le persone là fuori contano su di te.');
    await asked.future;
    notifier.abandonTurn();
    expect(calls.last.method, 'cancel');
    expect(notifier.isLoading, isFalse);
    pending.completeError(PlatformException(code: 'cancelled'));
    await turn;
    expect(notifier.gameStateNotifier.value, same(before));
    expect(notifier.logger.entries, isEmpty);
  });

  test('una nuova partita annulla la risposta rimasta in corso', () async {
    final notifier = (await start()).notifier;
    final pending = Completer<Object?>();
    final asked = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call);
      if (call.method != 'generate') return Future.value();
      if (!asked.isCompleted) asked.complete();
      return pending.future;
    });
    final turn = notifier.submitTurn('Le persone là fuori contano su di te.');
    await asked.future;
    await notifier.startNewGame();
    expect(calls.last.method, 'cancel');
    pending.completeError(PlatformException(code: 'cancelled'));
    await turn;
    expect(notifier.logger.entries, isEmpty);
    expect(notifier.isLoading, isFalse);
  });

  test('usa la cartella dell\'app e salta la configurazione desktop', () async {
    final app = await start();
    expect(app.notifier.appDataPath, dir.path);
    expect(app.initialStartupDestination, isNull);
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

  test('la modalità veloce dichiara solo ciò che si sa di Nano', () async {
    File('${dir.path}/android_engine_mode.txt').writeAsStringSync('nanoOnly');
    final app = await start();
    expect(loads(), 0);
    expect(app.embeddedEngine!.label(), contains('MODALITÀ VELOCE'));
    expect(app.notifier.actorModelId, 'gemini-nano');
    expect(app.notifier.evaluatorModelId, 'gemini-nano');
    final provenance = app.notifier.logger.sessionProvenance!;
    expect(provenance.runtimeBackend, 'android_aicore');
    expect(provenance.runtimeAcceleration, 'unknown');
    expect(provenance.actorModelSha256, isEmpty);
    expect(provenance.actorContextSize, 0);
    expect(provenance.isStructurallyValid, isTrue);
    expect(provenance.isScientificallyComplete, isFalse);
  });

  test('è configurata solo con una scelta valida e il file presente', () async {
    final choice = File('${dir.path}/android_engine_mode.txt');
    Future<bool> configured() async =>
        (await createAndroidApp()).embeddedEngine!.isConfigured();
    expect(await configured(), isTrue);
    present = false;
    expect(await configured(), isFalse);
    choice.writeAsStringSync('nanoOnly');
    expect(await configured(), isTrue);
    choice.writeAsStringSync('altro');
    expect(await configured(), isFalse);
    choice.deleteSync();
    expect(await configured(), isFalse);
  });

  test('modello mancante: errore visibile, nessun motore di ripiego', () async {
    loadError = 'modelMissing';
    final app = await start(failing: true);
    await expectLater(
        app.embeddedEngine!.initialize(),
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

  group('regia degli aggiornamenti', () {
    Matcher disposed() => throwsA(isA<FlutterError>());
    void listen(AuraApp app) => app.updateInstall!.addListener(() {});

    test('c\'è sempre e usa l\'installatore ricevuto', () async {
      expect((await createAndroidApp()).updateInstall, isNotNull);
      final log = <String>[];
      final app =
          await createAndroidApp(updateInstaller: FakeUpdateInstaller(log));
      // Una build di sviluppo non interroga mai la piattaforma.
      await app.updateInstall!.refreshPermission();
      expect(log, isEmpty);
      listen(app);
      await app.notifier.shutdown();
    });

    test('si chiude con il notifier, prima di lui', () async {
      final app = await start();
      app.notifier.dispose();
      expect(() => listen(app), disposed());
    });

    test('si chiude con lo spegnimento, anche se il motore non è partito',
        () async {
      loadError = 'modelMissing';
      final app = await start(failing: true);
      await expectLater(app.embeddedEngine!.initialize(), throwsA(anything));
      listen(app);
      await app.notifier.shutdown();
      expect(() => listen(app), disposed());
    });

    testWidgets('dall\'app arriva fino al menu', (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = (await tester.runAsync(start))!;
      await tester.pumpWidget(app);
      await tester.pump(const Duration(milliseconds: 300));
      final menu = tester.widget<BootMenuScreen>(find.byType(BootMenuScreen));
      expect(menu.updateInstall, same(app.updateInstall));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('schermata di avvio', () {
    Future<GameControllerNotifier> pump(WidgetTester tester) async {
      final notifier = (await tester.runAsync(start))!.notifier;
      calls.clear();
      return notifier;
    }

    Widget gate(GameControllerNotifier notifier,
            Future<ModelInitializationResult> Function() initialize,
            {bool configured = true}) =>
        GameControllerProvider(
          notifier: notifier,
          child: MaterialApp(
            home: AppStartupGate(
              notifier: notifier,
              embeddedEngine: EmbeddedEngine(
                label: () => 'MOTORE DI PROVA',
                loadingNotice: () => 'AVVISO DI PROVA',
                isConfigured: () async => configured,
                initialize: initialize,
                buildSetup: ({required onComplete, onCancel}) => TextButton(
                  onPressed: onComplete,
                  child: const Text('CONFIGURAZIONE DI PROVA'),
                ),
              ),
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
      await tester.tap(find.text('APRI LA CONFIGURAZIONE'));
      await tester.pump();
      expect(find.text('CONFIGURAZIONE DI PROVA'), findsOneWidget);
    });

    testWidgets('durante il caricamento la barra avanza e lo sfondo è fermo',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final loading = Completer<ModelInitializationResult>();
      final notifier = (await tester.runAsync(createAndroidApp))!.notifier;
      await tester.pumpWidget(gate(notifier, () => loading.future));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.byType(AudioReactiveBackground), findsNothing);
      expect(find.textContaining('AVVISO DI PROVA'), findsOneWidget);
      final bar = tester.widget<Text>(find.textContaining('░')).data!;
      final percent = int.parse(RegExp(r'(\d+)%').firstMatch(bar)!.group(1)!);
      expect(percent, inInclusiveRange(30, 95));
      loading.completeError(StateError('prova'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(AudioReactiveBackground), findsOneWidget);
    });

    testWidgets('senza scelta apre la configurazione, poi avvia il motore',
        (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var attempts = 0;
      final notifier = (await tester.runAsync(createAndroidApp))!.notifier;
      await tester.pumpWidget(gate(notifier, () async {
        attempts++;
        throw StateError('prova');
      }, configured: false));
      await tester.pump();
      expect(attempts, 0);
      await tester.tap(find.text('CONFIGURAZIONE DI PROVA'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(attempts, 1);
    });

    testWidgets('dalla configurazione la scelta resta salvata', (tester) async {
      File('${dir.path}/android_engine_mode.txt').deleteSync();
      final engine = (await tester.runAsync(createAndroidApp))!.embeddedEngine!;
      var completed = false;
      await tester.pumpWidget(MaterialApp(
        home: engine.buildSetup(onComplete: () => completed = true),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.byType(AndroidSetupScreen), findsOneWidget);
      await tester.scrollUntilVisible(find.text('AVVIA A.U.R.A.'), 200);
      await tester.tap(find.text('AVVIA A.U.R.A.'));
      expect(completed, isTrue);
      expect(File('${dir.path}/android_engine_mode.txt').readAsStringSync(),
          'standard');
    });

    testWidgets("senza conferma dell'età non si configura né si gioca",
        (tester) async {
      File('${dir.path}/android_engine_mode.txt').deleteSync();
      final adult = File('${dir.path}/android_adult_confirmed.txt')
        ..deleteSync();
      final engine = (await tester.runAsync(createAndroidApp))!.embeddedEngine!;
      await tester.pumpWidget(MaterialApp(
        home: engine.buildSetup(onComplete: () {}),
      ));
      expect(find.byType(AndroidSetupScreen), findsNothing);
      await tester.tap(find.text('HO ALMENO 18 ANNI'));
      await tester.pump();
      await tester.pump();
      expect(adult.existsSync(), isTrue);
      expect(find.byType(AndroidSetupScreen), findsOneWidget);
    });

    testWidgets("con il motore già scelto, dopo la conferma si gioca",
        (tester) async {
      File('${dir.path}/android_engine_mode.txt').writeAsStringSync('nanoOnly');
      File('${dir.path}/android_adult_confirmed.txt').deleteSync();
      final engine = (await tester.runAsync(createAndroidApp))!.embeddedEngine!;
      expect(await engine.isConfigured(), isFalse);
      var completed = false;
      await tester.pumpWidget(MaterialApp(
        home: engine.buildSetup(onComplete: () => completed = true),
      ));
      await tester.tap(find.text('HO ALMENO 18 ANNI'));
      await tester.pump();
      expect(completed, isTrue);
      expect(await engine.isConfigured(), isTrue);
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
