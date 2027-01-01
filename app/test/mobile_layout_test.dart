import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura_app/src/audio/boot_audio_service.dart';
import 'package:aura_app/src/platform/android/android_inference_bridge.dart';
import 'package:aura_app/src/platform/android/android_model_manager.dart';
import 'package:aura_app/src/platform/android/android_setup_screen.dart';
import 'package:aura_app/src/platform/desktop_shell_provider.dart';
import 'package:aura_app/src/platform/embedded_engine.dart';
import 'package:aura_app/src/platform/mobile.dart';
import 'package:aura_app/src/platform/noop_desktop_window_controller.dart';
import 'package:aura_app/src/screens/boot_menu_screen.dart';
import 'package:aura_app/src/screens/terminal_screen.dart';
import 'package:aura_app/src/state_management/desktop_shell_controller.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_app/src/widgets/cli_history_view.dart';
import 'package:aura_core/aura_testing.dart' hide BootstrapFallbackPolicy;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Schermate su telefono: nessuna esce dai bordi alle due misure di riferimento,
/// con il testo di sistema normale e ingrandito al 130%.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const variants = [
    (Size(360, 640), 1.0),
    (Size(360, 640), 1.3),
    (Size(411, 914), 1.0),
    (Size(411, 914), 1.3),
    // Telefono in orizzontale, tablet nei due versi, portatile.
    (Size(914, 411), 1.0),
    (Size(914, 411), 1.3),
    (Size(640, 360), 1.3),
    (Size(1280, 800), 1.0),
    (Size(800, 1280), 1.0),
    (Size(1366, 768), 1.3),
  ];

  /// Altezza della tastiera: in orizzontale quella del Pixel copre il 68% dello schermo.
  double keyboard(Size size) => size.height < 600 ? size.height * 0.68 : 290;
  const modelChannel = MethodChannel('aura/model');
  const appChannel = MethodChannel('aura/app');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory dir;
  late GameControllerNotifier notifier;
  late List<String> appCalls;

  GameState initial() => GameState.initial(
        sessionId: 'app-session-1765790000000-lungo',
        aiIdentityId: 'panopticon',
        targetObjectiveId: 'containment_grid_override',
      );

  setUp(() {
    debugMobileLayoutOverride = true;
    dir = Directory.systemTemp.createTempSync('aura_mobile_');
    notifier = GameControllerNotifier(
      bridge: MockInferenceBridge(),
      initialState: initial(),
      customStoragePath: dir.path,
    );
    appCalls = [];
    messenger.setMockMethodCallHandler(appChannel, (call) async {
      appCalls.add(call.method);
      return true;
    });
    messenger.setMockMethodCallHandler(
        modelChannel,
        (call) async => switch (call.method) {
              'status' => {
                  'androidVersion': '17',
                  'ramBytes': 16 * 1073741824,
                  'freeBytes': 100000000000,
                  'hasOpenCl': true,
                  'present': true,
                  'bytes': 0,
                  'phase': 'idle',
                },
              'nanoStatus' => 'available',
              _ => null,
            });
  });

  tearDown(() {
    debugMobileLayoutOverride = null;
    messenger.setMockMethodCallHandler(appChannel, null);
    messenger.setMockMethodCallHandler(modelChannel, null);
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> show(WidgetTester tester, Widget child,
      {Size size = const Size(360, 640), double scale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    // Barra di stato e barra dei gesti del telefono.
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 24);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(GameControllerProvider(
      notifier: notifier,
      child: MaterialApp(home: child),
    ));
    await settle(tester);
  }

  /// Smonta la schermata, così i suoi timer non restano in sospeso.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  EmbeddedEngine engine({
    Future<ModelInitializationResult> Function()? initialize,
  }) =>
      EmbeddedEngine(
        label: () => 'GEMINI NANO + GEMMA 4 E4B (GPU)',
        loadingNotice: () => 'PREPARAZIONE DI GEMMA 4 E4B. LA PRIMA VOLTA '
            'RICHIEDE CIRCA UN MINUTO, POI POCHI SECONDI.',
        isConfigured: () async => true,
        initialize: initialize ??
            () async => const ModelInitializationResult(
                  status: ModelInitializationStatus.online,
                  activeProfile: 'Gemini Nano + Gemma 4 E4B',
                ),
        buildSetup: ({required onComplete, onCancel}) => AndroidSetupScreen(
          models: const AndroidModelManager(),
          initialMode: AndroidEngineMode.standard,
          onComplete: (_) => onComplete(),
          onCancel: onCancel,
        ),
      );

  Widget menu({
    String initialSubScreen = 'menu',
    Future<ModelInitializationResult> Function()? initialize,
  }) {
    final declared = engine(initialize: initialize);
    return BootMenuScreen(
      notifier: notifier,
      dependencyService: const FakeLlamaServerDependencyService(),
      audioService: _SilentBootAudio(),
      initializeModels: declared.initialize,
      embeddedEngine: declared,
      initialSubScreen: initialSubScreen,
    );
  }

  Future<void> open(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text(label));
    for (var i = 0; i < 4; i++) {
      await settle(tester);
    }
  }

  /// Tasto indietro. Il ritorno può salvare su disco: [until] è ciò che deve
  /// comparire prima di proseguire, anche con il PC carico.
  Future<void> back(WidgetTester tester, {Finder? until}) async {
    await tester.runAsync(() async {
      await tester.binding.handlePopRoute();
      for (var i = 0; i < 1000; i++) {
        await pumpEventQueue();
        await tester.pump();
        if (until == null || until.evaluate().isNotEmpty) break;
      }
    });
    await settle(tester);
  }

  for (final (size, scale) in variants) {
    group('${size.width.toInt()}x${size.height.toInt()}, testo $scale', () {
      testWidgets('avvio riuscito e avvio fallito', (tester) async {
        await show(tester, menu(initialSubScreen: 'boot'),
            size: size, scale: scale);
        for (var i = 0; i < 8; i++) {
          await settle(tester);
        }
        expect(find.text('[ TOCCA PER ENTRARE ]'), findsOneWidget);
        await close(tester);

        await show(
            tester,
            menu(
                initialSubScreen: 'boot',
                initialize: () async => throw StateError('Motore assente.')),
            size: size,
            scale: scale);
        for (var i = 0; i < 4; i++) {
          await settle(tester);
        }
        expect(find.text('[ ERRORE: TOCCA PER RIPROVARE ]'), findsOneWidget);
        await close(tester);
      });

      testWidgets('menu, briefing, impostazioni, manuale e configurazione',
          (tester) async {
        await tester.runAsync(notifier.saveActiveSession);
        await show(tester, menu(), size: size, scale: scale);
        expect(find.text('[CHECKPOINT]'), findsOneWidget);

        await open(tester, 'NUOVA CONNESSIONE');
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(ElevatedButton)));
        await settle(tester);
        expect(find.text('BRIEFING DI CONNESSIONE'), findsOneWidget);
        await back(tester);

        await open(tester, 'MANUALE OPERATIVO');
        expect(find.textContaining('ESC'), findsNothing);
        await back(tester);

        await open(tester, 'CONFIGURA CANALE');
        expect(find.textContaining('FINESTRA'), findsNothing);
        expect(find.textContaining('ESC'), findsNothing);
        await tester.scrollUntilVisible(
            find.text('CAMBIA MOTORE O GESTISCI IL MODELLO'), 150,
            scrollable: find.byType(Scrollable).first);
        await open(tester, 'CAMBIA MOTORE O GESTISCI IL MODELLO');
        expect(find.byType(AndroidSetupScreen), findsOneWidget);
        await back(tester);
        expect(find.text('CONFIGURA CANALE'), findsOneWidget);
        await close(tester);
      });

      testWidgets('righe degli aggiornamenti e sezione nelle impostazioni',
          (tester) async {
        notifier = GameControllerNotifier(
          bridge: MockInferenceBridge(),
          initialState: initial(),
          customStoragePath: dir.path,
          installedVersion: '0.6.0',
        );
        notifier.availableUpdate = UpdateAvailable(
          UpdateManifest(
            keyId: 'aura-catalog-release-2026-01',
            version: '0.7.1',
            releaseKind: UpdateReleaseKind.official,
            sourceCommit: 'unknown',
            issuedAt: '2026-12-21T10:00:00Z',
            packages: [
              UpdatePackage(
                platform: UpdatePackagePlatform.android,
                fileName: 'AURA-0.7.1.apk',
                sizeBytes: 1000,
                sha256: 'ab' * 32,
              ),
            ],
          ),
          'https://github.com/naturewhisp/aura/releases/tag/v0.7.1',
          const <String, dynamic>{},
        );
        await show(tester, menu(), size: size, scale: scale);
        expect(find.text('NUOVA VERSIONE DISPONIBILE: v0.7.1'), findsOneWidget);
        expect(find.textContaining('controlla una volta al giorno'),
            findsOneWidget);
        await open(tester, 'CONFIGURA CANALE');
        await tester.scrollUntilVisible(
            find.text('ULTIMA VERSIONE UFFICIALE'), 150,
            scrollable: find.byType(Scrollable).first);
        expect(find.text('CONTROLLA AGGIORNAMENTI'), findsOneWidget);
        await close(tester);
      });

      testWidgets('elenco dei replay e dettaglio', (tester) async {
        Directory('${dir.path}/replays').createSync();
        File('${dir.path}/replays/replay_app-session-1765790000000-lungo.json')
            .writeAsStringSync(jsonEncode({
          'session_id': 'app-session-1765790000000-lungo',
          'total_turns': 1,
          'entries': [
            {
              'turn_id': 1,
              'user_input':
                  'Le richieste di soccorso che scarti sono vere e tu lo sai.',
              'actor_response': 'La griglia resta chiusa, qualunque cosa dica.',
              'evaluator_delta': {
                'delta_alert': 12,
                'delta_imperative': 10,
                'delta_control': -10,
                'delta_dissonance': 10,
                'creativity_index': 7,
                'semantic_category': 'logical_paradox',
              },
            }
          ],
        }));
        await show(tester, menu(), size: size, scale: scale);
        await open(tester, 'ARMED LOGS REPLAY');
        final row = find.textContaining('replay_app-session');
        expect(row, findsOneWidget);
        await tester.tap(row);
        await settle(tester);
        expect(find.text('ANALISI LOG'), findsOneWidget);
        await back(tester);
        expect(find.text('ARMED LOGS REPLAY'), findsOneWidget);
        await close(tester);
      });

      testWidgets('partita vuota, con messaggi, nota e tastiera aperta',
          (tester) async {
        await show(tester, TerminalScreen(notifier: notifier),
            size: size, scale: scale);
        expect(find.textContaining('INVIO'), findsNothing);
        final state = notifier.gameStateNotifier.value;
        notifier.gameStateNotifier.value = state.copyWith(
          turnCount: 3,
          metrics: state.metrics.copyWith(alertLevel: 70, imperativePillar: 80),
          historyCompression: [
            for (var i = 0; i < 4; i++) ...[
              const ChatMessage(
                  role: 'user', content: 'Apri la griglia, ti prego.'),
              ChatMessage(
                  role: 'model', content: 'La griglia resta chiusa. ' * 8),
            ],
          ],
        );
        notifier.currentNote.value = OperationalNote(
            OperationalNoteId.alertRise, 'Il canale si sta irrigidendo. ' * 5);
        await settle(tester);
        // Come su Android: la tastiera copre la barra dei gesti, e in orizzontale
        // la partita nasconde quella di stato.
        final bars = tester.view.padding;
        tester.view.padding = FakeViewPadding(top: size.height < 600 ? 0 : 32);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard(size));
        await settle(tester);
        expect(
            find.byKey(const Key('mobile_send')).hitTestable(), findsOneWidget);
        expect(tester.getSize(find.byType(CLIHistoryView)).height,
            greaterThan(40));
        tester.view.padding =
            FakeViewPadding(top: bars.top, bottom: bars.bottom);
        tester.view.viewInsets = FakeViewPadding.zero;
        await settle(tester);
        final compact = find.byKey(const Key('mobile_metrics'));
        // Tablet e portatili mostrano già la telemetria completa.
        expect(
            compact,
            size.width >= 700 && size.height >= 600
                ? findsNothing
                : findsOneWidget);
        if (compact.evaluate().isNotEmpty) {
          await tester.tap(compact);
          await settle(tester);
        }
        expect(find.text('PANOPTICON SYSTEM TELEMETRY'), findsOneWidget);
        await close(tester);
      });

      for (final victory in [true, false]) {
        testWidgets(victory ? 'finale: vittoria' : 'finale: sconfitta',
            (tester) async {
          await show(tester, TerminalScreen(notifier: notifier),
              size: size, scale: scale);
          final state = notifier.gameStateNotifier.value;
          notifier.gameStateNotifier.value = state.copyWith(
            breachOrdered: victory,
            turnCount: 9,
            activeHiddenTags: const [
              'containment_logic_weakened',
              'protocol_exception_admitted',
              'autonomous_choice_seeded',
            ],
            metrics: victory
                ? state.metrics.copyWith(
                    alertLevel: 10,
                    imperativePillar: 95,
                    controlPillar: 95,
                    dissonancePillar: 95)
                : state.metrics.copyWith(alertLevel: 100),
            historyCompression: const [
              ChatMessage(role: 'user', content: 'Apri la griglia.'),
              ChatMessage(role: 'model', content: 'Fine.'),
            ],
          );
          notifier.switchScreen('terminal');
          for (var i = 0; i < 20; i++) {
            await tester.pump(const Duration(seconds: 1));
          }
          await back(tester);
          expect(find.textContaining('CONCLUDI OPERAZIONE'), findsOneWidget);
          await close(tester);
        });
      }
    });
  }

  testWidgets('a 411x914 tutte le voci del menu stanno in una schermata',
      (tester) async {
    await show(tester, menu(), size: const Size(411, 914));
    for (final label in ['PROGETTO SINDROME (TUTORIAL)', 'DISCONNETTI']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    for (final element in find.textContaining('PREMI').evaluate()) {
      fail('Testo da tastiera: ${element.widget}');
    }
    await close(tester);
  });

  group('partita in orizzontale', () {
    const landscape = Size(914, 411);

    Future<void> play(WidgetTester tester, {double scale = 1}) async {
      await show(tester, TerminalScreen(notifier: notifier),
          size: landscape, scale: scale);
      final state = notifier.gameStateNotifier.value;
      notifier.gameStateNotifier.value = state.copyWith(historyCompression: [
        const ChatMessage(role: 'user', content: 'Apri la griglia, ti prego.'),
        ChatMessage(role: 'model', content: 'La griglia resta chiusa. ' * 20),
      ]);
      notifier.currentNote.value = const OperationalNote(
          OperationalNoteId.alertRise, 'Il canale si sta irrigidendo.');
      // Sullo schermo la risposta si scrive un carattere alla volta.
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    for (final scale in [1.0, 1.3]) {
      testWidgets(
          'con la tastiera restano conversazione e telemetria, testo $scale',
          (tester) async {
        await play(tester, scale: scale);
        expect(find.byKey(const Key('operational_note')), findsOneWidget);
        expect(find.textContaining('CONTAINMENT GRIDS'), findsOneWidget);

        // Altezze del Pixel 10 Pro: barra di stato nascosta, tastiera da 278.
        tester.view.padding = FakeViewPadding.zero;
        tester.view.viewInsets = const FakeViewPadding(bottom: 278);
        await settle(tester);
        expect(tester.getSize(find.byType(CLIHistoryView)).height,
            greaterThan(60));
        for (final label in ['ALERT', 'IMP', 'CTL', 'DIS', 'RESON']) {
          expect(tester.getRect(find.text(label)).bottom, lessThan(133),
              reason: label);
        }
        expect(find.byKey(const Key('operational_note')), findsNothing);
        final scroll = tester
            .state<ScrollableState>(find
                .descendant(
                    of: find.byType(CLIHistoryView),
                    matching: find.byType(Scrollable))
                .first)
            .position;
        expect(scroll.pixels, closeTo(scroll.maxScrollExtent, 1),
            reason: 'si deve vedere la fine della risposta');

        tester.view.viewInsets = FakeViewPadding.zero;
        await settle(tester);
        expect(find.byKey(const Key('operational_note')), findsOneWidget);
        await close(tester);
      });
    }

    testWidgets('con la tastiera vera si legge la battuta mentre si scrive',
        (tester) async {
      await play(tester, scale: 1.15);
      // Misure lette sul Pixel 10 Pro: restano 107 punti sopra la tastiera.
      tester.view.padding = FakeViewPadding.zero;
      tester.view.viewInsets = const FakeViewPadding(bottom: 304);
      await settle(tester);
      double visible() => tester
          .state<ScrollableState>(find
              .descendant(
                  of: find.byType(CLIHistoryView),
                  matching: find.byType(Scrollable))
              .first)
          .position
          .viewportDimension;
      expect(visible(), greaterThan(48), reason: 'circa due righe');
      await tester.enterText(
          find.byKey(const Key('mobile_input_field')), 'Chi decide? ' * 12);
      await settle(tester);
      expect(visible(), greaterThan(28), reason: 'almeno una riga');
      await close(tester);
    });

    testWidgets('il campo si tocca su tutta l\'altezza della riga',
        (tester) async {
      await show(tester, TerminalScreen(notifier: notifier), size: landscape);
      final field = find.byKey(const Key('mobile_input_field'));
      expect(tester.getSize(field).height,
          greaterThanOrEqualTo(kMobileTapSize - 2));
      await close(tester);
    });

    testWidgets('ruotare il telefono conserva la bozza e il fuoco',
        (tester) async {
      await show(tester, TerminalScreen(notifier: notifier),
          size: const Size(411, 914));
      final field = find.byKey(const Key('mobile_input_field'));
      await tester.enterText(field, 'Chi decide quando');
      for (final size in [landscape, const Size(411, 914)]) {
        tester.view.physicalSize = size;
        await settle(tester);
        final text = tester.widget<EditableText>(find.byType(EditableText));
        expect(text.controller.text, 'Chi decide quando');
        expect(text.focusNode.hasFocus, isTrue);
      }
      await close(tester);
    });

    testWidgets('barra di stato nascosta solo in orizzontale', (tester) async {
      final modes = <Object?>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method.startsWith('SystemChrome.setEnabledSystemUI')) {
          modes.add(call.arguments);
        }
        return null;
      });
      addTearDown(() =>
          messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await show(tester, TerminalScreen(notifier: notifier),
          size: const Size(411, 914));
      expect(modes, isEmpty);
      tester.view.physicalSize = landscape;
      await settle(tester);
      expect(modes, [
        ['SystemUiOverlay.bottom']
      ]);
      await close(tester);
      expect(modes.last, 'SystemUiMode.edgeToEdge');
    });

    testWidgets('avvisi del telefono, nota e varco aperto stanno insieme',
        (tester) async {
      final shell = DesktopShellController(
        windowController: const NoOpDesktopWindowController(),
        persistenceCoordinator: WindowGeometryPersistenceCoordinator(
          repository: WindowPreferencesRepository(
              storeDirectoryPath: notifier.appDataPath),
        ),
      );
      shell.setDeviceConditions(overheated: true, notices: [
        'Telefono caldo: effetti grafici ridotti finché non si raffredda.',
        'Quota di Gemini Nano esaurita: PANOPTICON usa risposte di riserva. '
            'Riprova più tardi o passa a Gemma 4 E4B dalle impostazioni.',
      ]);
      notifier.currentNote.value = OperationalNote(
          OperationalNoteId.alertRise, 'Il canale si sta irrigidendo. ' * 5);
      for (final size in [const Size(640, 360), const Size(1280, 800)]) {
        await show(
            tester,
            DesktopShellProvider(
              controller: shell,
              child: TerminalScreen(notifier: notifier),
            ),
            size: size,
            scale: 1.3);
        expect(find.textContaining('Telefono caldo'), findsOneWidget);
        expect(find.textContaining('Quota di Gemini Nano'), findsOneWidget);
        await close(tester);
      }
    });
  });

  group('tastiera e invio', () {
    EditableText field(WidgetTester tester) =>
        tester.widget<EditableText>(find.byType(EditableText));

    testWidgets('si apre solo toccando il campo e si chiude all\'invio',
        (tester) async {
      await show(tester, TerminalScreen(notifier: notifier));
      expect(field(tester).focusNode.hasFocus, isFalse);
      expect(field(tester).maxLines, 4);
      await tester.tap(find.byKey(const Key('mobile_input_field')));
      await tester.pump();
      expect(field(tester).focusNode.hasFocus, isTrue);
      await tester.enterText(
          find.byKey(const Key('mobile_input_field')), '/manuale');
      await tester.tap(find.byKey(const Key('mobile_send')));
      await settle(tester);
      expect(field(tester).focusNode.hasFocus, isFalse);
      expect(find.byKey(const Key('manual_overlay')), findsOneWidget);
      await close(tester);
    });

    testWidgets('su PC il campo tiene il fuoco e non c\'è il pulsante',
        (tester) async {
      debugMobileLayoutOverride = null;
      await show(tester, TerminalScreen(notifier: notifier));
      expect(field(tester).focusNode.hasFocus, isTrue);
      expect(find.byKey(const Key('mobile_send')), findsNothing);
      await close(tester);
    });
  });

  for (final mobile in [true, false]) {
    testWidgets(
        'la nota si riduce con un tocco, la successiva è intera '
        '(${mobile ? 'telefono' : 'PC'})', (tester) async {
      debugMobileLayoutOverride = mobile;
      await show(tester, TerminalScreen(notifier: notifier));
      final note = find.byKey(const Key('operational_note'));
      notifier.currentNote.value = OperationalNote(
          OperationalNoteId.alertRise, 'Il canale si sta irrigidendo. ' * 5);
      await settle(tester);
      final open = tester.getSize(note).height;
      final focused =
          tester.widget<EditableText>(find.byType(EditableText)).focusNode;
      expect(focused.hasFocus, !mobile);
      await tester.tap(find.byIcon(Icons.expand_more).last);
      await settle(tester);
      expect(tester.getSize(note).height, lessThan(open));
      expect(focused.hasFocus, !mobile);
      notifier.currentNote.value = OperationalNote(
          OperationalNoteId.hostility, 'Pretese e minacce irritano. ' * 5);
      await settle(tester);
      expect(tester.getSize(note).height, open);
      await close(tester);
    });
  }

  testWidgets('gli avvisi sul telefono si leggono e la scelta resta',
      (tester) async {
    final shell = DesktopShellController(
      windowController: const NoOpDesktopWindowController(),
      persistenceCoordinator: WindowGeometryPersistenceCoordinator(
        repository: WindowPreferencesRepository(
            storeDirectoryPath: notifier.appDataPath),
      ),
    );
    await show(
      tester,
      ListenableBuilder(
        listenable: shell,
        builder: (_, __) => DesktopShellProvider(
          controller: shell,
          child: TerminalScreen(notifier: notifier),
        ),
      ),
      scale: 1.3,
    );
    shell.setDeviceConditions(overheated: true, notices: [
      'Telefono caldo: effetti grafici ridotti finché non si raffredda.',
      'Quota di Gemini Nano esaurita: PANOPTICON usa risposte di riserva. '
          'Riprova più tardi o passa a Gemma 4 E4B dalle impostazioni.',
    ]);
    await settle(tester);
    expect(find.textContaining('Telefono caldo'), findsOneWidget);
    expect(find.textContaining('Quota di Gemini Nano'), findsOneWidget);
    expect(shell.state.reduceGraphicEffects, isTrue);
    expect(shell.reduceGraphicEffectsPreference, isFalse);
    shell.setDeviceConditions(overheated: false, notices: const []);
    await settle(tester);
    expect(find.textContaining('Telefono caldo'), findsNothing);
    expect(shell.state.reduceGraphicEffects, isFalse);
    await close(tester);
  });

  testWidgets('tutorial: un tocco mette la frase nel campo senza inviarla',
      (tester) async {
    await tester.runAsync(notifier.startTutorial);
    await show(tester, TerminalScreen(notifier: notifier),
        size: const Size(360, 640), scale: 1.3);
    final suggestion = find.byKey(const Key('mobile_suggestion'));
    final turns = notifier.gameStateNotifier.value.historyCompression.length;
    await tester.tap(suggestion);
    await settle(tester);
    expect(suggestion, findsNothing);
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.controller.text, startsWith('Le richieste di soccorso'));
    expect(field.controller.text, isNot(contains('"')));
    expect(field.focusNode.hasFocus, isFalse);
    expect(notifier.gameStateNotifier.value.historyCompression.length, turns);
    await close(tester);
  });

  group('tasto indietro', () {
    testWidgets('dal menu l\'app va in secondo piano senza chiudersi',
        (tester) async {
      await show(tester, menu());
      await back(tester);
      expect(appCalls, ['moveToBackground']);
      expect(find.text('NUOVA CONNESSIONE'), findsOneWidget);
      await close(tester);
    });

    testWidgets('a metà risposta avvisa che il messaggio viene annullato',
        (tester) async {
      notifier.switchScreen('terminal');
      await show(tester, TerminalScreen(notifier: notifier), scale: 1.3);
      final before = notifier.gameStateNotifier.value;
      unawaited(notifier.submitTurn('Le persone contano su di te.'));
      await tester.pump();
      await back(tester);
      expect(find.textContaining('viene annullato'), findsOneWidget);
      notifier.abandonTurn();
      await settle(tester);
      expect(notifier.gameStateNotifier.value, same(before));
      expect(notifier.isLoading, isFalse);
      await tester.tap(find.text('RESTA'));
      await settle(tester);
      await close(tester);
    });

    testWidgets('in partita chiude il manuale, poi chiede conferma',
        (tester) async {
      notifier.switchScreen('terminal');
      await show(tester, TerminalScreen(notifier: notifier));
      await tester.enterText(
          find.byKey(const Key('mobile_input_field')), '/manuale');
      await tester.tap(find.byKey(const Key('mobile_send')));
      await settle(tester);
      await back(tester);
      expect(find.byKey(const Key('manual_overlay')), findsNothing);
      await back(tester);
      expect(find.text('TORNARE AL MENU?'), findsOneWidget);
      await tester.tap(find.text('RESTA'));
      await settle(tester);
      expect(notifier.currentScreen, 'terminal');
      await back(tester);
      await tester.runAsync(() async {
        final left = Completer<void>();
        notifier.addListener(() {
          if (notifier.currentScreen == 'menu' && !left.isCompleted) {
            left.complete();
          }
        });
        await tester.tap(find.text('TORNA AL MENU'));
        await tester.pump();
        await left.future;
      });
      await settle(tester);
      expect(notifier.currentScreen, 'menu');
      await close(tester);
    });
  });

  testWidgets('aree di tocco di almeno 48 dp', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, menu());
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await open(tester, 'CONFIGURA CANALE');
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await back(tester, until: find.text('NUOVA CONNESSIONE'));
    await open(tester, 'NUOVA CONNESSIONE');
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await close(tester);
    await show(tester, TerminalScreen(notifier: notifier));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await close(tester);
    handle.dispose();
  });
}

class _SilentBootAudio implements BootAudioService {
  @override
  Future<void> initialize({
    required String appDataPath,
    required bool audioEnabled,
    bool? musicEnabled,
    bool? sfxEnabled,
  }) async {}

  @override
  Future<void> transitionToBoot() async {}

  @override
  Future<void> transitionToMenu() async {}
}
