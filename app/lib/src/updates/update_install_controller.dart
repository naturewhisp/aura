import 'dart:async';

import 'package:aura_core/aura_core.dart';
import 'package:flutter/foundation.dart';

import '../state_management/game_controller_notifier.dart';
import 'update_installer.dart';

/// Versione da installare, con il suo pacchetto per questa piattaforma.
final class _Target {
  final UpdatePackage package;
  final String version;
  final Uri url;

  const _Target(this.package, this.version, this.url);

  bool isSameAs(_Target? other) =>
      other != null &&
      other.version == version &&
      other.package.fileName == package.fileName &&
      other.package.sizeBytes == package.sizeBytes &&
      other.package.sha256 == package.sha256;
}

/// A che punto è la regia con [_Target].
enum _Stage {
  /// Stato della piattaforma ancora da leggere.
  unknown,

  /// Download in corso, o da richiedere di nuovo se la piattaforma è occupata.
  transfer,

  /// File pronto: conto alla rovescia, rinvio o richiesta dell'utente.
  ready,

  /// Installazione avviata: si aspetta l'esito.
  install,
}

/// Decide quando scaricare e installare la versione nuova.
///
/// Ogni evento (notifier, menu, timer, utente) aggiorna subito lo stato e
/// sveglia un solo ciclo, che esegue una mossa per volta e la ricalcola dopo
/// ogni attesa: i comandi non si sovrappongono e vince l'ultima scelta. Un
/// esito arrivato quando l'obiettivo è cambiato si ignora ([_generation]).
final class UpdateInstallController extends ChangeNotifier {
  /// Tempo per rimandare prima che l'app si chiuda.
  static const Duration countdown = Duration(seconds: 10);

  /// Pausa tra due richieste mentre scarica un modello.
  static const Duration busyRetry = Duration(seconds: 15);

  static const Duration _tick = Duration(seconds: 1);

  /// Letture dello stato fallite di seguito prima di dare per fallito il lavoro.
  static const int _maxReadErrors = 3;

  final GameControllerNotifier _notifier;
  final UpdateInstaller _installer;

  _Target? _target;
  int _generation = 0;
  _Stage _stage = _Stage.unknown;
  UpdateInstallStatus _status = UpdateInstallStatus.idle;
  bool? _canInstall;

  bool _running = false;
  bool _wakeUp = false;
  bool _disposed = false;

  Timer? _timer;
  bool _pollDue = false;
  int _readErrors = 0;

  /// Vero se l'ultimo fallimento letto è della lettura, non dell'operazione.
  bool _unreadable = false;

  /// Secondi alla prossima richiesta di download; `null` se è stata accettata.
  int? _retryIn;

  int? _secondsLeft;
  bool _countdownOver = false;
  bool _menuVisible = false;

  /// Niente installazione da sola fino al prossimo avvio.
  bool _postponed = false;

  /// L'utente ha chiesto questa versione: non conta che sia stata saltata.
  bool _requested = false;

  /// La richiesta vale subito, senza conto, finché non si lascia il menu.
  bool _installNow = false;

  /// Pacchetto consegnato al sistema e ancora senza esito. Resta anche se nel
  /// frattempo si spegne l'opzione o esce un'altra versione.
  UpdatePackage? _installing;

  /// Versione fallita in questo avvio, con lo stato da mostrare.
  String? _failedVersion;
  UpdateInstallStatus _failure = UpdateInstallStatus.idle;

  /// Il file sul dispositivo è alterato: `download` lo troverebbe pronto.
  bool _corrupt = false;
  bool _corruptDiscardTried = false;

  /// Cartella già ripulita in questo avvio, tranne [_keptFile].
  bool _folderClean = false;
  String? _keptFile;

  Object? _published;

  UpdateInstallController({
    required GameControllerNotifier notifier,
    required UpdateInstaller installer,
  })  : _notifier = notifier,
        _installer = installer {
    _notifier.addListener(_onChange);
    _onChange();
  }

