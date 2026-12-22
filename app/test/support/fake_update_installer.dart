import 'dart:async';

import 'package:aura_app/src/updates/update_installer.dart';
import 'package:aura_core/aura_core.dart';

/// Installatore finto: registra i comandi e rileva se due si sovrappongono.
final class FakeUpdateInstaller implements UpdateInstaller {
  final List<String> log;

  FakeUpdateInstaller(this.log);

  /// Stato letto per ciascun file; `idle` se assente.
  final Map<String, UpdateInstallStatus> statuses = {};

  /// Stato in cui [download] e [install] lasciano il file.
  UpdateInstallStatus afterDownload = const UpdateInstallStatus(
      phase: UpdateInstallPhase.downloading, bytes: 420);
  UpdateInstallStatus afterInstall = const UpdateInstallStatus(
      phase: UpdateInstallPhase.installing, bytes: 1000);

  /// Codice con cui un comando fallisce, per nome.
  final Map<String, String> errors = {};

  /// Comandi che restano sospesi finché il gate non si completa.
  final Map<String, Completer<void>> gates = {};

  final List<Uri> urls = [];

  /// Eseguito dentro [install], come un installer che chiede di chiudere l'app.
  Future<void> Function()? onInstall;
  bool permission = true;
  int statusCalls = 0;
  bool overlapped = false;
  bool _busy = false;

  void _throwIfAsked(String name) {
    final code = errors[name];
    // Un errore non previsto dal contratto dell'interfaccia.
    if (code == 'crash') throw StateError('guasto');
    if (code != null) throw UpdateInstallerException(code);
  }

  Future<void> _command(String name, String entry) async {
    log.add(entry);
    if (_busy) overlapped = true;
    _busy = true;
    try {
      await gates[name]?.future;
      _throwIfAsked(name);
    } finally {
      _busy = false;
    }
  }

  @override
  UpdatePackagePlatform platform = UpdatePackagePlatform.android;

  @override
  Future<bool> canInstall() async {
    log.add('canInstall');
    _throwIfAsked('canInstall');
    return permission;
  }

  @override
  Future<void> requestPermission() async {
    log.add('requestPermission');
    _throwIfAsked('requestPermission');
  }

  @override
  Future<UpdateInstallStatus> status(UpdatePackage package) async {
    statusCalls++;
    await gates['status']?.future;
    _throwIfAsked('status');
    return statuses[package.fileName] ?? UpdateInstallStatus.idle;
  }

  @override
  Future<void> download(Uri url, UpdatePackage package) async {
    urls.add(url);
    await _command('download', 'download ${package.fileName}');
    statuses[package.fileName] = afterDownload;
  }

  @override
  Future<void> cancelDownload() => _command('cancelDownload', 'cancelDownload');

  @override
  Future<void> install(UpdatePackage package) async {
    await _command('install', 'install ${package.fileName}');
    await onInstall?.call();
    statuses[package.fileName] = afterInstall;
  }

  @override
  Future<void> discard({String? keepFileName}) =>
      _command('discard', 'discard ${keepFileName ?? '-'}');
}
