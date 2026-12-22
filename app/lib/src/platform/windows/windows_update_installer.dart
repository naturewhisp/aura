import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

import '../../updates/update_installer.dart';
import 'named_mutex.dart';

/// Download e installazione dell'installer di Windows.
///
/// Prima di avviarlo si scrive un segnaposto: l'installer riuscito riapre una
/// versione nuova, che lo toglie con [discard]; se il segnaposto è ancora lì
/// per lo stesso file, l'installazione non è riuscita.
final class WindowsUpdateInstaller implements UpdateInstaller {
  /// Attesa massima dell'installer: Defender può controllare 1 GB prima di
  /// lasciarlo partire.
  static const Duration startTimeout = Duration(minutes: 2);

  static const Duration _startPoll = Duration(milliseconds: 200);

  /// Creato dall'installer appena parte e tenuto fino all'uscita. Il nome è un
  /// contratto con `tool/aura_installer.iss`, tra versioni diverse.
  static const String _updateMutex = 'AURA_UPDATE_IN_PROGRESS_MUTEX';

  final UpdatePackageStore _store;
  final String _updatesDirectory;
  final String _installDirectory;
  final Future<void> Function() _requestExit;
  final Future<void> Function(String, List<String>)? _launch;
  final bool Function(String) _mutexExists;
  final Future<void> Function(Duration) _wait;
  final int? Function(String) _freeSpace;
  final bool Function()? _isClosing;

  /// Vero mentre [install] lavora e, se riesce, finché l'installer c'è.
  bool _installing = false;

  /// Vero quando la richiesta di chiusura è tornata: da lì in poi un installer
  /// sparito vuol dire che ha rinunciato.
  bool _exitAsked = false;

  /// Pacchetto che il magazzino deve avere o stare scaricando. Se risulta
  /// assente lo ha tolto qualcun altro, di solito l'antivirus: riscaricarlo da
  /// soli si ripeterebbe senza fine.
  (String, int, String)? _expected;

  WindowsUpdateInstaller({
    required UpdatePackageStore store,
    required String updatesDirectory,
    required String installDirectory,
    required Future<void> Function() requestExit,
    Future<void> Function(String executable, List<String> arguments)? launch,
    bool Function(String)? mutexExists,
    Future<void> Function(Duration)? wait,
    int? Function(String) freeSpace = freeDiskSpace,
    bool Function()? isClosing,
  })  : _store = store,
        _updatesDirectory = updatesDirectory,
        _installDirectory = installDirectory,
        _requestExit = requestExit,
        _launch = launch,
        _mutexExists = mutexExists ?? namedMutexExists,
        _wait = wait ?? Future<void>.delayed,
        _freeSpace = freeSpace,
        _isClosing = isClosing;

  /// `null` se questa copia non si può aggiornare da sola: ZIP portatile,
  /// sviluppo, o cartella dei dati locali non nota.
  static WindowsUpdateInstaller? forThisCopy({
    required Future<void> Function() requestExit,
    required bool Function() isClosing,
  }) {
    final installDirectory = File(Platform.resolvedExecutable).parent.path;
    final localData = Platform.environment['LOCALAPPDATA'];
    if (localData == null ||
        localData.isEmpty ||
        !isInstalledCopy(installDirectory)) {
      return null;
    }
    final updates = [localData, 'AURA', 'updates'].join(Platform.pathSeparator);
    return WindowsUpdateInstaller(
      store: UpdatePackageStore(
        directory: '$updates${Platform.pathSeparator}package',
      ),
      updatesDirectory: updates,
      installDirectory: installDirectory,
      requestExit: requestExit,
      isClosing: isClosing,
    );
  }

  /// Vero se la copia è stata messa da Inno Setup, che vi lascia `unins000.exe`.
  static bool isInstalledCopy(String installDirectory) =>
      File('$installDirectory${Platform.pathSeparator}unins000.exe')
          .existsSync();

  @override
  UpdatePackagePlatform get platform => UpdatePackagePlatform.windowsInstaller;

  @override
  Future<bool> canInstall() async => true;

  @override
  Future<void> requestPermission() async {}

  @override
  Future<UpdateInstallStatus> status(UpdatePackage package) async {
    if (_isInstalling()) {
      return UpdateInstallStatus(
        phase: UpdateInstallPhase.installing,
        bytes: package.sizeBytes,
      );
    }
    final stored = await _store.status(package);
    if (stored.state == UpdatePackageState.ready) {
      _expected = _keyOf(package);
    }
    final marker = await _readMarker();
    if (marker != null &&
        marker.fileName == package.fileName &&
        marker.sha256 == package.sha256) {
      return UpdateInstallStatus(
        phase: UpdateInstallPhase.failed,
        bytes: stored.bytes,
        error: UpdateInstallError.notInstalled,
      );
    }
    if (stored.state == UpdatePackageState.absent &&
        _expected == _keyOf(package)) {
      return UpdateInstallStatus(
        phase: UpdateInstallPhase.failed,
        error: UpdateInstallError.blocked,
        missingBytes: stored.missingBytes,
      );
    }
    return UpdateInstallStatus(
      phase: switch (stored.state) {
        UpdatePackageState.absent => UpdateInstallPhase.idle,
        UpdatePackageState.waiting => UpdateInstallPhase.waiting,
        UpdatePackageState.downloading => UpdateInstallPhase.downloading,
        UpdatePackageState.verifying => UpdateInstallPhase.verifying,
        UpdatePackageState.ready => UpdateInstallPhase.ready,
        UpdatePackageState.failed => UpdateInstallPhase.failed,
      },
      bytes: stored.bytes,
      error: stored.failure == null ? null : _codeOf(stored.failure),
      missingBytes: stored.missingBytes,
    );
  }

