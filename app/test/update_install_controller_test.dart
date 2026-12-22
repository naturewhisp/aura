import 'dart:async';

import 'package:aura_app/src/settings/app_settings.dart';
import 'package:aura_app/src/settings/settings_repository.dart';
import 'package:aura_app/src/state_management/application_shutdown_coordinator.dart';
import 'package:aura_app/src/state_management/desktop_shell_controller.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_app/src/updates/update_install_controller.dart';
import 'package:aura_app/src/updates/update_installer.dart';
import 'package:aura_core/aura_testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_update_installer.dart';

const _apk1 = 'AURA-0.8.0.apk';
const _apk2 = 'AURA-0.9.0.apk';

UpdateInstallStatus _phase(UpdateInstallPhase phase,
        {int bytes = 0, String? error, UpdateWait? waitsFor}) =>
    UpdateInstallStatus(
        phase: phase, bytes: bytes, error: error, waitsFor: waitsFor);

final _ready = _phase(UpdateInstallPhase.ready, bytes: 1000);
final _downloading = _phase(UpdateInstallPhase.downloading, bytes: 420);
final _readyButModel =
    _phase(UpdateInstallPhase.ready, bytes: 1000, waitsFor: UpdateWait.model);
final _installing = _phase(UpdateInstallPhase.installing, bytes: 1000);
final _confirm = _phase(UpdateInstallPhase.needsConfirmation, bytes: 1000);

UpdateInstallStatus _failed(String code) =>
    _phase(UpdateInstallPhase.failed, bytes: 1000, error: code);

UpdateAvailable _update(
  String version, {
  UpdatePackagePlatform platform = UpdatePackagePlatform.android,
}) =>
    UpdateAvailable(
      UpdateManifest(
        keyId: 'chiave',
        version: version,
        releaseKind: UpdateReleaseKind.official,
        sourceCommit: 'unknown',
        issuedAt: '2026-12-22T10:00:00Z',
        packages: [
          UpdatePackage(
            platform: platform,
            fileName: 'AURA-$version.apk',
            sizeBytes: 1000,
            sha256: 'ab' * 32,
          ),
        ],
      ),
      'https://github.com/naturewhisp/aura/releases/tag/v$version',
      const {},
    );

final class _Settings implements SettingsRepository {
  final List<String> log;
  AppSettings? saved;
  bool fails = false;
  Completer<void>? gate;

  _Settings(this.log);

  @override
  Future<AppSettings?> load() async => null;

  @override
  Future<void> save(AppSettings settings) async {
    log.add('save');
    await gate?.future;
    if (fails) throw const FormatException('pieno');
    saved = settings;
  }
}

/// Notifier reale, con il solo ripristino dell'avvio deciso dal test.
class _Notifier extends GameControllerNotifier {
  bool restored = true;
  bool unjudged = false;

  _Notifier({required super.settingsRepository, super.installedVersion})
      : super(
          bridge: MockInferenceBridge(),
          initialState: GameState.initial(
            sessionId: 'test-regia-aggiornamenti',
            aiIdentityId: 'panopticon',
            targetObjectiveId: 'containment_grid_override',
          ),
        );

  @override
  bool get updateRestoreDone => restored;

  @override
  bool get hasUnjudgedUpdate => unjudged;

  void publish(UpdateAvailable? update) {
    availableUpdate = update;
    notifyListeners();
  }
}

final class _Harness {
  final WidgetTester tester;
  final List<String> log = [];
  late final FakeUpdateInstaller installer = FakeUpdateInstaller(log);
  late final _Settings settings = _Settings(log);
  late final _Notifier notifier;
  late UpdateInstallController controller;
  final List<Timer> _timers = [];
  int notifications = 0;
  bool _closed = true;

  _Harness(this.tester, String version) {
    notifier =
        _Notifier(settingsRepository: settings, installedVersion: version);
  }

  /// Comandi all'installatore, senza i salvataggi.
  List<String> get commands => [
        for (final entry in log)
          if (entry != 'save') entry
      ];

  int get activeTimers => _timers.where((timer) => timer.isActive).length;

  /// Esegue [body] tenendo il conto dei timer periodici.
  Future<void> watchTimers(Future<void> Function() body) => runZoned(
        body,
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (self, parent, zone, period, callback) {
            final timer = parent.createPeriodicTimer(zone, period, callback);
            _timers.add(timer);
            return timer;
          },
        ),
      );

  int count(String entry) => log.where((e) => e == entry).length;

  Future<void> start({bool menuVisible = false}) async {
    controller =
        UpdateInstallController(notifier: notifier, installer: installer);
    controller.addListener(() => notifications++);
    _closed = false;
    if (menuVisible) controller.setMenuVisible(true);
    await tester.pump();
  }

  void close() {
    if (!_closed) controller.dispose();
    _closed = true;
  }

  /// Nuovo avvio dell'app: la regia riparte, le impostazioni restano.
  Future<void> relaunch() async {
    close();
    log.clear();
    await start();
  }

  Future<void> seconds(int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Future<void> native(String file, UpdateInstallStatus status) async {
    installer.statuses[file] = status;
    await seconds(1);
  }
}

/// Alla fine chiude la regia: nessun timer deve restare attivo.
void _test(
  String name,
  Future<void> Function(_Harness h) body, {
  String version = '0.7.0',
  bool enabled = true,
  String? available = '0.8.0',
}) {
  testWidgets(name, (tester) async {
    final h = _Harness(tester, version);
    h.notifier.updateAutoInstall = enabled;
    if (available != null) h.notifier.availableUpdate = _update(available);
    await h.watchTimers(() => body(h));
    h.close();
    expect(h.activeTimers, 0, reason: 'timer attivi dopo la chiusura');
    expect(h.installer.overlapped, isFalse, reason: 'comandi sovrapposti');
    h.notifier.dispose();
  });
}

/// Il vero coordinatore dello spegnimento sul notifier della regia. La
/// persistenza è già chiusa: nel test non c'è I/O su disco.
ApplicationShutdownCoordinator _coordinator(_Harness h) {
  final window = FakeDesktopWindowController();
  final persistence = WindowGeometryPersistenceCoordinator(
    repository:
        const WindowPreferencesRepository(storeDirectoryPath: 'non-usata'),
  )..dispose();
  return ApplicationShutdownCoordinator(
    notifier: h.notifier,
    shellController: DesktopShellController(
      windowController: window,
      persistenceCoordinator: persistence,
    ),
    persistenceCoordinator: persistence,
    windowController: window,
    onNativeExit: () {},
  );
}