  /// Vero sulle versioni ufficiali. Altrimenti la piattaforma non si interroga
  /// mai, nemmeno per ripulire.
  bool get isAllowedOnThisVersion =>
      !_notifier.isDevelopmentBuild &&
      !hasPreReleasePart(_notifier.installedVersion);

  /// Stato da mostrare. `ready` senza [secondsLeft] vuol dire rimandato
  /// ([isPostponed]), oppure in attesa di un modello (`waitsFor`).
  UpdateInstallStatus get status => _status;

  /// Vero mentre il sistema installa o sta per farlo: l'app può chiudersi da un
  /// momento all'altro. Non dipende dall'opzione, che non ferma l'installazione.
  bool get isInstalling =>
      _installing != null || _status.phase == UpdateInstallPhase.installing;

  /// Avanzamento del download, da 0 a 100.
  int get downloadPercent {
    final size = _target?.package.sizeBytes ?? 0;
    if (size <= 0) return 0;
    return (_status.bytes * 100 ~/ size).clamp(0, 100).toInt();
  }

  /// Secondi all'installazione; `null` se il conto non è attivo.
  int? get secondsLeft => _secondsLeft;

  /// Vero se l'utente ha rimandato: resta [installNow].
  bool get isPostponed => _postponed;

  /// Vero se la versione è stata rifiutata o è fallita: resta [installNow].
  bool get canRetry => _target != null && _isBlocked;

  /// Piattaforma dell'installatore: i testi dell'interfaccia dipendono da
  /// questa.
  UpdatePackagePlatform get platform => _installer.platform;

  /// Permesso di installare; `null` finché non è stato letto.
  bool? get canInstall => _canInstall;

  Future<void> refreshPermission() async {
    if (_disposed || !isAllowedOnThisVersion) return;
    await _command(() async => _canInstall = await _installer.canInstall());
    _publish();
  }

  /// Accende o spegne l'installazione automatica. Attende solo il salvataggio:
  /// la pulizia prosegue da sola. Non apre la pagina del permesso.
  Future<void> setEnabled(bool value) => _notifier.setUpdateAutoInstall(value);

  /// Apre la pagina del permesso a impostazioni salvate: Android può chiudere
  /// l'app quando il permesso cambia. Un salvataggio fallito non la blocca,
  /// perché è l'utente ad averla chiesta.
  Future<void> openPermissionSettings() async {
    if (_disposed || !isAllowedOnThisVersion) return;
    await _notifier.saveSettings();
    if (_disposed) return;
    await _command(_installer.requestPermission);
  }

  /// Vero solo con il menu principale in vista e l'app in primo piano.
  ///
  /// Il conto si ferma subito, ma gli ascoltatori si avvisano dopo: chi chiama
  /// può essere una schermata in costruzione o in chiusura.
  void setMenuVisible(bool visible) {
    if (_menuVisible == visible) return;
    _menuVisible = visible;
    if (!visible) _cancelLaunch();
    scheduleMicrotask(_wake);
  }

  /// Rimanda l'installazione al prossimo avvio dell'app.
  void postpone() {
    _postponed = true;
    _cancelLaunch();
    _wake();
  }

  /// Installa appena possibile, anche dopo un rifiuto o un fallimento; se il
  /// file non c'è prima lo scarica. Vale solo per questo tentativo. Se è in
  /// corso un modello lo aspetta, e poi riparte il conto: a quel punto l'app
  /// non deve chiudersi all'improvviso.
  ///
  /// Con il menu non in vista si ignora: il pulsante si vede ancora mentre si
  /// apre una partita, e l'installazione partirebbe sopra di essa.
  Future<void> installNow() async {
    if (_target == null || !_menuVisible) return;
    if (_stage == _Stage.install &&
        _status.phase != UpdateInstallPhase.needsConfirmation) {
      return;
    }
    if (_isBlocked) _status = UpdateInstallStatus.idle;
    _requested = true;
    _installNow = true;
    _postponed = false;
    _secondsLeft = null;
    if (_retryIn != null) {
      _retryIn = 0;
      _pollDue = true;
    }
    _wake();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _notifier.removeListener(_onChange);
    super.dispose();
  }

