import 'dart:async';

import 'package:aura_app/src/audio/boot_audio_service.dart';
import 'package:aura_app/src/platform/embedded_engine.dart';
import 'package:aura_app/src/platform/mobile.dart';
import 'package:aura_app/src/screens/boot_menu_screen.dart';
import 'package:aura_app/src/settings/app_settings.dart';
import 'package:aura_app/src/settings/settings_repository.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_app/src/updates/update_install_controller.dart';
import 'package:aura_app/src/updates/update_installer.dart';
import 'package:aura_core/aura_testing.dart' hide BootstrapFallbackPolicy;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_update_installer.dart';

/// Installazione automatica nel menu e nelle impostazioni, su un telefono
/// stretto: la regia è quella vera, l'installatore è finto.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const apk = 'AURA-0.8.0.apk';
  const found = 'NUOVA VERSIONE DISPONIBILE: v0.8.0';
  const openPage = '[APRI PAGINA]';
  const installNow = '[INSTALLA ORA]';
  const later = '[PIÙ TARDI]';
  const option = 'INSTALLA AUTOMATICAMENTE';
  const missing =
      'Manca il permesso: Android chiederà conferma a ogni aggiornamento';
  const dialogTitle = 'PERMESSO DI ANDROID';

  UpdateInstallStatus phase(UpdateInstallPhase phase,
          {int bytes = 1000, UpdateWait? waitsFor}) =>
      UpdateInstallStatus(phase: phase, bytes: bytes, waitsFor: waitsFor);

  late List<String> log;
  late FakeUpdateInstaller installer;
  late _Notifier notifier;
  late UpdateInstallController controller;

  void create({
    String version = '0.7.0',
    bool enabled = true,
    UpdatePackagePlatform platform = UpdatePackagePlatform.android,
  }) {
    log = [];
    installer = FakeUpdateInstaller(log);
    notifier = _Notifier(log, version)
      ..updateNoticeSeen = true
      ..updateAutoInstall = enabled
      ..availableUpdate = _update(platform);
  }

  setUp(() {
    debugMobileLayoutOverride = true;
    create();
  });
  tearDown(() => debugMobileLayoutOverride = null);

  Future<void> show(
    WidgetTester tester, {
    String sub = 'menu',
    double scale = 1,
    bool withController = true,
    Size size = const Size(360, 640),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    controller =
        UpdateInstallController(notifier: notifier, installer: installer);
    addTearDown(controller.dispose);
    await tester.pumpWidget(GameControllerProvider(
      notifier: notifier,
      child: MaterialApp(
        // Come in main.dart: aperta la partita, il menu sparisce.
        home: ListenableBuilder(
          listenable: notifier,
          builder: (context, _) => notifier.currentScreen == 'terminal'
              ? const Text('PARTITA')
              : BootMenuScreen(
                  notifier: notifier,
                  dependencyService: const FakeLlamaServerDependencyService(),
                  audioService: _SilentAudio(),
                  initialSubScreen: sub,
                  updateInstall: withController ? controller : null,
                  embeddedEngine: EmbeddedEngine(
                    label: () => 'MOTORE DI PROVA',
                    isConfigured: () async => true,
                    initialize: () async => const ModelInitializationResult(
                      status: ModelInitializationStatus.online,
                      activeProfile: 'prova',
                    ),
                    buildSetup: ({required onComplete, onCancel}) =>
                        const SizedBox(),
                  ),
                ),
        ),
      ),
    ));
    await tester.pump();
  }

  Future<void> seconds(WidgetTester tester, int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  /// Smonta la schermata e chiude la regia, così non restano timer.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    controller.setMenuVisible(false);
    // Un'installazione in corso si segue fino all'esito.
    installer.statuses.clear();
    notifier
      ..availableUpdate = null
      ..notifyListeners();
    await seconds(tester, 1);
  }

  int count(String entry) => log.where((e) => e == entry).length;

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text(text));
    await tester.pump();
  }

  /// Sceglie una voce del menu e aspetta la fine del lampeggio.
  Future<void> choose(WidgetTester tester, String label) async {
    await tapText(tester, label);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  void ready() =>
      installer.statuses[apk] = phase(UpdateInstallPhase.ready, bytes: 1000);

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) =>
      states.forEach(tester.binding.handleAppLifecycleStateChanged);

  const toBackground = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ];
  const toForeground = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];

  group('riga del menu', () {
    final rows = <(String, List<String>, Future<void> Function(WidgetTester))>[
      (
        'IN ATTESA DEL WI-FI',
        [openPage],
        (tester) async {
          installer.afterDownload =
              phase(UpdateInstallPhase.waiting, waitsFor: UpdateWait.wifi);
        }
      ),
      (
        'IN ATTESA DEL MODELLO',
        [openPage],
        (tester) async {
          installer.errors['download'] = UpdateInstallError.busy;
          installer.statuses[apk] =
              phase(UpdateInstallPhase.idle, waitsFor: UpdateWait.model);
        }
      ),
      (
        'IN ATTESA',
        [openPage],
        (tester) async {
          installer.afterDownload = phase(UpdateInstallPhase.waiting);
        }
      ),
      (
        'DOWNLOAD: 42%',
        [openPage],
        (tester) async {
          installer.afterDownload =
              phase(UpdateInstallPhase.downloading, bytes: 429);
        }
      ),
      (
        'CONTROLLO DEL FILE',
        [],
        (tester) async {
          installer.afterDownload = phase(UpdateInstallPhase.verifying);
        }
      ),
      (
        'A.U.R.A. SI CHIUDE E SI AGGIORNA TRA 10 SECONDI',
        [installNow, later],
        (tester) async => ready()
      ),
      // Pronta, ma chiudere l'app fermerebbe il modello.
      (
        'IN ATTESA DEL MODELLO',
        [later],
        (tester) async => installer.statuses[apk] =
            phase(UpdateInstallPhase.ready, waitsFor: UpdateWait.model)
      ),
      (
        'IN ATTESA DEL MODELLO',
        [],
        (tester) async => installer.statuses[apk] = phase(
            UpdateInstallPhase.needsConfirmation,
            waitsFor: UpdateWait.model)
      ),
      (
        'INSTALLAZIONE IN CORSO',
        [],
        (tester) async =>
            installer.statuses[apk] = phase(UpdateInstallPhase.installing)
      ),
      (
        'ANDROID CHIEDE LA TUA CONFERMA',
        ['[RIPRENDI]'],
        (tester) async => installer.statuses[apk] =
            phase(UpdateInstallPhase.needsConfirmation)
      ),
      (
        'AGGIORNAMENTO NON INSTALLATO',
        ['[RIPROVA]', openPage],
        (tester) async => notifier.updateSkippedVersion = '0.8.0'
      ),
      for (final (error, missing, reason) in [
        ('installFailed', 0, ''),
        (UpdateInstallError.declined, 0, ''),
        (UpdateInstallError.noSpace, 0, '\nSPAZIO INSUFFICIENTE'),
        (
          UpdateInstallError.noSpace,
          1319000001,
          '\nSPAZIO INSUFFICIENTE: LIBERA CIRCA 1320 MB'
        ),
        // La cifra non riguarda gli altri errori.
        (UpdateInstallError.blocked, 5, '\nBLOCCATO DA ANDROID'),
      ])
        (
          'AGGIORNAMENTO NON INSTALLATO$reason',
          ['[RIPROVA]', openPage],
          (tester) async => installer.afterDownload = UpdateInstallStatus(
              phase: UpdateInstallPhase.failed,
              error: error,
              missingBytes: missing)
        ),
    ];
    const allActions = [
      openPage,
      installNow,
      later,
      '[RIPRENDI]',
      '[RIPROVA]',
    ];

    void expectRow(WidgetTester tester, String text, List<String> actions) {
      expect(find.text(found), findsOneWidget);
      expect(find.text(text), findsOneWidget);
      for (final action in allActions) {
        final finder = find.text(action);
        expect(finder, actions.contains(action) ? findsOneWidget : findsNothing,
            reason: action);
        if (!actions.contains(action)) continue;
        final area = tester.getSize(
            find.ancestor(of: finder, matching: find.byType(InkWell)).first);
        expect(area.width, greaterThanOrEqualTo(kMobileTapSize));
        expect(area.height, greaterThanOrEqualTo(kMobileTapSize));
      }
    }

    for (final (text, actions, prepare) in rows) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('$text $actions (testo $scale)', (tester) async {
          await prepare(tester);
          await show(tester, scale: scale);
          expectRow(tester, text, actions);
          await close(tester);
        });
      }
    }

    testWidgets('rimandata: PRONTA DA INSTALLARE, poi si installa a richiesta',
        (tester) async {
      ready();
      await show(tester);
      await tester.tap(find.text(later));
      await tester.pump();
      expectRow(tester, 'PRONTA DA INSTALLARE', [installNow]);
      await seconds(tester, 15);
      expect(count('install $apk'), 0);
      await tester.tap(find.text(installNow));
      await tester.pump();
      expect(count('install $apk'), 1);
      expect(find.text('INSTALLAZIONE IN CORSO'), findsOneWidget);
      await close(tester);
    });

    testWidgets('modello in corso: [INSTALLA ORA] spiega l\'attesa',
        (tester) async {
      installer.statuses[apk] =
          phase(UpdateInstallPhase.ready, waitsFor: UpdateWait.model);
      await show(tester);
      await tester.tap(find.text(later));
      await tester.pump();
      expectRow(tester, 'PRONTA DA INSTALLARE', [installNow]);
      await tester.tap(find.text(installNow));
      await tester.pump();
      expectRow(tester, 'IN ATTESA DEL MODELLO', [later]);
      expect(count('install $apk'), 0);
      ready();
      await seconds(tester, 1);
      expectRow(tester, 'A.U.R.A. SI CHIUDE E SI AGGIORNA TRA 10 SECONDI',
          [installNow, later]);
      await close(tester);
    });

    testWidgets('[RIPRENDI] riapre la conferma di Android', (tester) async {
      installer
        ..statuses[apk] = phase(UpdateInstallPhase.needsConfirmation)
        ..afterInstall = phase(UpdateInstallPhase.needsConfirmation);
      await show(tester);
      await tester.tap(find.text('[RIPRENDI]'));
      await tester.pump();
      expect(count('install $apk'), 1);
      await close(tester);
    });

    testWidgets('[RIPROVA] su una versione saltata la scarica', (tester) async {
      notifier.updateSkippedVersion = '0.8.0';
      await show(tester);
      expect(count('download $apk'), 0);
      await tester.tap(find.text('[RIPROVA]'));
      await tester.pump();
      expect(count('download $apk'), 1);
      expect(find.text('DOWNLOAD: 42%'), findsOneWidget);
      await close(tester);
    });

    final plain = <String, (void Function(), bool)>{
      'opzione spenta': (() => create(enabled: false), true),
      'versione di prova': (() => create(version: '0.8.0-rc.1'), true),
      'nessun pacchetto adatto': (
        () => create(platform: UpdatePackagePlatform.windowsInstaller),
        true
      ),
      'desktop, senza regia': (() {}, false),
    };
    for (final MapEntry(key: name, value: (prepare, withController))
        in plain.entries) {
      testWidgets('$name: la riga resta quella di sempre', (tester) async {
        prepare();
        await show(tester, withController: withController);
        await seconds(tester, 2);
        expect(find.text(found), findsOneWidget);
        expect(find.text(openPage), findsOneWidget);
        expect(find.byKey(const Key('update_available_line')), findsOneWidget);
        expect(find.byKey(const Key('update_install_line')), findsNothing);
        await close(tester);
      });
    }

    testWidgets('stato non ancora noto: riga di sempre, niente a metà',
        (tester) async {
      final gate = installer.gates['status'] = Completer<void>();
      await show(tester);
      expect(find.byKey(const Key('update_available_line')), findsOneWidget);
      expect(find.byKey(const Key('update_install_line')), findsNothing);
      gate.complete();
      await tester.pump();
      expect(find.byKey(const Key('update_install_line')), findsOneWidget);
      await close(tester);
    });

    testWidgets('il conto non sposta nulla e si annuncia una volta sola',
        (tester) async {
      final semantics = tester.ensureSemantics();
      ready();
      await show(tester);
      final line = find.byKey(const Key('update_install_line'));
      final button = tester.getRect(find.text(installNow));
      final size = tester.getSize(line);
      final spoken = find.bySemanticsLabel(RegExp('SI CHIUDE E SI AGGIORNA'));
      final node = tester.getSemantics(spoken);
      expect(node.flagsCollection.isLiveRegion, isTrue);
      final label = node.label;
      for (var left = 9; left >= 1; left--) {
        await seconds(tester, 1);
        expect(
            find.text('A.U.R.A. SI CHIUDE E SI AGGIORNA TRA $left '
                '${left == 1 ? 'SECONDO' : 'SECONDI'}'),
            findsOneWidget);
        expect(tester.getSize(line), size);
        expect(tester.getRect(find.text(installNow)), button);
        // L'etichetta non cambia: il lettore di schermo non la ripete.
        expect(tester.getSemantics(spoken).label, label);
      }
      final action = tester.getSemantics(find.text(installNow));
      expect(action.flagsCollection.isButton, isTrue);
      expect(action.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      semantics.dispose();
      await close(tester);
    });
  });

  group('installazione solo dal menu in vista', () {
    Future<void> startCountdown(WidgetTester tester) async {
      ready();
      await show(tester);
      await seconds(tester, 3);
      expect(controller.secondsLeft, 7);
    }

    /// Fuori dal menu il conto è fermo e non si installa.
    Future<void> expectStopped(WidgetTester tester) async {
      expect(controller.secondsLeft, isNull);
      await seconds(tester, 15);
      expect(controller.secondsLeft, isNull);
      expect(count('install $apk'), 0);
    }

    for (final label in [
      'CONFIGURA CANALE',
      'MANUALE OPERATIVO',
      'ARMED LOGS REPLAY',
      'NUOVA CONNESSIONE',
    ]) {
      testWidgets('$label ferma il conto dal tocco; al ritorno riparte da 10',
          (tester) async {
        await startCountdown(tester);
        await tapText(tester, label);
        expect(controller.secondsLeft, isNull);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
        await expectStopped(tester);
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump();
        expect(controller.secondsLeft, 10);
        await close(tester);
      });
    }

    testWidgets('una finestra sopra il menu ferma il conto', (tester) async {
      notifier.saved = true;
      await startCountdown(tester);
      await choose(tester, 'NUOVA CONNESSIONE');
      expect(find.byType(AlertDialog), findsOneWidget);
      await expectStopped(tester);
      await tester.tap(find.text('ANNULLA'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(controller.secondsLeft, isNotNull);
      await close(tester);
    });

    testWidgets('in secondo piano il conto è fermo, al ritorno riparte',
        (tester) async {
      await startCountdown(tester);
      lifecycle(tester, toBackground);
      await expectStopped(tester);
      lifecycle(tester, toForeground);
      await tester.pump();
      expect(controller.secondsLeft, 10);
      await close(tester);
    });

    testWidgets('schermata chiusa: conto fermo', (tester) async {
      await startCountdown(tester);
      await tester.pumpWidget(const SizedBox());
      await expectStopped(tester);
      await close(tester);
    });

    testWidgets('schermata d\'avvio: nessun conto', (tester) async {
      ready();
      await show(tester, sub: 'boot');
      await expectStopped(tester);
      await close(tester);
    });

    testWidgets('alla fine del conto installa', (tester) async {
      await startCountdown(tester);
      await seconds(tester, 7);
      expect(count('install $apk'), 1);
      await close(tester);
    });
  });

  group('nessuna partita durante l\'installazione', () {
    const blocked = {
      'PROGETTO SINDROME (TUTORIAL)': LogicalKeyboardKey.digit0,
      'NUOVA CONNESSIONE': LogicalKeyboardKey.digit1,
      'RIPRISTINA CONNESSIONE': LogicalKeyboardKey.digit2,
      'ARMED LOGS REPLAY': LogicalKeyboardKey.digit3,
      'MANUALE OPERATIVO': LogicalKeyboardKey.digit5,
    };
    const games = ['startTutorial', 'resumeGame'];

    Color? titleColor(WidgetTester tester, String label) =>
        tester.widget<Text>(find.text(label)).style!.color;

    void expectInMenu() {
      expect(find.text('DISCONNETTI'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(log.where(games.contains), isEmpty);
    }

    for (final MapEntry(key: label, value: key) in blocked.entries) {
      testWidgets('$label: né tocco né tastiera, finché non fallisce',
          (tester) async {
        // Con una sessione salvata: la conferma di sovrascrittura si vedrebbe.
        notifier.saved = true;
        installer.statuses[apk] = phase(UpdateInstallPhase.installing);
        await show(tester);
        final disabled = titleColor(tester, label);
        await choose(tester, label);
        expectInMenu();
        await tester.sendKeyEvent(key);
        await seconds(tester, 1);
        expectInMenu();

        installer.statuses[apk] = const UpdateInstallStatus(
            phase: UpdateInstallPhase.failed, error: 'installFailed');
        await seconds(tester, 2);
        expect(titleColor(tester, label), isNot(disabled));
        await choose(tester, label);
        await tester.pump();
        final opened = find.text('DISCONNETTI').evaluate().isEmpty ||
            find.byType(AlertDialog).evaluate().isNotEmpty ||
            log.any(games.contains);
        expect(opened, isTrue);
        await close(tester);
      });
    }

    testWidgets('spegnere l\'opzione a metà non riapre le partite',
        (tester) async {
      notifier.saved = true;
      installer.statuses[apk] = phase(UpdateInstallPhase.installing);
      await show(tester);
      await controller.setEnabled(false);
      await seconds(tester, 2);
      expect(find.text('INSTALLAZIONE IN CORSO'), findsOneWidget);
      await choose(tester, 'RIPRISTINA CONNESSIONE');
      expectInMenu();
      installer.statuses.remove(apk);
      await seconds(tester, 2);
      await choose(tester, 'RIPRISTINA CONNESSIONE');
      expect(log, contains('resumeGame'));
      await close(tester);
    });

    testWidgets('le impostazioni si aprono lo stesso', (tester) async {
      installer.statuses[apk] = phase(UpdateInstallPhase.installing);
      await show(tester);
      await choose(tester, 'CONFIGURA CANALE');
      expect(find.text('DISCONNETTI'), findsNothing);
      expect(find.text('CONFIGURA CANALE'), findsOneWidget);
      await close(tester);
    });

    testWidgets('in attesa della conferma si può giocare', (tester) async {
      notifier.saved = true;
      installer.statuses[apk] = phase(UpdateInstallPhase.needsConfirmation);
      await show(tester);
      await choose(tester, 'RIPRISTINA CONNESSIONE');
      expect(log, contains('resumeGame'));
      await close(tester);
    });

    for (final (label, entry) in [
      ('RIPRISTINA CONNESSIONE', 'resumeGame'),
      ('PROGETTO SINDROME (TUTORIAL)', 'startTutorial'),
    ]) {
      testWidgets('$label ancora in apertura: nessuna installazione',
          (tester) async {
        notifier.saved = label.startsWith('RIPRISTINA');
        ready();
        await show(tester);
        await seconds(tester, 3);
        final gate = notifier.gate = Completer<void>();
        await choose(tester, label);
        expect(log, contains(entry));
        expect(controller.secondsLeft, isNull);
        // Tornare nell'app a metà non rende di nuovo visibile il menu.
        lifecycle(tester, toBackground);
        lifecycle(tester, toForeground);
        await tester.tap(find.text(installNow));
        await seconds(tester, 15);
        expect(count('install $apk'), 0);
        expect(controller.secondsLeft, isNull);
        // Aperta la partita, il menu sparisce: la richiesta non resta in sospeso.
        await tester.pumpWidget(const SizedBox());
        gate.complete();
        controller.setMenuVisible(true);
        await seconds(tester, 1);
        expect(count('install $apk'), 0);
        await close(tester);
      });
    }

    for (final label in [
      'RIPRISTINA CONNESSIONE',
      'PROGETTO SINDROME (TUTORIAL)',
    ]) {
      for (final duringFlash in [true, false]) {
        testWidgets(
            '$label e poi [INSTALLA ORA] '
            '${duringFlash ? 'nel lampeggio' : 'nel caricamento'}: '
            'si apre la partita e basta', (tester) async {
          notifier
            ..saved = label.startsWith('RIPRISTINA')
            ..opens = true;
          final gate = notifier.gate = Completer<void>();
          ready();
          await show(tester);
          await seconds(tester, 3);
          final counts = <int?>[];
          controller.addListener(() => counts.add(controller.secondsLeft));

          await tapText(tester, label);
          if (duringFlash) await tester.tap(find.text(installNow));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 60));
          }
          if (!duringFlash) await tester.tap(find.text(installNow));
          gate.complete();
          await tester.pump();
          await tester.pump();
          expect(find.text('PARTITA'), findsOneWidget);
          await seconds(tester, 15);
          expect(count('install $apk'), 0);
          // Il menu che sta sparendo non è mai tornato in vista.
          expect(counts.nonNulls, isEmpty);

          notifier.switchScreen('menu');
          await tester.pump();
          await tester.pump();
          expect(controller.secondsLeft, 10);
          expect(count('install $apk'), 0);
          await close(tester);
        });
      }
    }

    testWidgets('controllo spento a metà: la riga spiega le voci disattivate',
        (tester) async {
      notifier.saved = true;
      installer.statuses[apk] = phase(UpdateInstallPhase.installing);
      await show(tester);
      await notifier.toggleUpdateCheck(false);
      notifier
        ..availableUpdate = null
        ..notifyListeners();
      await seconds(tester, 2);
      expect(find.text('INSTALLAZIONE IN CORSO'), findsOneWidget);
      expect(find.textContaining('NUOVA VERSIONE'), findsNothing);
      await choose(tester, 'RIPRISTINA CONNESSIONE');
      expectInMenu();
      installer.statuses.clear();
      await seconds(tester, 2);
      expect(find.text('INSTALLAZIONE IN CORSO'), findsNothing);
      await close(tester);
    });

    testWidgets('partita non aperta: il conto ricomincia', (tester) async {
      notifier.saved = true;
      ready();
      await show(tester);
      final gate = notifier.gate = Completer<void>();
      await choose(tester, 'RIPRISTINA CONNESSIONE');
      expect(controller.secondsLeft, isNull);
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(controller.secondsLeft, 10);
      await close(tester);
    });
  });

  /// Installatore e pacchetto della copia installata su Windows. La
  /// disposizione resta quella stretta: i testi dipendono solo dalla
  /// piattaforma dell'installatore.
  void createWindows({String version = '0.7.0', bool enabled = true}) {
    create(
      version: version,
      enabled: enabled,
      platform: UpdatePackagePlatform.windowsInstaller,
    );
    installer.platform = UpdatePackagePlatform.windowsInstaller;
  }

  group('riga del menu su Windows', () {
    for (final (name, error, text) in [
      (
        'installer bloccato',
        UpdateInstallError.blocked,
        'AGGIORNAMENTO NON INSTALLATO\nBLOCCATO DA WINDOWS O DALL\'ANTIVIRUS'
      ),
      (
        'installazione non riuscita',
        UpdateInstallError.notInstalled,
        'AGGIORNAMENTO NON INSTALLATO'
      ),
    ]) {
      testWidgets('$name: motivo, [RIPROVA] e [APRI PAGINA]', (tester) async {
        createWindows();
        installer.statuses[apk] =
            UpdateInstallStatus(phase: UpdateInstallPhase.failed, error: error);
        installer.afterDownload =
            UpdateInstallStatus(phase: UpdateInstallPhase.failed, error: error);
        await show(tester);
        await seconds(tester, 2);
        expect(find.text(text), findsOneWidget);
        expect(find.text('[RIPROVA]'), findsOneWidget);
        expect(find.text(openPage), findsOneWidget);
        await close(tester);
      });
    }
  });

  group('impostazioni', () {
    Future<void> settings(WidgetTester tester,
        {double scale = 1,
        bool withController = true,
        Size size = const Size(360, 640)}) async {
      await show(tester,
          sub: 'settings',
          scale: scale,
          withController: withController,
          size: size);
      await tester.scrollUntilVisible(
          find.text('ULTIMA VERSIONE UFFICIALE'), 150,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 200));
    }

    Finder optionSwitch() => find.descendant(
        of: find.ancestor(of: find.text(option), matching: find.byType(Row)),
        matching: find.byType(Switch));

    Switch readSwitch(WidgetTester tester) =>
        tester.widget<Switch>(optionSwitch());

    Future<void> toggle(WidgetTester tester) async {
      await tester.ensureVisible(optionSwitch());
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(optionSwitch());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('senza regia l\'opzione non c\'è', (tester) async {
      await settings(tester, withController: false);
      expect(find.text('CONTROLLA AGGIORNAMENTI'), findsOneWidget);
      expect(find.text(option), findsNothing);
      await close(tester);
    });

    testWidgets('build di sviluppo: l\'opzione non c\'è', (tester) async {
      create(version: 'unknown');
      await settings(tester);
      expect(find.text(option), findsNothing);
      await close(tester);
    });

    testWidgets('versione di prova: visibile ma disattivata', (tester) async {
      create(version: '0.8.0-rc.1');
      installer.permission = false;
      await settings(tester);
      expect(readSwitch(tester).onChanged, isNull);
      expect(readSwitch(tester).value, isFalse);
      expect(
          find.text('Non disponibile sulle versioni di prova'), findsOneWidget);
      expect(find.text(missing), findsNothing);
      await close(tester);
    });

    testWidgets('controllo spento: disattivata', (tester) async {
      installer.permission = false;
      await settings(tester);
      expect(readSwitch(tester).onChanged, isNotNull);
      expect(
          find.text('Scarica con il Wi-Fi la versione ufficiale nuova '
              '(circa 230 MB) e la installa dal menu, mai durante una partita'),
          findsOneWidget);
      await notifier.toggleUpdateCheck(false);
      await tester.pump();
      expect(readSwitch(tester).onChanged, isNull);
      expect(find.text(missing), findsNothing);
      await close(tester);
    });

    testWidgets('con il permesso si accende senza spiegazioni', (tester) async {
      create(enabled: false);
      await settings(tester);
      await toggle(tester);
      expect(find.text(dialogTitle), findsNothing);
      expect(notifier.updateAutoInstall, isTrue);
      expect(count('requestPermission'), 0);
      expect(find.text(missing), findsNothing);
      await toggle(tester);
      expect(notifier.updateAutoInstall, isFalse);
      await close(tester);
    });

    testWidgets('senza permesso: prima il riquadro, poi salva e apre la pagina',
        (tester) async {
      create(enabled: false);
      installer.permission = false;
      await settings(tester);
      log.clear();
      await toggle(tester);
      expect(find.text(dialogTitle), findsOneWidget);
      expect(
          find.text('Per aggiornarsi da sola, A.U.R.A. ha bisogno di un '
              'permesso. Nella prossima schermata scegli "Consenti sempre" (su '
              'altre versioni di Android attiva l\'interruttore), poi torna '
              'indietro. Android avvisa che può essere rischioso: A.U.R.A. lo '
              'usa solo per installare i propri aggiornamenti ufficiali, dopo '
              'averli controllati. Puoi toglierlo quando vuoi.'),
          findsOneWidget);
      expect(notifier.updateAutoInstall, isFalse);
      // Il permesso si rilegge prima di mostrare il riquadro.
      expect(log, ['canInstall']);

      final gate = notifier.settings.gate = Completer<void>();
      await tester.tap(find.text('APRI IMPOSTAZIONI'));
      await tester.pump();
      expect(notifier.updateAutoInstall, isTrue);
      expect(log, contains('save'));
      expect(count('requestPermission'), 0);
      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(count('requestPermission'), 1);
      expect(notifier.settings.saved!.updateAutoInstall, isTrue);
      expect(find.text(dialogTitle), findsNothing);
      await close(tester);
    });

    for (final (name, decline)
        in <(String, Future<void> Function(WidgetTester))>[
      ('[NON ORA]', (tester) => tester.tap(find.text('NON ORA'))),
      ('Indietro', (tester) => tester.binding.handlePopRoute()),
      ('un tocco fuori', (tester) => tester.tapAt(const Offset(5, 5))),
    ]) {
      testWidgets('$name lascia l\'opzione spenta', (tester) async {
        create(enabled: false);
        installer.permission = false;
        await settings(tester);
        await toggle(tester);
        expect(find.text(dialogTitle), findsOneWidget);
        await decline(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(dialogTitle), findsNothing);
        // Indietro chiude il riquadro, non le impostazioni.
        expect(find.text(option), findsOneWidget);
        expect(notifier.updateAutoInstall, isFalse);
        expect(count('requestPermission'), 0);
        await close(tester);
      });
    }

    testWidgets('due tocchi mostrano un solo riquadro', (tester) async {
      create(enabled: false);
      installer.permission = false;
      await settings(tester);
      readSwitch(tester).onChanged!(true);
      readSwitch(tester).onChanged!(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(dialogTitle), findsOneWidget);
      await close(tester);
    });

    testWidgets('la riga del permesso segue ciò che l\'utente fa in Android',
        (tester) async {
      installer.permission = false;
      await settings(tester);
      expect(find.text(missing), findsOneWidget);
      final grant = find.ancestor(
          of: find.text('CONCEDI'), matching: find.byType(InkWell));
      expect(tester.getSize(grant).height, greaterThanOrEqualTo(48));

      await tapText(tester, 'CONCEDI');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('NON ORA'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Era già accesa: rinunciare al permesso non la spegne.
      expect(notifier.updateAutoInstall, isTrue);

      await tapText(tester, 'CONCEDI');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('APRI IMPOSTAZIONI'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(count('requestPermission'), 1);

      lifecycle(tester, toBackground);
      installer.permission = true;
      lifecycle(tester, toForeground);
      await tester.pump();
      await tester.pump();
      expect(find.text(missing), findsNothing);
      expect(find.text('CONCEDI'), findsNothing);

      lifecycle(tester, toBackground);
      installer.permission = false;
      lifecycle(tester, toForeground);
      await tester.pump();
      await tester.pump();
      expect(find.text(missing), findsOneWidget);
      await close(tester);
    });

    testWidgets('permesso non leggibile: nessuna riga che dica che manca',
        (tester) async {
      installer.errors['canInstall'] = 'engine';
      await settings(tester);
      expect(controller.canInstall, isNull);
      expect(find.text(missing), findsNothing);
      await close(tester);
    });

    const windowsOption =
        'Scarica la versione ufficiale nuova (circa 1 GB) e la installa dal '
        'menu, mai durante una partita';

    for (final scale in [1.0, 1.3]) {
      testWidgets('su Windows dice quanto si scarica (testo $scale)',
          (tester) async {
        createWindows();
        await settings(tester, scale: scale);
        expect(find.text(windowsOption), findsOneWidget);
        expect(find.textContaining('230 MB'), findsNothing);
        expect(find.text(missing), findsNothing);
        await close(tester);
      });
    }

    testWidgets('su Windows il testo sta anche nella finestra desktop',
        (tester) async {
      createWindows();
      debugMobileLayoutOverride = false;
      await settings(tester, size: const Size(600, 900));
      expect(find.text(windowsOption), findsOneWidget);
      await close(tester);
    });

    testWidgets('su Windows si accende senza riquadro né permesso',
        (tester) async {
      createWindows(enabled: false);
      await settings(tester);
      await toggle(tester);
      expect(find.text(dialogTitle), findsNothing);
      expect(find.text(missing), findsNothing);
      expect(notifier.updateAutoInstall, isTrue);
      expect(count('requestPermission'), 0);
      await close(tester);
    });

    testWidgets('su Windows, versione di prova installata: disattivata',
        (tester) async {
      createWindows(version: '0.8.0-rc.1');
      await settings(tester);
      expect(readSwitch(tester).onChanged, isNull);
      expect(readSwitch(tester).value, isFalse);
      expect(
          find.text('Non disponibile sulle versioni di prova'), findsOneWidget);
      expect(find.text(windowsOption), findsNothing);
      await close(tester);
    });

    testWidgets('riquadro leggibile a 360 px con testo al 200%',
        (tester) async {
      final semantics = tester.ensureSemantics();
      create(enabled: false);
      installer.permission = false;
      await settings(tester, scale: 2);
      await toggle(tester);
      expect(find.text(dialogTitle), findsOneWidget);
      // Il testo scorre; i pulsanti restano in vista e si toccano bene.
      for (final label in ['APRI IMPOSTAZIONI', 'NON ORA']) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      expect(find.bySemanticsLabel(RegExp('ha bisogno di un permesso')),
          findsOneWidget);
      semantics.dispose();
      await close(tester);
    });
  });
}

UpdateAvailable _update(UpdatePackagePlatform platform) => UpdateAvailable(
      UpdateManifest(
        keyId: 'chiave',
        version: '0.8.0',
        releaseKind: UpdateReleaseKind.official,
        sourceCommit: 'unknown',
        issuedAt: '2026-12-22T10:00:00Z',
        packages: [
          UpdatePackage(
            platform: platform,
            fileName: 'AURA-0.8.0.apk',
            sizeBytes: 1000,
            sha256: 'ab' * 32,
          ),
        ],
      ),
      'https://github.com/naturewhisp/aura/releases/tag/v0.8.0',
      const {},
    );

final class _Settings implements SettingsRepository {
  final List<String> log;
  AppSettings? saved;
  Completer<void>? gate;

  _Settings(this.log);

  @override
  Future<AppSettings?> load() async => null;

  @override
  Future<void> save(AppSettings settings) async {
    log.add('save');
    await gate?.future;
    saved = settings;
  }
}

class _Notifier extends GameControllerNotifier {
  final _Settings settings;
  bool saved = false;

  /// Vero se l'apertura cambia davvero schermata.
  bool opens = false;

  /// Tiene in sospeso l'apertura di una partita.
  Completer<void>? gate;

  _Notifier(List<String> log, String version) : this._(_Settings(log), version);

  _Notifier._(this.settings, String version)
      : super(
          bridge: MockInferenceBridge(),
          settingsRepository: settings,
          installedVersion: version,
          initialState: GameState.initial(
            sessionId: 'test-menu-aggiornamenti',
            aiIdentityId: 'panopticon',
            targetObjectiveId: 'containment_grid_override',
          ),
        );

  @override
  bool get updateRestoreDone => true;

  @override
  bool get activeSessionExists => saved;

  Future<void> _open(String entry) async {
    settings.log.add(entry);
    await gate?.future;
    if (opens) switchScreen('terminal');
  }

  @override
  Future<bool> resumeGame() async {
    await _open('resumeGame');
    return true;
  }

  @override
  Future<void> startTutorial() => _open('startTutorial');
}

class _SilentAudio implements BootAudioService {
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