void main() {
  group('chiusura dell\'app', () {
    _test('durante il conto, con uno spegnimento lento: non installa',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      final gate = Completer<void>();
      h.notifier.onDispose = () => gate.future;
      final coordinator = _coordinator(h);
      await h.start(menuVisible: true);
      await h.seconds(3);
      expect(h.controller.secondsLeft, isNotNull);

      final closing = coordinator.requestShutdown();
      expect(h.controller.secondsLeft, isNull);
      expect(identical(coordinator.requestShutdown(), closing), isTrue);
      await h.seconds(20);
      await h.controller.installNow();
      h.controller.setMenuVisible(false);
      h.controller.setMenuVisible(true);
      await h.seconds(20);
      expect(h.count('install $_apk1'), 0);
      expect(h.activeTimers, 0);

      gate.complete();
      await closing;
      await coordinator.requestShutdown();
    });

    _test('durante il salvataggio che precede l\'installazione: non installa',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      final gate = Completer<void>();
      h.notifier.onDispose = () => gate.future;
      final coordinator = _coordinator(h);
      h.settings.gate = Completer<void>();
      await h.start(menuVisible: true);
      await h.seconds(UpdateInstallController.countdown.inSeconds + 1);
      expect(h.count('save'), greaterThan(0));

      final closing = coordinator.requestShutdown();
      h.settings.gate!.complete();
      await h.seconds(3);
      expect(h.count('install $_apk1'), 0);

      gate.complete();
      await closing;
    });

    _test('chiesta dall\'installazione: invariata', (h) async {
      h.installer.statuses[_apk1] = _ready;
      h.notifier.onDispose = () async => h.close();
      final coordinator = _coordinator(h);
      var closed = false;
      h.installer.onInstall = () async {
        await coordinator.requestShutdown();
        closed = true;
      };
      await h.start(menuVisible: true);
      await h.seconds(UpdateInstallController.countdown.inSeconds + 1);

      expect(h.count('install $_apk1'), 1);
      expect(closed, isTrue);
      expect(h.notifier.updateSkippedVersion, isNull);
      expect(h.tester.takeException(), isNull);
    });
  });

  group('quando scaricare', () {
    _test('tiene solo il pacchetto nuovo, poi scarica', (h) async {
      await h.start();
      expect(h.commands, ['discard $_apk1', 'download $_apk1']);
      expect(h.installer.urls.single,
          updatePackageUri(_update('0.8.0').manifest, _package('0.8.0')));
      expect(h.controller.status, _downloading);
      await h.native(_apk1, _phase(UpdateInstallPhase.verifying, bytes: 1000));
      expect(h.controller.status.phase, UpdateInstallPhase.verifying);
      expect(h.count('download $_apk1'), 1);
    });

    _test('file già pronto: nessun download', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      expect(h.commands, ['discard $_apk1']);
      expect(h.controller.status, _ready);
    });

    _test('reagisce al notifier dopo l\'avvio', (h) async {
      await h.start();
      expect(h.count('download $_apk1'), 0);
      h.notifier.publish(_update('0.8.0'));
      await h.tester.pump();
      expect(h.count('download $_apk1'), 1);
    }, available: null);

    _test('installazione automatica spenta: nessun download', (h) async {
      await h.start();
      await h.seconds(20);
      expect(h.log.where((e) => e.startsWith('download')), isEmpty);
      expect(h.installer.statusCalls, 0);
    }, enabled: false);

    _test('controllo spento: nessun download', (h) async {
      h.notifier.updateCheckEnabled = false;
      await h.start();
      expect(h.log.where((e) => e.startsWith('download')), isEmpty);
    });

    _test('versione senza pacchetto per la piattaforma: nessun download',
        (h) async {
      h.notifier.availableUpdate =
          _update('0.8.0', platform: UpdatePackagePlatform.windowsInstaller);
      await h.start();
      expect(h.log.where((e) => e.startsWith('download')), isEmpty);
      expect(h.controller.canRetry, isFalse);
    });

    for (final version in ['0.8.0-rc.1', 'unknown']) {
      _test('versione $version: nessuna chiamata nativa', (h) async {
        await h.start();
        expect(h.controller.isAllowedOnThisVersion, isFalse);
        h.controller.setMenuVisible(true);
        await h.controller.refreshPermission();
        await h.controller.openPermissionSettings();
        await h.controller.installNow();
        await h.controller.setEnabled(false);
        await h.controller.setEnabled(true);
        h.notifier.publish(null);
        await h.seconds(20);
        expect(h.commands, isEmpty);
        expect(h.installer.statusCalls, 0);
        expect(h.controller.canInstall, isNull);
      }, version: version, available: '0.9.0');
    }

    _test('occupato: attesa e nuovo tentativo con calma, senza saltarla',
        (h) async {
      h.installer.errors['download'] = UpdateInstallError.busy;
      // Un fallimento rimasto da prima non deve sembrare nuovo.
      h.installer.statuses[_apk1] = _failed('noSpace');
      await h.start();
      expect(h.controller.status.phase, UpdateInstallPhase.waiting);
      await h.seconds(UpdateInstallController.busyRetry.inSeconds - 1);
      expect(h.count('download $_apk1'), 1);
      await h.seconds(1);
      expect(h.count('download $_apk1'), 2);
      expect(h.controller.status.phase, UpdateInstallPhase.waiting);

      h.installer.errors.clear();
      await h.seconds(UpdateInstallController.busyRetry.inSeconds);
      expect(h.count('download $_apk1'), 3);
      expect(h.controller.status, _downloading);
      expect(h.notifier.updateSkippedVersion, isNull);
      expect(h.controller.canRetry, isFalse);
    });

    _test('dice che cosa aspetta, e smette quando non è più vero', (h) async {
      const model = UpdateWait.model;
      h.installer.errors['download'] = UpdateInstallError.busy;
      h.installer.statuses[_apk1] =
          _phase(UpdateInstallPhase.idle, bytes: 420, waitsFor: model);
      await h.start();
      final waiting =
          _phase(UpdateInstallPhase.waiting, bytes: 420, waitsFor: model);
      expect(h.controller.status, waiting);
      await h.seconds(2);
      expect(h.controller.status, waiting);
      await h.native(_apk1, _phase(UpdateInstallPhase.idle, bytes: 420));
      expect(
          h.controller.status, _phase(UpdateInstallPhase.waiting, bytes: 420));

      h.installer
        ..errors.clear()
        ..afterDownload =
            _phase(UpdateInstallPhase.waiting, waitsFor: UpdateWait.wifi);
      await h.seconds(UpdateInstallController.busyRetry.inSeconds);
      expect(h.controller.status.waitsFor, UpdateWait.wifi);
    });

    _test('rifiutato fuori dal menu: non dice di aspettare un modello',
        (h) async {
      h.installer.errors['download'] = 'download';
      await h.start();
      expect(h.controller.status, _phase(UpdateInstallPhase.waiting));
    });

    _test('sostituito da un modello: riprende da solo', (h) async {
      await h.start();
      await h.native(_apk1, _phase(UpdateInstallPhase.idle, bytes: 420));
      expect(
          h.controller.status, _phase(UpdateInstallPhase.waiting, bytes: 420));
      await h.seconds(UpdateInstallController.busyRetry.inSeconds);
      expect(h.count('download $_apk1'), 2);
      expect(h.controller.status, _downloading);
    });

    _test('versione successiva con la precedente pronta', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(3);
      h.log.clear();
      h.notifier.publish(_update('0.9.0'));
      expect(h.controller.secondsLeft, isNull);
      await h.seconds(20);
      expect(h.commands, ['discard $_apk2', 'download $_apk2']);
    });

    _test('percentuale: byte sul pacchetto, sempre tra 0 e 100', (h) async {
      await h.start();
      for (final (bytes, percent) in [
        (-5, 0),
        (0, 0),
        (429, 42),
        (1000, 100),
        (5000, 100)
      ]) {
        await h.native(
            _apk1, _phase(UpdateInstallPhase.downloading, bytes: bytes));
        expect(h.controller.downloadPercent, percent, reason: '$bytes byte');
      }
    });

    _test('due letture dello stato fallite non fermano il download', (h) async {
      await h.start();
      for (var i = 0; i < 2; i++) {
        h.installer.errors['status'] = 'engine';
        await h.seconds(2);
        expect(h.controller.status, _downloading);
        // Una lettura riuscita azzera il conto.
        h.installer.errors.clear();
        await h.seconds(1);
      }
      expect(h.controller.canRetry, isFalse);

      h.installer.errors['status'] = 'engine';
      await h.seconds(3);
      expect(h.controller.status.phase, UpdateInstallPhase.failed);
      expect(h.controller.status.error, 'engine');
      expect(h.controller.canRetry, isTrue);
    });

    _test('stato illeggibile all\'avvio: rilegge prima di scaricare',
        (h) async {
      h.installer.statuses[_apk1] = _failed(UpdateInstallError.declined);
      h.installer.errors['status'] = 'engine';
      await h.start();
      expect(h.commands, ['discard $_apk1']);
      h.installer.errors.clear();
      await h.seconds(1);
      // Il rifiuto dell'utente non è andato perso.
      expect(h.commands, ['discard $_apk1']);
      expect(h.controller.canRetry, isTrue);
      expect(h.notifier.updateSkippedVersion, '0.8.0');
    });

    _test('la stessa versione trovata di nuovo non ricomincia', (h) async {
      await h.start();
      h.notifier.publish(_update('0.8.0'));
      await h.seconds(2);
      expect(h.commands, ['discard $_apk1', 'download $_apk1']);
    });
  });

  group('pulizia all\'avvio', () {
    _test(
        'nessun aggiornamento: elimina l\'APK, una volta e solo dopo '
        'il ripristino', (h) async {
      h.notifier.restored = false;
      await h.start();
      h.notifier.publish(null);
      await h.tester.pump();
      expect(h.commands, isEmpty);

      h.notifier.restored = true;
      h.notifier.publish(null);
      await h.tester.pump();
      h.notifier.publish(null);
      await h.tester.pump();
      expect(h.commands, ['discard -']);
    }, available: null);

    _test('spenta prima del ripristino, poi accesa: mai una pulizia totale',
        (h) async {
      h.notifier.restored = false;
      await h.start();
      await h.seconds(2);
      expect(h.commands, isEmpty);
      await h.controller.setEnabled(true);
      await h.seconds(2);
      expect(h.commands, isEmpty);

      h.notifier.publish(_update('0.8.0'));
      await h.tester.pump();
      h.notifier.restored = true;
      h.notifier.publish(_update('0.8.0'));
      await h.seconds(2);
      expect(h.commands, ['discard $_apk1', 'download $_apk1']);
    }, enabled: false, available: null);

    _test('spenta all\'avvio: ferma il download e pulisce, una volta',
        (h) async {
      await h.start();
      h.notifier.publish(_update('0.8.0'));
      await h.seconds(5);
      expect(h.commands, ['cancelDownload', 'discard -']);
    }, enabled: false);

    _test('aggiornamento conservato ma non giudicabile: non elimina',
        (h) async {
      h.notifier.unjudged = true;
      await h.start();
      await h.seconds(2);
      expect(h.commands, isEmpty);
    }, available: null);
  });

  group('conto alla rovescia', () {
    _test('da 10 a zero, poi salva e installa', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      expect(h.controller.secondsLeft, isNull);
      h.controller.setMenuVisible(true);
      await h.tester.pump();
      expect(h.controller.secondsLeft, 10);
      await h.seconds(9);
      expect(h.controller.secondsLeft, 1);
      expect(h.count('install $_apk1'), 0);
      h.log.clear();
      await h.seconds(1);
      expect(h.log, ['save', 'install $_apk1']);
      expect(h.controller.secondsLeft, isNull);
      expect(h.controller.status, _installing);
    });

    _test('uscita a 3 secondi dalla fine: riparte da 10', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(7);
      expect(h.controller.secondsLeft, 3);
      h.controller.setMenuVisible(false);
      expect(h.controller.secondsLeft, isNull);
      await h.seconds(20);
      expect(h.count('install $_apk1'), 0);

      h.controller.setMenuVisible(true);
      await h.tester.pump();
      expect(h.controller.secondsLeft, 10);
      await h.seconds(9);
      expect(h.count('install $_apk1'), 0);
      await h.seconds(1);
      expect(h.count('install $_apk1'), 1);
    });

    _test('uscita dal menu: conto fermo subito, avviso dopo', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      expect(h.controller.secondsLeft, 10);
      final before = h.notifications;
      h.controller.setMenuVisible(false);
      expect(h.controller.secondsLeft, isNull);
      // Lo chiama anche una schermata che si sta chiudendo.
      expect(h.notifications, before);
      await h.tester.pump();
      expect(h.notifications, before + 1);
    });

    _test('pronto senza menu: nessun timer', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      final calls = h.installer.statusCalls;
      expect(h.activeTimers, 0);
      await h.seconds(30);
      expect(h.installer.statusCalls, calls);
    });

    _test('un solo timer durante trasferimento, conto e installazione',
        (h) async {
      await h.start();
      expect(h.activeTimers, 1);
      h.controller.setMenuVisible(true);
      await h.native(_apk1, _ready);
      expect(h.controller.secondsLeft, 10);
      expect(h.activeTimers, 1);
      await h.seconds(11);
      expect(h.controller.status, _installing);
      expect(h.activeTimers, 1);
      await h.native(_apk1, _failed(UpdateInstallError.declined));
      expect(h.activeTimers, 0);
    });

    _test('non parte durante l\'installazione né due volte', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      h.controller.setMenuVisible(true);
      await h.seconds(10);
      h.controller
        ..setMenuVisible(false)
        ..setMenuVisible(true);
      for (var i = 0; i < 15; i++) {
        await h.seconds(1);
        expect(h.controller.secondsLeft, isNull);
      }
      expect(h.count('install $_apk1'), 1);
    });

    _test('aspetta il salvataggio; se intanto si esce, non installa',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      h.settings.gate = Completer<void>();
      await h.seconds(12);
      expect(h.count('save'), 1);
      expect(h.count('install $_apk1'), 0);

      h.controller.setMenuVisible(false);
      h.settings.gate!.complete();
      await h.seconds(1);
      expect(h.count('install $_apk1'), 0);
      expect(h.controller.status, _ready);

      h.controller.setMenuVisible(true);
      await h.tester.pump();
      expect(h.controller.secondsLeft, 10);
    });

    /// Porta la regia al salvataggio che precede l'installazione.
    Future<Completer<void>> untilSaving(_Harness h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      final gate = h.settings.gate = Completer<void>();
      await h.seconds(11);
      expect(h.count('save'), 1);
      expect(h.controller.status.phase, UpdateInstallPhase.installing);
      h.settings.gate = null;
      return gate;
    }

    _test('spenta durante il salvataggio: non installa', (h) async {
      final gate = await untilSaving(h);
      await h.controller.setEnabled(false);
      gate.complete();
      await h.seconds(20);
      expect(h.count('install $_apk1'), 0);
      expect(h.controller.status, UpdateInstallStatus.idle);
      expect(h.commands, ['discard $_apk1', 'cancelDownload', 'discard -']);
    });

    _test('versione nuova durante il salvataggio: scarica quella', (h) async {
      final gate = await untilSaving(h);
      h.notifier.publish(_update('0.9.0'));
      gate.complete();
      await h.seconds(20);
      expect(h.controller.status, _downloading);
      expect(
          h.commands, ['discard $_apk1', 'discard $_apk2', 'download $_apk2']);
    });

    _test('rimandata durante il salvataggio: resta pronta', (h) async {
      final gate = await untilSaving(h);
      h.controller.postpone();
      gate.complete();
      await h.seconds(20);
      expect(h.count('install $_apk1'), 0);
      expect(h.controller.status, _ready);
      expect(h.controller.secondsLeft, isNull);
      await h.controller.installNow();
      await h.tester.pump();
      expect(h.count('install $_apk1'), 1);
    });

    _test('salvataggio fallito: non installa da sola, ma a richiesta sì',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      h.settings.fails = true;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(30);
      expect(h.count('save'), 1);
      expect(h.count('install $_apk1'), 0);
      expect(h.controller.status, _ready);
      expect(h.controller.secondsLeft, isNull);

      await h.controller.installNow();
      await h.tester.pump();
      expect(h.count('install $_apk1'), 1);
    });

    _test('rimandato fino al prossimo avvio', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(2);
      h.controller.postpone();
      expect(h.controller.secondsLeft, isNull);
      h.controller
        ..setMenuVisible(false)
        ..setMenuVisible(true);
      await h.seconds(20);
      expect(h.controller.secondsLeft, isNull);
      expect(h.controller.status, _ready);
      expect(h.count('install $_apk1'), 0);

      await h.relaunch();
      h.controller.setMenuVisible(true);
      await h.tester.pump();
      expect(h.controller.secondsLeft, 10);
    });

    _test('rimandato: [INSTALLA ORA] installa subito', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(1);
      h.controller.postpone();
      await h.controller.installNow();
      await h.tester.pump();
      expect(h.count('install $_apk1'), 1);
    });
  });

  group('modello in corso', () {
    /// Il modello è in corso già quando il menu diventa visibile.
    Future<void> showWithModel(_Harness h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      // Avviato dalle impostazioni, dopo che la regia ha trovato il file.
      h.installer.statuses[_apk1] = _readyButModel;
      h.controller.setMenuVisible(true);
      await h.tester.pump();
    }

    _test('il conto non parte; quando finisce parte da 10', (h) async {
      await showWithModel(h);
      expect(h.controller.secondsLeft, isNull);
      expect(h.controller.status, _readyButModel);
      await h.seconds(60);
      expect(h.log, ['discard $_apk1']);

      await h.native(_apk1, _ready);
      expect(h.controller.status, _ready);
      expect(h.controller.secondsLeft, 10);
      await h.seconds(9);
      expect(h.count('install $_apk1'), 0);
      await h.seconds(1);
      expect(h.count('install $_apk1'), 1);
      expect(h.controller.canRetry, isFalse);
    });

    _test('partito durante il conto: lo ferma e poi riparte da 10', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      await h.seconds(6);
      expect(h.controller.secondsLeft, 4);
      await h.native(_apk1, _readyButModel);
      expect(h.controller.secondsLeft, isNull);
      expect(h.controller.status, _readyButModel);
      await h.seconds(20);
      expect(h.count('install $_apk1'), 0);
      await h.native(_apk1, _ready);
      expect(h.controller.secondsLeft, 10);
    });

    _test('partito all\'ultimo secondo: niente installazione', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      await h.seconds(9);
      await h.native(_apk1, _readyButModel);
      await h.seconds(5);
      expect(h.log, ['discard $_apk1']);
      expect(h.controller.status, _readyButModel);
    });

    _test('fuori dal menu nessun timer, al ritorno si ricontrolla', (h) async {
      await showWithModel(h);
      expect(h.activeTimers, 1);
      h.controller.setMenuVisible(false);
      await h.tester.pump();
      expect(h.activeTimers, 0);
      h.installer.statuses[_apk1] = _ready;
      h.controller.setMenuVisible(true);
      await h.tester.pump();
      expect(h.controller.secondsLeft, 10);
    });

    _test('[INSTALLA ORA]: aspetta, poi il conto e non subito', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      h.controller.postpone();
      await h.tester.pump();
      expect(h.controller.isPostponed, isTrue);
      h.installer.statuses[_apk1] = _readyButModel;
      await h.controller.installNow();
      await h.tester.pump();
      expect(h.controller.isPostponed, isFalse);
      expect(h.controller.status, _readyButModel);
      await h.seconds(20);
      expect(h.count('install $_apk1'), 0);

      await h.native(_apk1, _ready);
      expect(h.count('install $_apk1'), 0);
      expect(h.controller.secondsLeft, 10);
      await h.seconds(10);
      expect(h.count('install $_apk1'), 1);
    });

    _test('rimandato durante l\'attesa: resta rimandato', (h) async {
      await showWithModel(h);
      final before = h.notifications;
      h.controller.postpone();
      await h.tester.pump();
      expect(h.notifications, before + 1);
      expect(h.activeTimers, 0);
      h.installer.statuses[_apk1] = _ready;
      await h.seconds(20);
      expect(h.controller.secondsLeft, isNull);
      expect(h.count('install $_apk1'), 0);
    });

    for (final byUser in [false, true]) {
      _test(
          'install risponde occupato (${byUser ? 'a richiesta' : 'da sola'}): '
          'resta pronta e riprova, senza saltarla', (h) async {
        h.installer.statuses[_apk1] = _ready;
        h.installer.errors['install'] = UpdateInstallError.busy;
        await h.start(menuVisible: true);
        if (byUser) {
          await h.controller.installNow();
          await h.tester.pump();
        } else {
          await h.seconds(10);
        }
        expect(h.count('install $_apk1'), 1);
        expect(h.controller.isInstalling, isFalse);
        expect(h.controller.canRetry, isFalse);
        expect(h.controller.status, _ready);
        expect(h.controller.secondsLeft, 10);
        expect(h.notifier.updateSkippedVersion, isNull);

        h.installer.errors.clear();
        await h.seconds(10);
        expect(h.count('install $_apk1'), 2);
        expect(h.controller.status, _installing);
      });
    }

    _test('occupato mentre Android aspettava la conferma: resta da confermare',
        (h) async {
      h.installer.statuses[_apk1] = _confirm;
      h.installer.errors['install'] = UpdateInstallError.busy;
      await h.start(menuVisible: true);
      await h.controller.installNow();
      await h.seconds(3);
      expect(h.count('install $_apk1'), 1);
      expect(h.controller.status, _confirm);
      expect(h.controller.canRetry, isFalse);
      expect(h.notifier.updateSkippedVersion, isNull);
    });

    _test('stato illeggibile durante il conto: non installa alla cieca',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      await h.seconds(9);
      h.installer.errors['status'] = 'engine';
      await h.seconds(2);
      expect(h.count('install $_apk1'), 0);
      h.installer.errors.clear();
      await h.seconds(1);
      expect(h.count('install $_apk1'), 1);
    });

    _test('stato illeggibile e poi fuori dal menu: nessun timer', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      h.installer.errors['status'] = 'engine';
      await h.seconds(1);
      h.controller.setMenuVisible(false);
      await h.seconds(2);
      expect(h.activeTimers, 0);
    });

    _test('file sparito prima dell\'installazione: lo riscarica', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      await h.native(_apk1, UpdateInstallStatus.idle);
      expect(h.commands, ['discard $_apk1', 'download $_apk1']);
      expect(h.controller.secondsLeft, isNull);
    });
  });

  group('esiti', () {
    Future<void> installAndFail(_Harness h, String code) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(10);
      expect(h.count('install $_apk1'), 1);
      await h.native(_apk1, _failed(code));
    }

    for (final code in [UpdateInstallError.declined, 'installFailed']) {
      _test('installazione $code: versione saltata, nessun nuovo tentativo',
          (h) async {
        await installAndFail(h, code);
        expect(h.controller.status, _failed(code));
        expect(h.controller.canRetry, isTrue);
        expect(h.settings.saved!.updateSkippedVersion, '0.8.0');
        final calls = h.installer.statusCalls;
        await h.seconds(30);
        expect(h.count('install $_apk1'), 1);
        expect(h.count('download $_apk1'), 0);
        expect(h.installer.statusCalls, calls);

        await h.relaunch();
        h.controller.setMenuVisible(true);
        await h.seconds(30);
        expect(h.commands, ['discard $_apk1']);
        expect(h.controller.canRetry, isTrue);
      });
    }

    _test('dopo un rifiuto la versione successiva riparte', (h) async {
      await installAndFail(h, UpdateInstallError.declined);
      h.log.clear();
      h.notifier.publish(_update('0.9.0'));
      await h.tester.pump();
      expect(h.commands, ['discard $_apk2', 'download $_apk2']);
      expect(h.controller.canRetry, isFalse);
      expect(h.controller.status, _downloading);
    });

    _test('riprova dopo un rifiuto; un nuovo rifiuto la salta di nuovo',
        (h) async {
      await installAndFail(h, UpdateInstallError.declined);
      h.log.clear();
      // `download` cancella il fallimento: il file è ancora lì.
      h.installer.afterDownload = _ready;
      await h.controller.installNow();
      await h.tester.pump();
      expect(h.commands, ['download $_apk1', 'install $_apk1']);
      expect(h.controller.canRetry, isFalse);
      expect(h.controller.secondsLeft, isNull);

      await h.native(_apk1, _failed(UpdateInstallError.declined));
      expect(h.controller.canRetry, isTrue);
      expect(h.notifier.updateSkippedVersion, '0.8.0');
      await h.seconds(20);
      expect(h.count('install $_apk1'), 1);
    });

    _test('versione saltata in un avvio precedente: riprova la scarica',
        (h) async {
      h.notifier.updateSkippedVersion = '0.8.0';
      await h.start();
      h.controller.setMenuVisible(true);
      expect(h.commands, ['discard $_apk1']);
      expect(h.controller.canRetry, isTrue);

      await h.controller.installNow();
      await h.seconds(2);
      expect(h.count('download $_apk1'), 1);
      expect(h.count('install $_apk1'), 0);
      await h.native(_apk1, _ready);
      expect(h.count('install $_apk1'), 1);
      expect(h.controller.secondsLeft, isNull);
    });

    _test('riprova con uscita dal menu: al ritorno il conto, non subito',
        (h) async {
      h.notifier.updateSkippedVersion = '0.8.0';
      await h.start();
      h.controller.setMenuVisible(true);
      await h.controller.installNow();
      await h.seconds(1);
      h.controller.setMenuVisible(false);
      await h.native(_apk1, _ready);
      await h.seconds(5);
      expect(h.count('install $_apk1'), 0);
      h.controller.setMenuVisible(true);
      await h.tester.pump();
      expect(h.count('install $_apk1'), 0);
      expect(h.controller.secondsLeft, 10);
    });

    _test('download fallito: nulla di salvato, si riprova al prossimo avvio',
        (h) async {
      await h.start();
      await h.native(_apk1, _failed('noSpace'));
      expect(h.controller.status, _failed('noSpace'));
      expect(h.controller.canRetry, isTrue);
      expect(h.notifier.updateSkippedVersion, isNull);
      expect(h.count('save'), 0);
      await h.seconds(60);
      expect(h.count('download $_apk1'), 1);

      await h.relaunch();
      expect(h.commands, ['discard $_apk1', 'download $_apk1']);
      expect(h.controller.status, _downloading);
    });

    _test('spazio insufficiente: dice quanto, riprova solo al prossimo avvio',
        (h) async {
      h.installer.errors['download'] = UpdateInstallError.noSpace;
      h.installer.statuses[_apk1] = const UpdateInstallStatus(
          phase: UpdateInstallPhase.idle, missingBytes: 320);
      await h.start(menuVisible: true);
      await h.seconds(60);
      expect(h.count('download $_apk1'), 1);
      expect(h.controller.status.error, UpdateInstallError.noSpace);
      expect(h.controller.status.missingBytes, 320);
      expect(h.controller.canRetry, isTrue);
      expect(h.notifier.updateSkippedVersion, isNull);

      await h.relaunch();
      expect(h.count('download $_apk1'), 1);
    });

    _test(
        'bloccato mentre si segue il download: versione saltata, non si '
        'riscarica da sola, a richiesta sì', (h) async {
      await h.start();
      await h.native(_apk1, _failed(UpdateInstallError.blocked));
      expect(h.controller.status, _failed(UpdateInstallError.blocked));
      expect(h.controller.canRetry, isTrue);
      expect(h.settings.saved!.updateSkippedVersion, '0.8.0');
      await h.seconds(60);
      expect(h.count('download $_apk1'), 1);

      await h.relaunch();
      await h.seconds(60);
      expect(h.count('download $_apk1'), 0);

      h.controller.setMenuVisible(true);
      await h.tester.pump();
      await h.controller.installNow();
      await h.tester.pump();
      expect(h.count('download $_apk1'), 1);
      expect(h.controller.status, _downloading);
    });

    _test('spazio finito a metà download: dice quanto', (h) async {
      await h.start();
      const failed = UpdateInstallStatus(
          phase: UpdateInstallPhase.failed,
          error: UpdateInstallError.noSpace,
          missingBytes: 320);
      await h.native(_apk1, failed);
      expect(h.controller.status, failed);
      expect(h.controller.canRetry, isTrue);
    });

    _test('download rifiutato dal sistema: come un download fallito',
        (h) async {
      h.installer.errors['download'] = 'download';
      await h.start(menuVisible: true);
      await h.seconds(30);
      expect(h.count('download $_apk1'), 1);
      expect(h.controller.status.phase, UpdateInstallPhase.failed);
      expect(h.controller.status.error, 'download');
      expect(h.controller.canRetry, isTrue);
      expect(h.notifier.updateSkippedVersion, isNull);
    });

    _test('download rifiutato fuori dal menu: aspetta il turno e riprova',
        (h) async {
      // Android non accetta lavori con l'app in secondo piano.
      h.installer.errors['download'] = 'download';
      await h.start();
      expect(h.controller.status.phase, UpdateInstallPhase.waiting);
      await h.seconds(UpdateInstallController.busyRetry.inSeconds);
      expect(h.count('download $_apk1'), 2);
      expect(h.controller.canRetry, isFalse);

      h.installer.errors.clear();
      h.controller.setMenuVisible(true);
      await h.seconds(UpdateInstallController.busyRetry.inSeconds);
      expect(h.count('download $_apk1'), 3);
      expect(h.controller.status, _downloading);
    });

    _test('installazione con file alterato: elimina e non riprova', (h) async {
      await installAndFail(h, UpdateInstallError.modelCorrupt);
      expect(h.commands.last, 'discard -');
      expect(h.notifier.updateSkippedVersion, isNull);
      expect(h.controller.canRetry, isTrue);
      h.log.clear();
      await h.seconds(30);
      expect(h.log, isEmpty);

      await h.controller.installNow();
      await h.tester.pump();
      expect(h.commands, ['download $_apk1']);
    });

    _test('file alterato che non si elimina: niente nuovo download', (h) async {
      h.installer.errors['discard'] = 'engine';
      await installAndFail(h, UpdateInstallError.modelCorrupt);
      h.log.clear();
      await h.seconds(5);
      expect(h.log, isEmpty);

      await h.controller.installNow();
      await h.tester.pump();
      expect(h.commands, ['discard -']);
      expect(h.controller.canRetry, isTrue);

      h.installer.errors.clear();
      await h.controller.installNow();
      await h.tester.pump();
      expect(h.commands, ['discard -', 'discard -', 'download $_apk1']);
    });

    _test('download alterato: elimina e non riprova', (h) async {
      await h.start();
      await h.native(_apk1, _failed(UpdateInstallError.modelCorrupt));
      await h.seconds(30);
      expect(h.commands, ['discard $_apk1', 'download $_apk1', 'discard -']);
    });

    _test('install rifiutato dal canale: vale come installazione fallita',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      h.installer.errors['install'] = UpdateInstallError.unavailable;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(30);
      expect(h.count('install $_apk1'), 1);
      expect(h.controller.status.error, UpdateInstallError.unavailable);
      expect(h.notifier.updateSkippedVersion, '0.8.0');
    });

    _test('file pronto bloccato durante il conto: nessun secondo download',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      await h.native(_apk1, _failed(UpdateInstallError.blocked));
      await h.seconds(30);
      expect(h.commands, ['discard $_apk1']);
      expect(h.controller.status.error, UpdateInstallError.blocked);
      expect(h.settings.saved!.updateSkippedVersion, '0.8.0');
    });

    _test('installazione non riuscita: al riavvio non riprova da sola',
        (h) async {
      h.installer.statuses[_apk1] = _failed(UpdateInstallError.notInstalled);
      await h.start(menuVisible: true);
      await h.seconds(30);
      expect(h.commands, ['discard $_apk1']);
      expect(h.controller.status.error, UpdateInstallError.notInstalled);
      expect(h.controller.canRetry, isTrue);
      expect(h.settings.saved!.updateSkippedVersion, '0.8.0');
    });

    _test('installazione non riuscita: installNow riprova', (h) async {
      h.installer.statuses[_apk1] = _failed(UpdateInstallError.notInstalled);
      await h.start(menuVisible: true);
      h.installer.afterDownload = _ready;
      await h.controller.installNow();
      await h.seconds(2);
      expect(
          h.commands, ['discard $_apk1', 'download $_apk1', 'install $_apk1']);
      expect(h.controller.status, _installing);
    });

    _test('rifiuto arrivato mentre la regia non c\'era: vale lo stesso',
        (h) async {
      h.installer.statuses[_apk1] = _failed(UpdateInstallError.declined);
      await h.start();
      await h.seconds(5);
      expect(h.commands, ['discard $_apk1']);
      expect(h.notifier.updateSkippedVersion, '0.8.0');
      expect(h.controller.canRetry, isTrue);
    });
  });

  group('conferma di Android', () {
    _test('mai un altro install da sola; a richiesta sì', (h) async {
      h.installer
        ..statuses[_apk1] = _ready
        ..afterInstall = _confirm;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(11);
      expect(h.controller.status, _confirm);
      h.controller.setMenuVisible(false);
      await h.seconds(5);
      h.controller.setMenuVisible(true);
      await h.seconds(30);
      expect(h.controller.secondsLeft, isNull);
      expect(h.count('install $_apk1'), 1);

      await h.controller.installNow();
      await h.tester.pump();
      expect(h.count('install $_apk1'), 2);
    });

    _test('a richiesta, ma solo con il menu in vista', (h) async {
      h.installer.statuses[_apk1] = _confirm;
      await h.start();
      await h.controller.installNow();
      await h.seconds(5);
      expect(h.count('install $_apk1'), 0);
      expect(h.controller.status, _confirm);
      h.controller.setMenuVisible(true);
      await h.controller.installNow();
      await h.tester.pump();
      expect(h.count('install $_apk1'), 1);
    });

    _test('conferma già aperta quando la regia riparte: non la ripete',
        (h) async {
      h.installer.statuses[_apk1] = _confirm;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(20);
      expect(h.commands, ['discard $_apk1']);
      expect(h.controller.status, _confirm);
    });

    _test('rifiuto arrivato con l\'opzione spenta: non richiede da capo',
        (h) async {
      h.installer
        ..statuses[_apk1] = _ready
        ..afterInstall = _confirm;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(11);
      await h.controller.setEnabled(false);
      await h.native(_apk1, _failed(UpdateInstallError.declined));
      await h.controller.setEnabled(true);
      await h.seconds(20);
      expect(h.count('install $_apk1'), 1);
      expect(h.controller.canRetry, isTrue);
    });

    _test('stato illeggibile durante l\'installazione: versione non saltata',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      await h.seconds(10);
      expect(h.controller.isInstalling, isTrue);
      h.installer.errors['status'] = 'engine';
      await h.seconds(3);
      expect(h.controller.canRetry, isTrue);
      expect(h.controller.isInstalling, isFalse);
      // L'utente non ha rifiutato nulla: il prossimo avvio può riprovare.
      expect(h.notifier.updateSkippedVersion, isNull);
    });

    for (final (name, change) in <(String, void Function(_Harness))>[
      ('opzione spenta', (h) => h.controller.setEnabled(false)),
      ('versione nuova', (h) => h.notifier.publish(_update('0.9.0'))),
    ]) {
      _test('$name durante l\'installazione: resta in corso fino all\'esito',
          (h) async {
        h.installer.statuses[_apk1] = _ready;
        await h.start(menuVisible: true);
        await h.seconds(10);
        final before = h.commands.length;
        change(h);
        await h.seconds(3);
        expect(h.controller.isInstalling, isTrue);
        // Il file serve ancora ad Android.
        expect(h.commands.length, before);
        await h.native(_apk1, _failed('installFailed'));
        expect(h.controller.isInstalling, isFalse);
        await h.seconds(1);
        expect(h.commands.length, greaterThan(before));
      });
    }

    _test('spenta e riaccesa durante l\'installazione: la riprende', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      await h.seconds(10);
      await h.controller.setEnabled(false);
      await h.seconds(1);
      await h.controller.setEnabled(true);
      await h.seconds(1);
      expect(h.controller.status, _installing);
      expect(h.controller.isInstalling, isTrue);
    });

    _test('in attesa della conferma non è in corso', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      await h.seconds(10);
      await h.native(
          _apk1, _phase(UpdateInstallPhase.needsConfirmation, bytes: 1000));
      expect(h.controller.isInstalling, isFalse);
    });

    for (final (name, outcome) in [
      ('fallita', _failed('installFailed')),
      (
        'in attesa della conferma',
        _phase(UpdateInstallPhase.needsConfirmation, bytes: 1000)
      ),
    ]) {
      _test('ritentata, poi opzione spenta e riaccesa: $name, si sblocca',
          (h) async {
        h.notifier.updateSkippedVersion = '0.8.0';
        await h.start(menuVisible: true);
        h.installer.afterDownload = _ready;
        await h.controller.installNow();
        await h.seconds(1);
        expect(h.controller.isInstalling, isTrue);
        await h.controller.setEnabled(false);
        await h.controller.setEnabled(true);
        // Finché risulta in corso lo stato si rilegge ogni secondo.
        for (var i = 0; i < 5; i++) {
          final before = h.installer.statusCalls;
          await h.seconds(1);
          expect(h.controller.isInstalling, isTrue);
          expect(h.installer.statusCalls, greaterThan(before));
        }
        await h.native(_apk1, outcome);
        await h.seconds(1);
        expect(h.controller.isInstalling, isFalse);
        expect(h.controller.canRetry, isTrue);
        // Resta una versione rifiutata: da sola non riparte.
        await h.seconds(20);
        expect(h.count('install $_apk1'), 1);
        await h.controller.installNow();
        await h.seconds(2);
        expect(h.count('install $_apk1'), 2);
      });
    }

    _test('richiesta fatta con il menu non in vista: non vale mai', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start(menuVisible: true);
      h.controller.setMenuVisible(false);
      await h.controller.installNow();
      await h.seconds(1);
      h.controller.setMenuVisible(true);
      await h.seconds(1);
      expect(h.commands, isNot(contains('install $_apk1')));
      expect(h.controller.secondsLeft, isNotNull);
    });

    _test('installazione svanita senza esito: resta solo il pulsante',
        (h) async {
      h.installer
        ..statuses[_apk1] = _ready
        ..afterInstall = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(40);
      expect(h.count('install $_apk1'), 1);
      expect(h.controller.status, _ready);
      expect(h.controller.secondsLeft, isNull);
    });
  });

  group('spegnere e riaccendere', () {
    _test('controllo spento a metà download', (h) async {
      await h.start();
      h.log.clear();
      await h.notifier.toggleUpdateCheck(false);
      await h.tester.pump();
      expect(h.commands, ['cancelDownload', 'discard -']);
      expect(h.controller.status, UpdateInstallStatus.idle);
      final calls = h.installer.statusCalls;
      await h.seconds(20);
      expect(h.installer.statusCalls, calls);
      expect(h.commands, ['cancelDownload', 'discard -']);
    });

    _test('installazione spenta a metà conto', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(4);
      h.log.clear();
      await h.controller.setEnabled(false);
      expect(h.controller.secondsLeft, isNull);
      expect(h.settings.saved!.updateAutoInstall, isFalse);
      await h.seconds(20);
      expect(h.commands, ['cancelDownload', 'discard -']);
    });

    _test('spento e riacceso: un vecchio fallimento nativo non conta',
        (h) async {
      await h.start();
      await h.controller.setEnabled(false);
      await h.tester.pump();
      h.installer.statuses[_apk1] = _failed('download');
      h.log.clear();
      await h.controller.setEnabled(true);
      await h.tester.pump();
      expect(h.commands, ['discard $_apk1', 'download $_apk1']);
      expect(h.controller.status, _downloading);
      expect(h.controller.canRetry, isFalse);
    });

    _test('discard lento: comandi in fila, vince l\'ultima scelta (acceso)',
        (h) async {
      await h.start();
      h.log.clear();
      final gate = h.installer.gates['discard'] = Completer<void>();
      // Le impostazioni non aspettano la pulizia.
      await h.controller.setEnabled(false);
      await h.controller.setEnabled(true);
      await h.controller.setEnabled(false);
      await h.controller.setEnabled(true);
      await h.seconds(5);
      expect(h.commands, ['cancelDownload', 'discard -']);
      h.installer.statuses.remove(_apk1);
      gate.complete();
      await h.tester.pump();
      expect(h.commands, [
        'cancelDownload',
        'discard -',
        'discard $_apk1',
        'download $_apk1',
      ]);
    });

    _test('download lento: comandi in fila, vince l\'ultima scelta (spento)',
        (h) async {
      final gate = h.installer.gates['download'] = Completer<void>();
      await h.start();
      await h.controller.setEnabled(false);
      await h.controller.setEnabled(true);
      await h.controller.setEnabled(false);
      await h.tester.pump();
      expect(h.commands, ['discard $_apk1', 'download $_apk1']);
      gate.complete();
      await h.seconds(3);
      expect(h.commands, [
        'discard $_apk1',
        'download $_apk1',
        'cancelDownload',
        'discard -',
      ]);
    });

    _test('fallimento letto quando l\'opzione è ormai spenta: ignorato',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(10);
      final gate = h.installer.gates['status'] = Completer<void>();
      h.installer.statuses[_apk1] = _failed('installFailed');
      await h.seconds(1);
      await h.controller.setEnabled(false);
      gate.complete();
      await h.seconds(2);
      expect(h.notifier.updateSkippedVersion, isNull);
      expect(h.controller.status, UpdateInstallStatus.idle);
      expect(h.commands.last, 'discard -');
    });

    _test('stato della versione vecchia letto dopo la nuova: ignorato',
        (h) async {
      h.installer.statuses[_apk1] = _ready;
      final gate = h.installer.gates['status'] = Completer<void>();
      await h.start();
      h.controller.setMenuVisible(true);
      h.notifier.publish(_update('0.9.0'));
      gate.complete();
      await h.seconds(1);
      expect(h.controller.secondsLeft, isNull);
      expect(h.controller.status, _downloading);
      expect(
          h.commands, ['discard $_apk1', 'discard $_apk2', 'download $_apk2']);
    });

    _test('setEnabled(true) salva e non apre la pagina di Android', (h) async {
      await h.start();
      await h.controller.setEnabled(true);
      expect(h.settings.saved!.updateAutoInstall, isTrue);
      await h.tester.pump();
      expect(h.count('requestPermission'), 0);
      expect(h.count('download $_apk1'), 1);
    }, enabled: false);
  });

  group('permesso', () {
    _test('la pagina si apre solo a impostazioni salvate', (h) async {
      await h.start();
      h.settings.gate = Completer<void>();
      final opened = h.controller.openPermissionSettings();
      await h.tester.pump();
      expect(h.log.last, 'save');
      expect(h.count('requestPermission'), 0);
      h.settings.gate!.complete();
      await opened;
      expect(h.count('requestPermission'), 1);
    });

    _test('riletto a richiesta; un errore non cambia il valore', (h) async {
      await h.start();
      expect(h.controller.canInstall, isNull);
      h.installer.errors['canInstall'] = 'engine';
      await h.controller.refreshPermission();
      expect(h.controller.canInstall, isNull);
      h.installer.errors.clear();
      h.installer.permission = false;
      await h.controller.refreshPermission();
      expect(h.controller.canInstall, isFalse);
      h.installer.permission = true;
      final before = h.notifications;
      await h.controller.refreshPermission();
      expect(h.controller.canInstall, isTrue);
      expect(h.notifications, before + 1);
    });
  });

  group('robustezza', () {
    _test('chiuso durante un download: nessun timer né notifica', (h) async {
      await h.start();
      final gate = h.installer.gates['status'] = Completer<void>();
      await h.seconds(1);
      h.close();
      final before = h.notifications;
      final log = [...h.log];
      h.installer.statuses[_apk1] = _failed('noSpace');
      gate.complete();
      await h.seconds(20);
      h.notifier.publish(null);
      await h.tester.pump();
      expect(h.notifications, before);
      expect(h.log, log);
    });

    _test('chiuso durante l\'installazione: esito tardivo ignorato', (h) async {
      h.installer.statuses[_apk1] = _ready;
      await h.start();
      h.controller.setMenuVisible(true);
      await h.seconds(10);
      final gate = h.installer.gates['status'] = Completer<void>();
      h.installer.statuses[_apk1] = _failed('installFailed');
      await h.seconds(1);
      h.close();
      h.log.clear();
      gate.complete();
      await h.seconds(1);
      expect(h.log, isEmpty);
      expect(h.notifier.updateSkippedVersion, isNull);
    });

    _test('chiuso mentre si legge il permesso: nessun errore', (h) async {
      await h.start();
      final read = h.controller.refreshPermission();
      final page = h.controller.openPermissionSettings();
      h.close();
      await Future.wait([read, page]);
      expect(h.count('requestPermission'), 0);
    });

    for (final code in [UpdateInstallError.unavailable, 'crash']) {
      _test('ogni comando fallisce ($code): nessuna eccezione', (h) async {
        for (final name in [
          'status',
          'canInstall',
          'requestPermission',
          'download',
          'cancelDownload',
          'install',
          'discard',
        ]) {
          h.installer.errors[name] = code;
        }
        await h.start();
        h.controller.setMenuVisible(true);
        await h.controller.refreshPermission();
        await h.controller.openPermissionSettings();
        await h.controller.installNow();
        await h.seconds(5);
        expect(h.controller.status.phase, UpdateInstallPhase.failed);
        expect(h.controller.canRetry, isTrue);
        await h.controller.setEnabled(false);
        await h.seconds(3);
        expect(h.tester.takeException(), isNull);
      });
    }
  });
}

UpdatePackage _package(String version) =>
    _update(version).manifest.packageFor(UpdatePackagePlatform.android)!;
