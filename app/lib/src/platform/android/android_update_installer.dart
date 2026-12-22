import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';

import '../../updates/update_installer.dart';

/// Download e installazione dell'APK (canale `aura/update`).
final class AndroidUpdateInstaller implements UpdateInstaller {
  final MethodChannel _channel;

  const AndroidUpdateInstaller({
    MethodChannel channel = const MethodChannel('aura/update'),
  }) : _channel = channel;

  @override
  UpdatePackagePlatform get platform => UpdatePackagePlatform.android;

  @override
  Future<bool> canInstall() async => await _invoke<bool>('canInstall') ?? false;

  @override
  Future<void> requestPermission() => _invoke<void>('requestPermission');

  @override
  Future<UpdateInstallStatus> status(UpdatePackage package) async {
    try {
      final map =
          await _invoke<Map<Object?, Object?>>('status', _arguments(package)) ??
              const {};
      return UpdateInstallStatus(
        phase: UpdateInstallPhase.values.asNameMap()[map['phase']] ??
            UpdateInstallPhase.idle,
        bytes: map['bytes'] as int? ?? 0,
        error: map['error'] as String?,
      );
    } on UpdateInstallerException catch (error) {
      return UpdateInstallStatus(
          phase: UpdateInstallPhase.failed, error: error.code);
    }
  }

  @override
  Future<void> download(Uri url, UpdatePackage package) =>
      _invoke<void>('download', {'url': '$url', ..._arguments(package)});

  @override
  Future<void> cancelDownload() => _invoke<void>('cancelDownload');

  @override
  Future<void> install(UpdatePackage package) =>
      _invoke<void>('install', _arguments(package));

  @override
  Future<void> discard({String? keepFileName}) =>
      _invoke<void>('discard', {'keepFileName': keepFileName});

  static Map<String, Object?> _arguments(UpdatePackage package) => {
        'fileName': package.fileName,
        'sizeBytes': package.sizeBytes,
        'sha256': package.sha256,
      };

  /// Del guasto passa solo il codice: il messaggio può contenere percorsi.
  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (error) {
      throw UpdateInstallerException(error.code);
    } on MissingPluginException {
      throw const UpdateInstallerException(UpdateInstallError.unavailable);
    }
  }
}