  @override
  Future<void> download(Uri url, UpdatePackage package) async {
    await _deleteMarker();
    // Il magazzino annulla il download di un altro pacchetto.
    _expected = null;
    await _store.download(url, package);
    final stored = await _store.status(package);
    if (stored.state == UpdatePackageState.failed) {
      throw UpdateInstallerException(_codeOf(stored.failure));
    }
    _expected = _keyOf(package);
  }

  @override
  Future<void> cancelDownload() {
    // Annullato, è assente a buon diritto: resta solo la parte scaricata.
    _expected = null;
    return _store.cancel();
  }

  @override
  Future<void> install(UpdatePackage package) async {
    if (_isInstalling()) return;
    _installing = true;
    _exitAsked = false;
    try {
      await _startInstaller(package);
    } catch (error) {
      _installing = false;
      if (error is UpdateInstallerException) rethrow;
      throw const UpdateInstallerException(UpdateInstallError.unknown);
    }
    try {
      await _requestExit();
    } catch (_) {
      // L'installer è già partito: l'esito si legge con [status].
    }
    _exitAsked = true;
  }

  @override
  Future<void> discard({String? keepFileName}) async {
    final marker = await _readMarker();
    if (marker != null && marker.fileName != keepFileName) {
      await _deleteMarker();
    }
    if (_expected?.$1 != keepFileName) _expected = null;
    await _store.discard(keepFileName: keepFileName);
  }

  bool _isInstalling() {
    if (_installing && _exitAsked && !_mutexExists(_updateMutex)) {
      _installing = false;
    }
    return _installing;
  }

  /// Avvia l'installer e ritorna quando è partito davvero.
  Future<void> _startInstaller(UpdatePackage package) async {
    if (!await File(_store.pathOf(package)).exists()) {
      _expected = _keyOf(package);
      throw const UpdateInstallerException(UpdateInstallError.blocked);
    }
    // Impronta ricalcolata subito prima di avviare.
    if (!await _store.verify(package)) {
      // Ancora pronto: non è stato eliminato come alterato, è illeggibile.
      if ((await _store.status(package)).state == UpdatePackageState.ready) {
        throw const UpdateInstallerException(UpdateInstallError.blocked);
      }
      _expected = null;
      throw const UpdateInstallerException(UpdateInstallError.modelCorrupt);
    }
    _expected = _keyOf(package);
    final free = _freeSpace(_installDirectory);
    if (free != null && free < UpdatePackageStore.installReserveBytes) {
      throw const UpdateInstallerException(UpdateInstallError.noSpace);
    }
    // Senza segnaposto un fallimento si ripeterebbe a ogni avvio.
    await Directory(_updatesDirectory).create(recursive: true);
    await File(_markerPath).writeAsString(
      jsonEncode({'fileName': package.fileName, 'sha256': package.sha256}),
      flush: true,
    );
    try {
      // La verifica dura secondi: se nel frattempo l'utente ha chiuso l'app,
      // l'installer non parte, o la riaprirebbe.
      if (_isClosing?.call() ?? false) {
        throw const UpdateInstallerException(UpdateInstallError.unknown);
      }
      await (_launch ?? _startDetached)(_store.pathOf(package), [
        '/SILENT',
        '/SUPPRESSMSGBOXES',
        '/NOCANCEL',
        '/NORESTART',
        '/SP-',
        '/AURAUPDATE=1',
        '/DIR=$_installDirectory',
        '/LOG=$_updatesDirectory${Platform.pathSeparator}install.log',
      ]);
      // Il tempo si conta in attese, non con l'orologio.
      var waited = Duration.zero;
      while (!_mutexExists(_updateMutex)) {
        if (waited >= startTimeout) {
          throw const UpdateInstallerException(UpdateInstallError.blocked);
        }
        await _wait(_startPoll);
        waited += _startPoll;
      }
    } catch (_) {
      await _deleteMarker();
      throw const UpdateInstallerException(UpdateInstallError.blocked);
    }
  }

  /// Senza shell, e fuori dalla cartella dell'app che va sostituita.
  Future<void> _startDetached(String executable, List<String> arguments) async {
    await Process.start(
      executable,
      arguments,
      mode: ProcessStartMode.detached,
      runInShell: false,
      workingDirectory: _updatesDirectory,
    );
  }

  String get _markerPath =>
      '$_updatesDirectory${Platform.pathSeparator}installing.json';

  /// `null` se non c'è; uno illeggibile si elimina.
  Future<({String fileName, String sha256})?> _readMarker() async {
    final file = File(_markerPath);
    try {
      if (!await file.exists()) return null;
      if (jsonDecode(await file.readAsString())
          case {
            'fileName': final String fileName,
            'sha256': final String sha
          }) {
        return (fileName: fileName, sha256: sha);
      }
    } catch (_) {
      // Troncato o non leggibile: come gli altri contenuti non validi.
    }
    await _deleteMarker();
    return null;
  }

  Future<void> _deleteMarker() async {
    try {
      await File(_markerPath).delete();
    } on FileSystemException {
      // Assente, oppure bloccato: si ritenta al prossimo comando.
    }
  }

  static (String, int, String) _keyOf(UpdatePackage package) =>
      (package.fileName, package.sizeBytes, package.sha256);

  static String _codeOf(UpdatePackageFailure? failure) => switch (failure) {
        UpdatePackageFailure.download => UpdateInstallError.download,
        UpdatePackageFailure.corrupt => UpdateInstallError.modelCorrupt,
        UpdatePackageFailure.noSpace => UpdateInstallError.noSpace,
        null => UpdateInstallError.unknown,
      };
}