  bool get _isEnabled =>
      _notifier.updateCheckEnabled && _notifier.updateAutoInstall;

  bool get _isBlocked {
    final version = _target?.version;
    return version != null &&
        !_requested &&
        (version == _failedVersion ||
            version == _notifier.updateSkippedVersion);
  }

  _Target? _wanted() {
    final manifest = _notifier.availableUpdate?.manifest;
    if (!_isEnabled || !isAllowedOnThisVersion || manifest == null) return null;
    final package = manifest.packageFor(_installer.platform);
    if (package == null) return null;
    return _Target(
        package, manifest.version, updatePackageUri(manifest, package));
  }

  void _onChange() {
    if (_disposed) return;
    final wanted = _wanted();
    final current = _target;
    if (wanted == null ? current != null : !wanted.isSameAs(current)) {
      _target = wanted;
      _generation++;
      _stage = _Stage.unknown;
      _requested = false;
      _retryIn = null;
      _pollDue = false;
      _readErrors = 0;
      _cancelLaunch();
      final failed = wanted != null && wanted.version == _failedVersion;
      _status = failed ? _failure : UpdateInstallStatus.idle;
      // Un altro file: quello alterato lo toglie la pulizia ordinaria.
      if (wanted != null && !failed) _corrupt = false;
    }
    _wake();
  }

  /// Vero se si può installare, o almeno contare, appena il file è pronto.
  bool get _mayLaunch => _menuVisible && (_installNow || !_postponed);

  void _cancelLaunch() {
    _secondsLeft = null;
    _countdownOver = false;
    _installNow = false;
  }

  void _onTick(Timer _) {
    final left = _secondsLeft;
    if (left != null) {
      _secondsLeft = left > 1 ? left - 1 : null;
      _countdownOver = left <= 1;
    } else {
      final retryIn = _retryIn;
      if (retryIn != null && retryIn > 0) _retryIn = retryIn - 1;
      _pollDue = true;
    }
    _wake();
  }

