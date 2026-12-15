import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'android_inference_bridge.dart';

/// Disponibilità di Gemini Nano dichiarata da Android.
enum NanoStatus { available, downloadable, downloading, unavailable }

/// Fase del trasferimento del modello.
enum ModelPhase { idle, waiting, downloading, verifying, importing, failed }

/// File che l'app può scaricare: fonte, dimensione e impronta sono fisse.
final class AndroidDownload {
  final String repository;
  final String revision;

  /// Percorso nel repository, quando non coincide con [fileName].
  final String? remotePath;

  /// Nome del file sul telefono.
  final String fileName;
  final int sizeBytes;
  final String sha256;

  /// Spazio da avere libero per scaricarlo e usarlo.
  final int requiredBytes;

  const AndroidDownload({
    required this.repository,
    required this.revision,
    required this.fileName,
    required this.sizeBytes,
    required this.sha256,
    required this.requiredBytes,
    this.remotePath,
  });

  /// Gemma 4 E4B: modello (3,5 GB), cache della GPU (2,3 GB) e un piccolo margine.
  static const e4b = AndroidDownload(
    repository: AndroidModelSpec.repository,
    revision: AndroidModelSpec.revision,
    fileName: AndroidModelSpec.fileName,
    sizeBytes: AndroidModelSpec.sizeBytes,
    sha256: AndroidModelSpec.sha256,
    requiredBytes: 6000000000,
  );

  /// Kokoro-82M, lo stesso file della voce su Windows
  /// (`tool/speech/speech-runtime-lock.json`).
  static const voice = AndroidDownload(
    repository: 'onnx-community/Kokoro-82M-v1.0-ONNX',
    revision: '1939ad2a8e416c0acfeecc08a694d14ef25f2231',
    remotePath: 'onnx/model.onnx',
    fileName: 'kokoro-82m-v1.0.onnx',
    sizeBytes: 325532232,
    sha256: '8fbea51ea711f2af382e88c833d9e288c6dc82ce5e98421ea61c058ce21a34cb',
    requiredBytes: 400000000,
  );

  String get url => 'https://huggingface.co/$repository/resolve/$revision/'
      '${remotePath ?? fileName}';
}

/// Requisiti del telefono e stato di un file da scaricare.
final class AndroidModelStatus {
  final String androidVersion;
  final int ramBytes;
  final int freeBytes;
  final bool hasOpenCl;

  /// La rete in uso è a consumo (di solito dati mobili).
  final bool metered;

  /// Il file del modello è installato.
  final bool present;

  /// Byte trasferiti finora, oppure già scaricati se il trasferimento è fermo.
  final int bytes;
  final ModelPhase phase;
  final String? error;

  /// L'ultimo file importato si può eliminare dalla cartella di origine.
  final bool canDeleteOriginal;

  /// Spazio che serve in tutto, compresi i byte già scaricati.
  final int requiredBytes;

  const AndroidModelStatus({
    required this.androidVersion,
    required this.ramBytes,
    required this.freeBytes,
    required this.hasOpenCl,
    required this.metered,
    required this.present,
    required this.bytes,
    required this.phase,
    this.error,
    this.canDeleteOriginal = false,
    this.requiredBytes = 0,
  });

  factory AndroidModelStatus.fromMap(Map<Object?, Object?> map,
          {int requiredBytes = 0}) =>
      AndroidModelStatus(
        androidVersion: map['androidVersion'] as String? ?? 'sconosciuto',
        ramBytes: map['ramBytes'] as int? ?? 0,
        freeBytes: map['freeBytes'] as int? ?? 0,
        hasOpenCl: map['hasOpenCl'] == true,
        metered: map['metered'] == true,
        present: map['present'] == true,
        bytes: map['bytes'] as int? ?? 0,
        phase: ModelPhase.values.asNameMap()[map['phase']] ?? ModelPhase.idle,
        error: map['error'] as String?,
        canDeleteOriginal: map['canDeleteOriginal'] == true,
        requiredBytes: requiredBytes,
      );

  bool get isTransferring => switch (phase) {
        ModelPhase.idle || ModelPhase.failed => false,
        _ => true,
      };

  /// Spazio ancora da liberare.
  int get missingBytes {
    final needed = requiredBytes - bytes - freeBytes;
    return needed > 0 ? needed : 0;
  }
}

/// Download, importazione, verifica ed eliminazione di un file (canale `aura/model`).
class AndroidModelManager {
  /// Sotto questa memoria il modello potrebbe non caricarsi (telefoni da 12 GB o meno).
  static const int recommendedRamBytes = 14000000000;

  /// Solo in sviluppo: server locale per provare le interruzioni. L'impronta non cambia.
  static const String _testUrl =
      kDebugMode ? String.fromEnvironment('AURA_MODEL_URL') : '';

  final AndroidDownload file;
  final MethodChannel _channel;

  const AndroidModelManager({
    this.file = AndroidDownload.e4b,
    MethodChannel channel = const MethodChannel('aura/model'),
  }) : _channel = channel;

  Future<AndroidModelStatus> status() async => AndroidModelStatus.fromMap(
      await _invoke<Map<Object?, Object?>>('status') ?? const {},
      requiredBytes: file.requiredBytes);

  Future<NanoStatus> nanoStatus() async {
    final name = await _invoke<String>('nanoStatus');
    return NanoStatus.values.asNameMap()[name] ?? NanoStatus.unavailable;
  }

  /// Chiede ad Android di scaricare Gemini Nano.
  Future<void> downloadNano() => _invoke<void>('downloadNano');

  /// Avvia o riprende il download; senza [allowMetered] aspetta una rete non a consumo.
  Future<void> download({required bool allowMetered}) =>
      _invoke<void>('download', {'allowMetered': allowMetered});

  /// Ferma il download e conserva la parte scaricata.
  Future<void> pause() => _invoke<void>('pause');

  /// Apre il selettore dei file; falso se l'utente rinuncia.
  Future<bool> import() async => await _invoke<bool>('import') ?? false;

  /// Elimina il file appena importato dalla cartella di origine.
  Future<bool> deleteOriginal() async =>
      await _invoke<bool>('deleteOriginal') ?? false;

  /// Rilegge il modello installato e ne controlla l'impronta.
  Future<void> verify() => _invoke<void>('verify');

  /// Elimina modello, parte scaricata e cache della GPU.
  Future<void> delete() => _invoke<void>('delete');

  /// Spiegazione da mostrare per un codice d'errore.
  static String errorMessage(String? code) => switch (code) {
        'noSpace' => 'Spazio insufficiente sul telefono.',
        'modelCorrupt' => 'Il file non è quello previsto, '
            'oppure è incompleto o alterato.',
        'modelMissing' => 'Il file non si trova o non si può aprire.',
        'busy' => 'È già in corso un altro download: aspetta che finisca.',
        'download' => 'Il server non ha fornito il file previsto.',
        _ => 'Operazione non riuscita.',
      };

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? extra]) =>
      _channel.invokeMethod<T>(method, {
        'url': _testUrl != '' ? _testUrl : file.url,
        'fileName': file.fileName,
        'sizeBytes': file.sizeBytes,
        'sha256': file.sha256,
        ...?extra,
      });
}
