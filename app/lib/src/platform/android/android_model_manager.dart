import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'android_inference_bridge.dart';

/// Disponibilità di Gemini Nano dichiarata da Android.
enum NanoStatus { available, downloadable, downloading, unavailable }

/// Fase del trasferimento del modello.
enum ModelPhase { idle, waiting, downloading, verifying, importing, failed }

/// Requisiti del telefono e stato del file del modello.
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
  });

  factory AndroidModelStatus.fromMap(Map<Object?, Object?> map) =>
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
      );

  bool get isTransferring => switch (phase) {
        ModelPhase.idle || ModelPhase.failed => false,
        _ => true,
      };

  /// Spazio ancora necessario per modello e cache della GPU.
  int get missingBytes {
    final needed = AndroidModelManager.requiredBytes - bytes - freeBytes;
    return needed > 0 ? needed : 0;
  }
}

/// Download, importazione, verifica ed eliminazione del modello (canale `aura/model`).
class AndroidModelManager {
  /// Modello (3,5 GB), cache della GPU (2,3 GB) e un piccolo margine.
  static const int requiredBytes = 6000000000;

  /// Sotto questa memoria il modello potrebbe non caricarsi (telefoni da 12 GB o meno).
  static const int recommendedRamBytes = 14000000000;

  /// Solo in sviluppo: server locale per provare le interruzioni. L'impronta non cambia.
  static const String _testUrl =
      kDebugMode ? String.fromEnvironment('AURA_MODEL_URL') : '';

  static const String modelUrl = _testUrl != ''
      ? _testUrl
      : 'https://huggingface.co/${AndroidModelSpec.repository}/resolve/'
          '${AndroidModelSpec.revision}/${AndroidModelSpec.fileName}';

  final MethodChannel _channel;

  const AndroidModelManager({
    MethodChannel channel = const MethodChannel('aura/model'),
  }) : _channel = channel;

  Future<AndroidModelStatus> status() async => AndroidModelStatus.fromMap(
      await _invoke<Map<Object?, Object?>>('status') ?? const {});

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
        'download' => 'Il server non ha fornito il file previsto.',
        _ => 'Operazione non riuscita.',
      };

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? extra]) =>
      _channel.invokeMethod<T>(method, {
        'url': modelUrl,
        'fileName': AndroidModelSpec.fileName,
        'sizeBytes': AndroidModelSpec.sizeBytes,
        'sha256': AndroidModelSpec.sha256,
        ...?extra,
      });
}