  /// Il timer gira solo durante trasferimento, conto, attesa di un modello o
  /// installazione, oppure se lo stato è da rileggere.
  void _updateTimer() {
    final needed = !_isHalted &&
        (_secondsLeft != null ||
            _readErrors > 0 ||
            _installing != null ||
            _stage == _Stage.transfer ||
            _stage == _Stage.install ||
            (_stage == _Stage.ready &&
                _mayLaunch &&
                _status.waitsFor == UpdateWait.model));
    if (!needed) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(_tick, _onTick);
    }
  }

  /// Avvisa gli ascoltatori solo se è cambiato qualcosa che possono leggere.
  void _publish() {
    if (_disposed) return;
    final visible = (
      _status,
      _secondsLeft,
      _postponed,
      canRetry,
      _canInstall,
      isInstalling
    );
    if (visible == _published) return;
    _published = visible;
    notifyListeners();
  }

  void _wake() {
    if (_disposed || !isAllowedOnThisVersion) return;
    if (_notifier.isClosing) {
      _cancelLaunch();
      _updateTimer();
      _publish();
      return;
    }
    _wakeUp = true;
    if (!_running) unawaited(_run());
    _updateTimer();
    _publish();
  }

  Future<void> _run() async {
    _running = true;
    try {
      while (_wakeUp && !_isHalted) {
        _wakeUp = false;
        await _step();
        _updateTimer();
        _publish();
      }
    } finally {
      _running = false;
    }
  }

  /// Esegue [action] e restituisce il codice d'errore, o `null` se riesce.
  Future<String?> _command(Future<void> Function() action) async {
    try {
      await action();
      return null;
    } on UpdateInstallerException catch (error) {
      return error.code;
    } catch (_) {
      return UpdateInstallError.unknown;
    }
  }

  /// `null` se la lettura non è riuscita o non serve più: si rilegge al
  /// prossimo secondo. Solo un errore che si ripete vale come fallimento, e
  /// [_unreadable] lo distingue da quelli dichiarati dalla piattaforma.
  Future<UpdateInstallStatus?> _readStatus(
      UpdatePackage package, int generation) async {
    var status = UpdateInstallStatus.idle;
    final error =
        await _command(() async => status = await _installer.status(package));
    if (_isStale(generation)) return null;
    if (error != null && ++_readErrors < _maxReadErrors) return null;
    _readErrors = 0;
    _unreadable = error != null;
    if (error != null) {
      status =
          UpdateInstallStatus(phase: UpdateInstallPhase.failed, error: error);
    }
    _installing =
        status.phase == UpdateInstallPhase.installing ? package : null;
    return status;
  }

  /// Installazione che nessuna fase segue più, perché si è spenta l'opzione o è
  /// cambiata la versione: finché non finisce, il suo file serve e non si inizia
  /// altro.
  Future<void> _awaitPrevious(UpdatePackage package, int generation) async {
    if (!_pollDue) return;
    _pollDue = false;
    await _readStatus(package, generation);
    if (_installing == null) _wakeUp = true;
  }

  /// Una sola mossa; chi ne lascia un'altra da fare alza [_wakeUp].
  Future<void> _step() async {
    final target = _target;
    final generation = _generation;
    final previous = _installing;
    // Bloccata: era una richiesta dell'utente, dimenticata spegnendo l'opzione.
    if (previous != null &&
        (_isBlocked || previous.fileName != target?.package.fileName)) {
      return _awaitPrevious(previous, generation);
    }
    if (target == null) return _cleanUp();
    final fileName = target.package.fileName;

    if (_corrupt && !(_isBlocked && _corruptDiscardTried)) {
      _corruptDiscardTried = true;
      final error = await _command(_installer.discard);
      if (error == null) {
        _corrupt = false;
        _keptFile = fileName;
      } else if (!_isStale(generation) && !_isBlocked) {
        // Con il file alterato ancora lì si reinstallerebbe quello.
        await _fail(target, error);
      }
      _wakeUp = true;
      return;
    }
    if (!_folderClean || _keptFile != fileName) {
      // Se fallisce resta solo spazio occupato: ci pensa il prossimo avvio.
      await _command(() => _installer.discard(keepFileName: fileName));
      _folderClean = true;
      _keptFile = fileName;
      _wakeUp = true;
      return;
    }
    if (_isBlocked) return;

    switch (_stage) {
      case _Stage.unknown:
        await _inspect(target, generation);
      case _Stage.transfer:
        await _followTransfer(target, generation);
      case _Stage.ready:
        await _launchWhenDue(target, generation);
      case _Stage.install:
        await _followInstall(target, generation);
    }
  }

  /// Con la regia chiusa o l'app in chiusura non si fa più nessuna mossa.
  bool get _isHalted => _disposed || _notifier.isClosing;

  bool _isStale(int generation) => _isHalted || generation != _generation;

  /// Nessuna versione da installare: ferma il download e toglie i file.
  Future<void> _cleanUp() async {
    if (_folderClean && _keptFile == null) return;
    // Prima del ripristino non si sa se il file pronto serve ancora.
    if (!_folderClean && !_notifier.updateRestoreDone) return;
    if (_isEnabled && _notifier.hasUnjudgedUpdate) return;
    if (!_isEnabled) {
      await _command(_installer.cancelDownload);
      // Riacceso nel frattempo: la parte scaricata serve ancora.
      if (_disposed || _target != null) return;
    }
    final error = await _command(_installer.discard);
    _folderClean = true;
    _keptFile = null;
    if (error == null) _corrupt = false;
  }

  Future<void> _inspect(_Target target, int generation) async {
    // Dopo una lettura fallita si aspetta il prossimo secondo.
    if (_readErrors > 0 && !_pollDue) return;
    _pollDue = false;
    final status = await _readStatus(target.package, generation);
    if (status == null) return;
    switch (status.phase) {
      case UpdateInstallPhase.ready:
        _status = status;
        _stage = _Stage.ready;
        _wakeUp = true;
      case UpdateInstallPhase.installing:
      case UpdateInstallPhase.needsConfirmation:
        _status = status;
        _stage = _Stage.install;
      case UpdateInstallPhase.failed
          when (status.error == UpdateInstallError.declined ||
                  status.error == UpdateInstallError.notInstalled) &&
              !_requested:
        // Esito mai registrato: arrivato con la regia spenta o chiusa.
        await _fail(target, status.error!, skip: true);
      default:
        // Un altro fallimento è di prima: `download` lo cancella.
        await _requestDownload(target, generation, status);
    }
  }

  /// [current] è lo stato appena letto.
  Future<void> _requestDownload(
      _Target target, int generation, UpdateInstallStatus current) async {
    final wasVisible = _menuVisible;
    final error =
        await _command(() => _installer.download(target.url, target.package));
    if (_isStale(generation)) return;
    if (error == null) {
      _stage = _Stage.transfer;
      _retryIn = null;
      _pollDue = true;
      _wakeUp = true;
    } else if (error == UpdateInstallError.busy) {
      _waitTurn(current.bytes, UpdateWait.model);
    } else if (error == UpdateInstallError.download &&
        !(wasVisible && _menuVisible)) {
      // Fuori dal menu l'app può essere in secondo piano, dove Android non
      // accetta download: non è un guasto.
      _waitTurn(current.bytes, null);
    } else {
      await _fail(target, error, missingBytes: current.missingBytes);
    }
  }

  /// La piattaforma non può accettare il download adesso: si richiede più tardi.
  void _waitTurn(int bytes, UpdateWait? waitsFor) {
    _stage = _Stage.transfer;
    _retryIn = busyRetry.inSeconds;
    _showWaiting(bytes, waitsFor);
  }

  void _showWaiting(int bytes, UpdateWait? waitsFor) {
    _status = UpdateInstallStatus(
      phase: UpdateInstallPhase.waiting,
      bytes: bytes,
      waitsFor: waitsFor,
    );
  }

  Future<void> _followTransfer(_Target target, int generation) async {
    if (!_pollDue) return;
    _pollDue = false;
    final status = await _readStatus(target.package, generation);
    if (status == null) return;
    final retryIn = _retryIn;
    switch (status.phase) {
      case UpdateInstallPhase.waiting:
      case UpdateInstallPhase.downloading:
      case UpdateInstallPhase.verifying:
        _status = status;
        _retryIn = null;
      case UpdateInstallPhase.ready:
        _status = status;
        _retryIn = null;
        _stage = _Stage.ready;
        _wakeUp = true;
      case UpdateInstallPhase.installing:
      case UpdateInstallPhase.needsConfirmation:
        _status = status;
        _retryIn = null;
        _stage = _Stage.install;
      case UpdateInstallPhase.failed when retryIn == null:
        _status = status;
        // Bloccato: qualcuno ha tolto il file appena scaricato. Senza saltare
        // la versione lo si riscaricherebbe a ogni avvio.
        await _fail(target, status.error ?? UpdateInstallError.unknown,
            skip: !_unreadable && status.error == UpdateInstallError.blocked);
      case UpdateInstallPhase.failed:
      case UpdateInstallPhase.idle:
        // Richiesta non ancora accettata, oppure un modello ha preso il posto.
        if (retryIn == null) {
          _waitTurn(status.bytes, status.waitsFor);
        } else if (retryIn == 0) {
          await _requestDownload(target, generation, status);
        } else {
          _showWaiting(status.bytes, status.waitsFor);
        }
    }
  }

  /// Rilegge lo stato a ogni secondo del conto: installare chiude l'app e
  /// fermerebbe un modello partito dalle impostazioni o ripartito da solo.
  Future<void> _launchWhenDue(_Target target, int generation) async {
    if (!_mayLaunch) {
      _readErrors = 0;
      return;
    }
    final status = await _readStatus(target.package, generation);
    if (status == null || !_mayLaunch) return;
    switch (status.phase) {
      case UpdateInstallPhase.ready when status.waitsFor == UpdateWait.model:
        _status = status;
        _cancelLaunch();
      case UpdateInstallPhase.ready:
        _status = status;
        if (_installNow || _countdownOver) return _launch(target, generation);
        _secondsLeft ??= countdown.inSeconds;
      case UpdateInstallPhase.failed:
        _status = status;
        await _fail(target, status.error ?? UpdateInstallError.unknown,
            skip: !_unreadable);
      default:
        // Il file non c'è più, oppure il sistema sta già installando.
        _cancelLaunch();
        _stage = _Stage.unknown;
        _wakeUp = true;
    }
  }

  /// Salva e installa. L'installazione chiude l'app: senza salvataggio si
  /// perderebbero le impostazioni di questa sessione. Se il salvataggio
  /// fallisce non si installa da soli e resta il pulsante; una richiesta
  /// esplicita invece prosegue, o su un disco pieno non si aggiornerebbe mai.
  Future<void> _launch(_Target target, int generation) async {
    final before = _status;
    final stage = _stage;
    _status = UpdateInstallStatus(
        phase: UpdateInstallPhase.installing, bytes: before.bytes);
    _publish();
    final saved = await _notifier.saveSettings();
    if (_isStale(generation)) return;
    final leftMenu = !_menuVisible || (!_installNow && !_countdownOver);
    if (leftMenu || (!saved && !_installNow)) {
      if (!leftMenu) _postponed = true;
      _countdownOver = false;
      _status = before;
      _wakeUp = true;
      return;
    }
    _cancelLaunch();
    _stage = _Stage.install;
    _installing = target.package;
    final error = await _command(() => _installer.install(target.package));
    if (error != null) _installing = null;
    if (_isStale(generation)) return;
    if (error == UpdateInstallError.busy) {
      // Un modello è partito dopo l'ultima lettura: si torna ad aspettare.
      _stage = stage;
      _status = before;
    } else if (error != null) {
      return _fail(target, error, skip: true);
    }
    _pollDue = true;
    _wakeUp = true;
  }

  Future<void> _followInstall(_Target target, int generation) async {
    // Solo a richiesta: l'utente può aver lasciato la finestra senza rispondere.
    if (_installNow &&
        _menuVisible &&
        _status.phase == UpdateInstallPhase.needsConfirmation) {
      return _launch(target, generation);
    }
    if (!_pollDue) return;
    _pollDue = false;
    final status = await _readStatus(target.package, generation);
    if (status == null) return;
    switch (status.phase) {
      case UpdateInstallPhase.installing:
      case UpdateInstallPhase.needsConfirmation:
        _status = status;
      case UpdateInstallPhase.failed:
        _status = status;
        await _fail(target, status.error ?? UpdateInstallError.unknown,
            skip: !_unreadable);
      default:
        // Finita senza un esito: riprovare da soli rischia un ciclo.
        _postponed = true;
        _stage = _Stage.unknown;
        _wakeUp = true;
    }
  }

  /// Ferma i tentativi automatici per [target]: in questo avvio, e con [skip]
  /// anche nei prossimi. Un file alterato si elimina e si riscarica al
  /// prossimo avvio, quindi non salta la versione.
  Future<void> _fail(
    _Target target,
    String code, {
    bool skip = false,
    int? missingBytes,
  }) async {
    _stage = _Stage.unknown;
    _requested = false;
    _retryIn = null;
    _readErrors = 0;
    _cancelLaunch();
    _failedVersion = target.version;
    _status = _failure = UpdateInstallStatus(
      phase: UpdateInstallPhase.failed,
      bytes: _status.bytes,
      error: code,
      missingBytes: missingBytes ?? _status.missingBytes,
    );
    if (code == UpdateInstallError.modelCorrupt) {
      _corrupt = true;
      _corruptDiscardTried = false;
    }
    _wakeUp = true;
    if (skip && !_corrupt) {
      await _notifier.setUpdateSkippedVersion(target.version);
    }
  }
}
