import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:aura_core/aura_testing.dart' hide BootstrapFallbackPolicy;
import 'package:aura_core/aura_offline.dart' hide BootstrapFallbackPolicy;
import 'package:aura_app/src/screens/boot_menu_screen.dart';
import 'package:aura_app/src/audio/boot_audio_service.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GameControllerNotifier notifier;
  late GameState testState;

  setUp(() {
    final bridge = MockInferenceBridge();
    testState = GameState.initial(
      sessionId: "boot-test-session",
      aiIdentityId: "panopticon",
      targetObjectiveId: "containment_grid_override",
    );
    notifier = GameControllerNotifier(
      bridge: bridge,
      initialState: testState,
    );
  });

  group('BootMenuScreen - Lifecycle & Initialization (Fase 3)', () {
    testWidgets('Models and audio initialize in correct sequential order',
        (WidgetTester tester) async {
      final fakeAudio = FakeBootAudioService();
      final modelsCompleter = Completer<ModelInitializationResult>();
      final events = <String>[];
      int modelsCallCount = 0;

      Future<ModelInitializationResult> fakeInitializeModels() async {
        modelsCallCount++;
        events.add('models:start');
        final result = await modelsCompleter.future;
        events.add('models:complete');
        return result;
      }

      fakeAudio.onEvent = (event) => events.add(event);

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: fakeAudio,
              initializeModels: fakeInitializeModels,
            ),
          ),
        ),
      );

      // Start the future and wait for the first 2 steps to complete (600ms)
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(); // Allow microtasks to execute the models callback

      expect(modelsCallCount, equals(1));
      expect(events, contains('models:start'));
      expect(events, isNot(contains('models:complete')));
      expect(events, isNot(contains('audio:start')));

      // Complete models initialization with online status
      modelsCompleter.complete(const ModelInitializationResult(
        status: ModelInitializationStatus.online,
        activeProfile: "Test Profile",
      ));
      await tester.pump(); // Advance microtasks

      // Wait for next delayed steps (300ms + 300ms)
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(); // Allow microtasks to start audio

      // Models should be complete and audio should have started
      expect(events, contains('models:complete'));
      expect(events, contains('audio:start'));
      expect(events, isNot(contains('audio:complete')));

      // Complete audio initialization
      fakeAudio.initCompleter.complete();
      await tester.pump();
      await tester.pump(const Duration(
          milliseconds: 1800)); // wait for boot to complete including delays

      expect(events, contains('audio:complete'));
      expect(events, contains('audio:boot'));
      expect(
          events,
          isNot(contains(
              'audio:transition'))); // Transition happens at menu proceed
      expect(fakeAudio.initializeCallCount, equals(1));
      expect(fakeAudio.transitionToBootCallCount, equals(1));
      expect(fakeAudio.transitionCallCount, equals(0));

      // Confirm log prints for online profile
      expect(
          find.textContaining('Model Router profile: [Test Profile] loaded.'),
          findsOneWidget);
      expect(find.textContaining('ACTIVE ENGINES IDENTIFIED AND ROUTED.'),
          findsOneWidget);
      expect(find.textContaining('CONNECTING TO NEURAL PORT'), findsOneWidget);

      // Verify sequence order
      final modelsStartIndex = events.indexOf('models:start');
      final modelsCompleteIndex = events.indexOf('models:complete');
      final audioStartIndex = events.indexOf('audio:start');
      final audioCompleteIndex = events.indexOf('audio:complete');

      expect(modelsStartIndex < modelsCompleteIndex, isTrue);
      expect(modelsCompleteIndex < audioStartIndex, isTrue);
      expect(audioStartIndex < audioCompleteIndex, isTrue);

      // Now press Enter to transition to menu
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(fakeAudio.transitionCallCount, equals(1));
      expect(events, contains('audio:transition'));
    });

    testWidgets('Models initialize with no models warning logs',
        (WidgetTester tester) async {
      final fakeAudio = FakeBootAudioService();
      final modelsCompleter = Completer<ModelInitializationResult>();

      Future<ModelInitializationResult> fakeInitializeModels() async {
        return modelsCompleter.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: fakeAudio,
              initializeModels: fakeInitializeModels,
            ),
          ),
        ),
      );

      // Start future
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      // Resolve with noModelsDiscovered status
      modelsCompleter.complete(const ModelInitializationResult(
        status: ModelInitializationStatus.noModelsDiscovered,
        activeProfile: "Offline Fallback",
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      // Complete audio
      fakeAudio.initCompleter.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1800));

      // Verify warnings instead of online profile success prints
      expect(find.textContaining('Nessun modello rilevato.'), findsOneWidget);
      expect(
          find.textContaining('Configurazione modelli predefinita mantenuta.'),
          findsOneWidget);
      expect(find.textContaining('Model Router profile'), findsNothing);
      expect(find.textContaining('ACTIVE ENGINES IDENTIFIED'), findsNothing);
    });

    testWidgets('Models initialize with unavailable warning logs',
        (WidgetTester tester) async {
      final fakeAudio = FakeBootAudioService();
      final modelsCompleter = Completer<ModelInitializationResult>();

      Future<ModelInitializationResult> fakeInitializeModels() async {
        return modelsCompleter.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: fakeAudio,
              initializeModels: fakeInitializeModels,
            ),
          ),
        ),
      );

      // Start future
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      // Resolve with unavailable status
      modelsCompleter.complete(const ModelInitializationResult(
        status: ModelInitializationStatus.unavailable,
        activeProfile: "Offline Fallback",
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      // Complete audio
      fakeAudio.initCompleter.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1800));

      // Verify warnings instead of online profile success prints
      expect(
          find.textContaining('Model Router non disponibile.'), findsOneWidget);
      expect(
          find.textContaining('Configurazione modelli predefinita mantenuta.'),
          findsOneWidget);
      expect(find.textContaining('Model Router profile'), findsNothing);
      expect(find.textContaining('ACTIVE ENGINES IDENTIFIED'), findsNothing);
    });

    testWidgets('Pending models: Press Enter not visible and Enter key ignored',
        (WidgetTester tester) async {
      final fakeAudio = FakeBootAudioService();
      final modelsCompleter = Completer<ModelInitializationResult>();

      Future<ModelInitializationResult> fakeInitializeModels() async {
        return modelsCompleter.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: fakeAudio,
              initializeModels: fakeInitializeModels,
            ),
          ),
        ),
      );

      // Start future and advance to model init step
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      // Models are pending, verify "PREMI ENTER" is not visible
      expect(find.textContaining('PREMI ENTER'), findsNothing);

      // Send Enter key keydown event
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      // Verify menu options are not visible (did not proceed to menu)
      expect(find.textContaining('PROGETTO SINDROME'), findsNothing);
    });

    testWidgets('Audio initialization throws: boot still succeeds in mute mode',
        (WidgetTester tester) async {
      final fakeAudio = FakeBootAudioService()..throwOnError = true;
      final modelsCompleter = Completer<ModelInitializationResult>()
        ..complete(const ModelInitializationResult(
          status: ModelInitializationStatus.online,
          activeProfile: "Test Profile",
        ));

      Future<ModelInitializationResult> fakeInitializeModels() async {
        return modelsCompleter.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: fakeAudio,
              initializeModels: fakeInitializeModels,
            ),
          ),
        ),
      );

      // Complete models and start audio
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(); // Allow microtask to start audio

      // Trigger audio init error
      fakeAudio.initCompleter.complete();
      await tester.pump();

      // Wait out the rest of the boot delays (ASCII art + Enter visible)
      await tester.pump(const Duration(milliseconds: 1800));

      // Boot should be completed even if audio threw an error
      expect(find.textContaining('PREMI ENTER'), findsOneWidget);

      // Verify that audio initialized was called
      expect(fakeAudio.initializeCallCount, equals(1));
    });

    testWidgets(
        'Widget disposed during boot: completing futures does not throw setState after dispose',
        (WidgetTester tester) async {
      final fakeAudio = FakeBootAudioService();
      final modelsCompleter = Completer<ModelInitializationResult>();

      Future<ModelInitializationResult> fakeInitializeModels() async {
        return modelsCompleter.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GameControllerProvider(
              notifier: notifier,
              child: BootMenuScreen(
                dependencyService: const FakeLlamaServerDependencyService(),
                notifier: notifier,
                audioService: fakeAudio,
                initializeModels: fakeInitializeModels,
              ),
            ),
          ),
        ),
      );

      // Start future and advance to model init step
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      // Verify models initialized count
      expect(fakeAudio.initializeCallCount, equals(0));

      // Remove the widget from tree to trigger dispose
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));

      // Now complete the pending futures
      modelsCompleter.complete(const ModelInitializationResult(
        status: ModelInitializationStatus.online,
        activeProfile: "Test Profile",
      ));
      fakeAudio.initCompleter.complete();

      // Pump and verify no errors are thrown
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Double avvio: multiple widget rebuilds do not trigger multiple initializations',
        (WidgetTester tester) async {
      final fakeAudio = FakeBootAudioService();
      final modelsCompleter = Completer<ModelInitializationResult>();
      int modelsCallCount = 0;

      Future<ModelInitializationResult> fakeInitializeModels() async {
        modelsCallCount++;
        return modelsCompleter.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: fakeAudio,
              initializeModels: fakeInitializeModels,
            ),
          ),
        ),
      );

      // Start future and advance to model init step
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      // Rebuild the widget multiple times with the same state (same hot-rebuild simulation)
      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: fakeAudio,
              initializeModels: fakeInitializeModels,
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: fakeAudio,
              initializeModels: fakeInitializeModels,
            ),
          ),
        ),
      );

      expect(modelsCallCount, equals(1));
    });

    testWidgets(
        'Unexpected error during boot: displays critical error and offers retry interaction',
        (WidgetTester tester) async {
      final fakeAudio = FakeBootAudioService();

      Future<ModelInitializationResult> fakeInitializeModelsWithCrash() async {
        throw Exception("Unexpected internal error!");
      }

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: fakeAudio,
              initializeModels: fakeInitializeModelsWithCrash,
            ),
          ),
        ),
      );

      // Start future and let it throw
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      // Check that critical error message and retry prompt are visible
      expect(find.textContaining('CRITICAL ERROR'), findsOneWidget);
      expect(find.textContaining('INVIO PER RIPROVARE'), findsOneWidget);

      // Pushing enter when error is active does NOT open main menu (PROGETTO SINDROME not visible)
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();

      expect(find.textContaining('PROGETTO SINDROME'), findsNothing);

      // Consume the pending retry sequence timers to prevent test leak errors
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets(
        'Managed inference failure emits distinct error logs preserving model configuration',
        (WidgetTester tester) async {
      final fakeAudio = FakeBootAudioService();
      fakeAudio.initCompleter.complete();
      final failingNotifier = TestFailingBootstrapNotifier(
        bridge: MockInferenceBridge(),
        initialState: testState,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: failingNotifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: failingNotifier,
              audioService: fakeAudio,
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();

      expect(find.textContaining('MANAGED INFERENCE STARTUP FAILED'),
          findsOneWidget);
      expect(
          find.textContaining('MODEL CONFIGURATION PRESERVED'), findsOneWidget);
      expect(
          find.textContaining('RUNTIME PROCESSES NOT STARTED'), findsOneWidget);
      expect(find.textContaining('CRITICAL ERROR'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('BootMenuScreen - Disconnessione coordinata', () {
    testWidgets(
        'DISCONNETTI delega allo spegnimento coordinato invece di terminare il processo',
        (WidgetTester tester) async {
      final disconnectCompleter = Completer<void>();
      var disconnectCalls = 0;

      Future<void> fakeDisconnect() {
        disconnectCalls++;
        return disconnectCompleter.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: notifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: notifier,
              audioService: FakeBootAudioService(),
              initialSubScreen: "menu",
              onDisconnect: fakeDisconnect,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.digit6);
      // Avanza la sequenza di lampeggiamento della voce di menu (6 cicli da 60 ms).
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(disconnectCalls, equals(1));

      disconnectCompleter.complete();
      await tester.pump();
    });
  });

  group('BootMenuScreen - Conferma sovrascrittura sessione', () {
    Future<void> openNewConnection(
      WidgetTester tester,
      GameControllerNotifier sessionNotifier,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: sessionNotifier,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: sessionNotifier,
              audioService: FakeBootAudioService(),
              initialSubScreen: "menu",
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    testWidgets('con sessione salvata chiede conferma e ANNULLA resta nel menu',
        (WidgetTester tester) async {
      final sessionNotifier = _NotifierWithSavedSession(
        bridge: MockInferenceBridge(),
        initialState: testState,
      );

      await openNewConnection(tester, sessionNotifier);

      expect(find.text('SOVRASCRIVERE LA SESSIONE SALVATA?'), findsOneWidget);

      await tester.tap(find.text('ANNULLA'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('SOVRASCRIVERE LA SESSIONE SALVATA?'), findsNothing);
      expect(find.textContaining('NUOVA CONNESSIONE'), findsWidgets);
      expect(find.textContaining('BRIEFING DI CONNESSIONE'), findsNothing);
    });

    testWidgets('con sessione salvata SOVRASCRIVI apre il briefing',
        (WidgetTester tester) async {
      final sessionNotifier = _NotifierWithSavedSession(
        bridge: MockInferenceBridge(),
        initialState: testState,
      );

      await openNewConnection(tester, sessionNotifier);
      await tester.tap(find.text('SOVRASCRIVI'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('BRIEFING DI CONNESSIONE'), findsOneWidget);
    });

    testWidgets('senza sessione salvata non mostra il dialogo',
        (WidgetTester tester) async {
      await openNewConnection(tester, notifier);

      expect(find.text('SOVRASCRIVERE LA SESSIONE SALVATA?'), findsNothing);
      expect(find.textContaining('BRIEFING DI CONNESSIONE'), findsOneWidget);
    });
  });

  group('BootMenuScreen - leggibilità e registrazioni', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('aura_menu'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<GameControllerNotifier> open(
      WidgetTester tester, {
      required String screen,
      Size size = const Size(1280, 560),
      GameControllerNotifier? using,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final n = using ??
          GameControllerNotifier(
            bridge: MockInferenceBridge(),
            initialState: testState,
            customStoragePath: dir.path,
          );
      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: n,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: n,
              audioService: FakeBootAudioService(),
              initialSubScreen: screen,
            ),
          ),
        ),
      );
      await tester.pump();
      return n;
    }

    Future<void> choose(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    testWidgets('su uno schermo basso tutte le voci restano visibili',
        (tester) async {
      await open(tester, screen: 'menu');
      final footer = tester.getRect(find.textContaining('ROUTER PROFILO'));
      final last = tester.getRect(find.text('DISCONNETTI'));
      expect(last.bottom, lessThan(footer.top));
      expect(find.byKey(const Key('main_menu_scrollbar')), findsOneWidget);
    });

    testWidgets('su Windows le impostazioni hanno il velo dietro ai testi',
        (tester) async {
      await open(tester, screen: 'settings');
      expect(find.byKey(const Key('subscreen_scrim')), findsOneWidget);
      await open(tester, screen: 'menu');
    });

    testWidgets(
        'le registrazioni hanno la data come titolo e i nomi di chi '
        'parla', (tester) async {
      final started = DateTime(2026, 12, 17, 21, 36);
      final name =
          'play_session_app-session-${started.millisecondsSinceEpoch}.json';
      Directory('${dir.path}/replays').createSync();
      File('${dir.path}/replays/$name').writeAsStringSync(
          '{"session_id":"x","total_turns":1,"entries":[{"turn_id":1,'
          '"user_input":"Chi sei?","actor_response":"Un guardiano."}]}');

      await open(tester, screen: 'menu');
      await choose(tester, LogicalKeyboardKey.digit3);
      expect(find.text('PARTITA DEL 17/12/2026, 21:36'), findsOneWidget);
      expect(find.textContaining(name), findsOneWidget);

      await tester.tap(find.text('PARTITA DEL 17/12/2026, 21:36'));
      await tester.pump();
      expect(find.text('PARTITA DEL 17/12/2026, 21:36'), findsOneWidget);
      expect(find.text('HACKER> Chi sei?'), findsOneWidget);
      expect(find.text('PANOPTICON> Un guardiano.'), findsOneWidget);
    });

    testWidgets('una registrazione danneggiata lo dice', (tester) async {
      Directory('${dir.path}/replays').createSync();
      File('${dir.path}/replays/play_session_rotta.json')
          .writeAsStringSync('{"session_id":');
      await open(tester, screen: 'menu');
      await choose(tester, LogicalKeyboardKey.digit3);
      await tester.tap(find.textContaining('play_session_rotta'));
      await tester.pump();
      expect(find.textContaining('danneggiata'), findsOneWidget);
    });

    testWidgets('una partita salvata illeggibile lo dice', (tester) async {
      final n = _NotifierWithUnreadableSession(
        bridge: MockInferenceBridge(),
        initialState: testState,
      );
      await open(tester, screen: 'menu', using: n);
      await choose(tester, LogicalKeyboardKey.digit2);
      expect(find.textContaining('non si può leggere'), findsOneWidget);
    });
  });

  group('BootMenuScreen - aggiornamenti', () {
    GameControllerNotifier make(String version, {bool available = false}) {
      final n = GameControllerNotifier(
        bridge: MockInferenceBridge(),
        initialState: testState,
        installedVersion: version,
      );
      if (available) {
        n.availableUpdate = UpdateAvailable(
          UpdateManifest(
            keyId: 'aura-catalog-release-2026-01',
            version: '0.7.1',
            releaseKind: UpdateReleaseKind.official,
            sourceCommit: 'unknown',
            issuedAt: '2026-12-21T10:00:00Z',
            packages: [
              UpdatePackage(
                platform: UpdatePackagePlatform.windowsInstaller,
                fileName: 'AURA-Setup-0.7.1.exe',
                sizeBytes: 1000,
                sha256: 'ab' * 32,
              ),
            ],
          ),
          'https://github.com/naturewhisp/aura/releases/tag/v0.7.1',
          const <String, dynamic>{},
        );
      }
      return n;
    }

    Future<void> show(
      WidgetTester tester,
      GameControllerNotifier n, {
      String sub = 'menu',
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: n,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: n,
              audioService: FakeBootAudioService(),
              initialSubScreen: sub,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }

    const noticeText =
        'A.U.R.A. controlla una volta al giorno se ci sono versioni nuove su GitHub. Puoi disattivarlo nelle impostazioni.';

    testWidgets('riga di versione nuova presente solo con availableUpdate',
        (tester) async {
      await show(tester, make('0.6.0', available: true));
      expect(find.text('NUOVA VERSIONE DISPONIBILE: v0.7.1'), findsOneWidget);
      expect(find.text('[APRI PAGINA]'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      await show(tester, make('0.6.0'));
      expect(find.textContaining('NUOVA VERSIONE DISPONIBILE'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'avvio fallito: il controllo parte e la riga compare, '
        'senza riavviare il motore', (tester) async {
      final n = _NotifierWithRemoteUpdate(
        bridge: MockInferenceBridge(),
        initialState: testState,
        found: make('0.6.0', available: true).availableUpdate!,
      );
      var engineStarts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: GameControllerProvider(
            notifier: n,
            child: BootMenuScreen(
              dependencyService: const FakeLlamaServerDependencyService(),
              notifier: n,
              audioService: FakeBootAudioService(),
              initializeModels: () async {
                engineStarts++;
                throw StateError('motore fermo');
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(n.checks, 0);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(find.textContaining('CRITICAL ERROR'), findsOneWidget);
      expect(n.checks, 1);
      expect(find.textContaining('NUOVA VERSIONE DISPONIBILE'), findsNothing);

      n.arrived.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('NUOVA VERSIONE DISPONIBILE: v0.7.1'), findsOneWidget);
      expect(find.text('[APRI PAGINA]'), findsOneWidget);
      expect(find.byKey(const Key('update_notice_line')), findsNothing);
      expect(engineStarts, 1);

      // Il tocco apre la pagina: non vale come «tocca per riprovare».
      await tester.tap(find.byKey(const Key('update_available_line')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(engineStarts, 1);
      expect(find.textContaining('CRITICAL ERROR'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('avviso del primo avvio: sparisce al tocco', (tester) async {
      final n = make('0.6.0');
      await show(tester, n);
      expect(find.text(noticeText), findsOneWidget);
      await tester.tap(find.text(noticeText));
      await tester.pump();
      expect(n.updateNoticeSeen, isTrue);
      expect(find.text(noticeText), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('avviso assente se già visto o su build di sviluppo',
        (tester) async {
      final seen = make('0.6.0')..updateNoticeSeen = true;
      await show(tester, seen);
      expect(find.text(noticeText), findsNothing);
      await tester.pumpWidget(const SizedBox());

      await show(tester, make('unknown'));
      expect(find.text(noticeText), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('aprire le impostazioni segna l\'avviso come visto',
        (tester) async {
      final n = make('0.6.0');
      await show(tester, n);
      final entry = find.textContaining('CONFIGURA CANALE').first;
      await tester.ensureVisible(entry);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(entry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(n.updateNoticeSeen, isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('impostazioni: toggle e link alla versione ufficiale',
        (tester) async {
      await show(tester, make('0.6.0'), sub: 'settings');
      await tester.scrollUntilVisible(
        find.text('ULTIMA VERSIONE UFFICIALE'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('--- AGGIORNAMENTI ---'), findsOneWidget);
      expect(find.text('CONTROLLA AGGIORNAMENTI'), findsOneWidget);
      expect(find.text('ULTIMA VERSIONE UFFICIALE'), findsOneWidget);
      expect(
          find.text('Non disponibile sulle build di sviluppo'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'impostazioni su build di sviluppo: niente toggle, resta il link',
        (tester) async {
      await show(tester, make('unknown'), sub: 'settings');
      await tester.scrollUntilVisible(
        find.text('ULTIMA VERSIONE UFFICIALE'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(
          find.text('Non disponibile sulle build di sviluppo'), findsOneWidget);
      expect(find.text('CONTROLLA AGGIORNAMENTI'), findsNothing);
      expect(find.text('ULTIMA VERSIONE UFFICIALE'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

class _NotifierWithUnreadableSession extends _NotifierWithSavedSession {
  _NotifierWithUnreadableSession({
    required super.bridge,
    required super.initialState,
  });

  @override
  Future<bool> resumeGame() async => false;
}

class _NotifierWithSavedSession extends GameControllerNotifier {
  _NotifierWithSavedSession({
    required super.bridge,
    required super.initialState,
  });

  @override
  bool get activeSessionExists => true;
}

/// Il controllo trova [found] quando si completa [arrived].
class _NotifierWithRemoteUpdate extends GameControllerNotifier {
  _NotifierWithRemoteUpdate({
    required super.bridge,
    required super.initialState,
    required this.found,
  }) : super(installedVersion: '0.6.0');

  final UpdateAvailable found;
  final Completer<void> arrived = Completer<void>();
  int checks = 0;

  @override
  Future<void> startUpdateCheck() async {
    checks++;
    await arrived.future;
    availableUpdate = found;
    notifyListeners();
  }
}

class TestFailingBootstrapNotifier extends GameControllerNotifier {
  TestFailingBootstrapNotifier({
    required super.bridge,
    required super.initialState,
  });

  @override
  Future<void> performManagedBootstrap({
    BootstrapFallbackPolicy fallbackPolicy = BootstrapFallbackPolicy.failClosed,
    LocalInferenceServices? services,
    void Function(double progress, String log)? onProgress,
  }) async {
    onProgress?.call(
        1.0, 'AURA_INIT> [ERROR] MANAGED INFERENCE STARTUP FAILED.');
    onProgress?.call(1.0, 'AURA_INIT> MODEL CONFIGURATION PRESERVED.');
    onProgress?.call(1.0, 'AURA_INIT> RUNTIME PROCESSES NOT STARTED.');
    throw StateError('Simulated managed bootstrap failure');
  }
}

class FakeBootAudioService implements BootAudioService {
  final Completer<void> initCompleter = Completer<void>();
  bool throwOnError = false;
  void Function(String)? onEvent;

  int initializeCallCount = 0;
  int transitionToBootCallCount = 0;
  int transitionCallCount = 0;

  @override
  Future<void> initialize({
    required String appDataPath,
    required bool audioEnabled,
    bool? musicEnabled,
    bool? sfxEnabled,
  }) async {
    initializeCallCount++;
    onEvent?.call('audio:start');
    await initCompleter.future;
    if (throwOnError) {
      throw Exception("Simulated audio error");
    }
    onEvent?.call('audio:complete');
  }

  @override
  Future<void> transitionToBoot() async {
    transitionToBootCallCount++;
    onEvent?.call('audio:boot');
  }

  @override
  Future<void> transitionToMenu() async {
    transitionCallCount++;
    onEvent?.call('audio:transition');
  }
}
