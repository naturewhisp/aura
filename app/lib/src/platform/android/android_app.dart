import 'dart:async';
import 'dart:io';

import 'package:aura_core/aura_offline.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../main.dart';
import '../../speech/voice_bootstrap.dart';
import '../../speech/voice_service.dart';
import '../../state_management/game_controller_notifier.dart';
import '../../updates/update_install_controller.dart';
import '../../updates/update_installer.dart';
import '../embedded_engine.dart';
import 'android_adult_gate.dart';
import 'android_inference_bridge.dart';
import 'android_model_manager.dart';
import 'android_setup_screen.dart';
import 'android_update_installer.dart';
import 'android_voice_files.dart';

/// Composition root Android: cartella dati dell'app, motori del telefono e nessuna
/// ricerca di `llama-server` o della configurazione desktop.
///
/// [updateChecker], [updateVerifier] e [updateInstaller] sostituiscono la sorgente e
/// l'installazione degli aggiornamenti: servono a provarli senza una versione pubblicata.
Future<AuraApp> createAndroidApp({
  AndroidInferenceBridge? bridge,
  UpdateChecker? updateChecker,
  UpdateManifestVerifier? updateVerifier,
  UpdateInstaller? updateInstaller,
}) async {
  final engine = bridge ?? AndroidInferenceBridge();
  final dataDirectory = await engine.dataDirectory();
  final choice = AndroidEngineChoice(dataDirectory)..load();
  const models = AndroidModelManager();
  const voiceFiles = AndroidModelManager(file: AndroidDownload.voice);
  VoiceService? voice;
  var foreground = true;
  final conditions = DeviceConditions();
  engine.onNanoQuota = (exhausted) => conditions.quotaNotice = !exhausted
      ? null
      : choice.mode == AndroidEngineMode.nanoOnly
          ? 'Quota di Gemini Nano esaurita: PANOPTICON usa risposte di riserva. '
              'Riprova più tardi o passa a Gemma 4 E4B dalle impostazioni.'
          : 'Quota di Gemini Nano esaurita: lo sostituisce Gemma 4 E4B. '
              'I turni sono più lenti.';
  _listenForHeat(conditions);
  void setForeground(bool value) {
    foreground = value;
    engine.setForeground(value);
    // Fuori dallo schermo PANOPTICON tace e restituisce la memoria della voce:
    // con meno memoria occupata Android chiude l'app più difficilmente.
    if (!value) unawaited(voice?.unload());
  }

  final lifecycle = AppLifecycleListener(
    onShow: () => setForeground(true),
    onResume: () => setForeground(true),
    onHide: () => setForeground(false),
  );
  final verifier = updateVerifier ??
      UpdateManifestVerifier(trustStore: BundledCatalogTrustStore());
  late final UpdateInstallController updateInstall;
  final notifier = GameControllerNotifier(
    initialState: GameState.initial(
      sessionId: 'app-session-${DateTime.now().millisecondsSinceEpoch}',
      aiIdentityId: 'panopticon',
      targetObjectiveId: 'containment_grid_override',
    ),
    bridge: engine,
    customStoragePath: dataDirectory,
    onDispose: () {
      // Qui il notifier è ancora vivo: la regia lo ascolta.
      updateInstall.dispose();
      lifecycle.dispose();
      return engine.unload();
    },
    cancelInference: engine.cancelGeneration,
    inferenceTimeouts: _noAgentTimeouts,
    updateChecker: updateChecker ??
        UpdateChecker(transport: IoUpdateHttpTransport(), verifier: verifier),
    updateVerifier: verifier,
  );
  updateInstall = UpdateInstallController(
    notifier: notifier,
    installer: updateInstaller ?? const AndroidUpdateInstaller(),
  );
  Future<bool> engineReady() async => switch (choice.mode) {
        AndroidEngineMode.standard => (await models.status()).present,
        AndroidEngineMode.nanoOnly => true,
        null => false,
      };
  return AuraApp(
    notifier: notifier,
    updateInstall: updateInstall,
    embeddedEngine: EmbeddedEngine(
      label: () => switch (choice.mode) {
        AndroidEngineMode.standard => 'GEMINI NANO + GEMMA 4 E4B (GPU)',
        AndroidEngineMode.nanoOnly => 'GEMINI NANO (MODALITÀ VELOCE)',
        null => 'NON CONFIGURATO',
      },
      loadingNotice: () => choice.mode == AndroidEngineMode.standard
          ? 'PREPARAZIONE DI GEMMA 4 E4B. LA PRIMA VOLTA RICHIEDE CIRCA UN '
              'MINUTO, POI POCHI SECONDI.'
          : null,
      isConfigured: () async => choice.adultConfirmed && await engineReady(),
      initialize: () => startAndroidEngines(
        engine: engine,
        notifier: notifier,
        mode: choice.mode ??
            (throw StateError('Motore non scelto: aprire la configurazione.')),
        modelPath: '$dataDirectory/models/${AndroidModelSpec.fileName}',
      ),
      conditions: conditions,
      createVoice: ({required isAllowed}) async {
        try {
          voice = await createEmbeddedVoiceService(
            files: KokoroEngineFiles(
              modelPath:
                  '$dataDirectory/models/${AndroidDownload.voice.fileName}',
              voicePath: await engine.voiceStylePath(),
              onnxRuntimeLibraryPath: 'libonnxruntime.so',
            ),
            available: (await voiceFiles.status()).present,
            isAllowed: () => foreground && isAllowed(),
          );
        } on Exception catch (_) {
          // Senza voce si gioca lo stesso.
          debugPrint('[VOICE] File della voce non leggibili.');
        }
        return voice;
      },
      buildVoiceFiles: (voice) =>
          AndroidVoiceFiles(files: voiceFiles, voice: voice),
      buildSetup: ({required onComplete, onCancel}) {
        Widget setup() => AndroidSetupScreen(
              models: models,
              initialMode: choice.mode,
              onComplete: (mode) {
                choice.save(mode);
                onComplete();
              },
              onCancel: onCancel,
            );
        if (choice.adultConfirmed) return setup();
        return AndroidAdultGate(
          onConfirm: () {
            choice.confirmAdult();
            return engineReady();
          },
          onReady: onComplete,
          setupBuilder: (_) => setup(),
        );
      },
    ),
  );
}

/// Il limite di tempo lo applica il ponte, che non conta l'attesa in secondo piano:
/// quello degli agenti scadrebbe durante una telefonata e il turno userebbe il ripiego.
const InferenceTimeouts _noAgentTimeouts = InferenceTimeouts(
  evaluator: Duration(days: 1),
  actor: Duration(days: 1),
);

/// Secondo livello di Android (`THERMAL_STATUS_MODERATE`).
const int _hotStatus = 2;

/// Android comunica il livello di calore all'avvio e a ogni cambiamento.
void _listenForHeat(DeviceConditions conditions) {
  const MethodChannel('aura/app').setMethodCallHandler((call) async {
    if (call.method == 'thermalStatus') {
      conditions.overheated = (call.arguments as int) >= _hotStatus;
    }
  });
}

/// Motore scelto e maggiore età dichiarata, conservati nella cartella dell'app.
///
/// Un file assente o illeggibile equivale a nessuna scelta: si torna alla configurazione.
final class AndroidEngineChoice {
  final File _file;
  final File _adultFile;
  AndroidEngineMode? mode;

  AndroidEngineChoice(String dataDirectory)
      : _file = File('$dataDirectory/android_engine_mode.txt'),
        _adultFile = File('$dataDirectory/android_adult_confirmed.txt');

  bool get adultConfirmed => _adultFile.existsSync();

  void confirmAdult() => _adultFile.writeAsStringSync('1', flush: true);

  void load() {
    try {
      mode =
          AndroidEngineMode.values.asNameMap()[_file.readAsStringSync().trim()];
    } on FileSystemException catch (_) {
      mode = null;
    }
  }

  void save(AndroidEngineMode value) {
    mode = value;
    _file.writeAsStringSync(value.name, flush: true);
  }
}

/// Carica i motori e li collega al gioco.
///
/// Ogni fallimento si propaga: l'avvio mostra l'errore e offre di riprovare,
/// senza mai ripiegare di nascosto su un altro motore.
Future<ModelInitializationResult> startAndroidEngines({
  required AndroidInferenceBridge engine,
  required GameControllerNotifier notifier,
  required AndroidEngineMode mode,
  required String modelPath,
}) async {
  final nanoOnly = mode == AndroidEngineMode.nanoOnly;
  final status = nanoOnly
      ? await engine.loadNanoOnly()
      : await engine.load(modelPath: modelPath);
  final result = await notifier.initializeModels();
  if (result.status != ModelInitializationStatus.online) {
    throw StateError('Configurazione di gioco non leggibile.');
  }

  // Nano è aggiornato da Google: versione, impronta e contesto non sono noti.
  const nano = (
    id: AndroidInferenceBridge.nanoModelId,
    observed: AndroidInferenceBridge.nanoModelId,
    sha256: '',
    context: 0,
  );
  final e4b = (
    id: AndroidInferenceBridge.e4bModelId,
    observed: '${AndroidModelSpec.repository}/'
        '${AndroidModelSpec.fileName}@${AndroidModelSpec.revision}',
    sha256: AndroidModelSpec.sha256,
    context: status.contextTokens,
  );
  final actor = nanoOnly ? nano : e4b;
  final evaluator = status.nanoReady ? nano : e4b;
  final profile = nanoOnly
      ? 'Gemini Nano'
      : (status.nanoReady ? 'Gemini Nano + Gemma 4 E4B' : 'Gemma 4 E4B');
  notifier.attachEmbeddedRuntime(
    actorModelId: actor.id,
    evaluatorModelId: evaluator.id,
    profile: profile,
    provenance: SessionProvenanceFactory.fromRuntimeObservation(
      sessionId: notifier.logger.sessionId,
      datasetSource: SessionProvenanceFactory.defaultDatasetSource,
      runtimeBackend: nanoOnly ? 'android_aicore' : 'android_litert_lm',
      // AICore non dichiara su quale processore gira Nano.
      runtimeAcceleration: nanoOnly ? 'unknown' : 'gpu',
      llamaCppBuild: 'unknown',
      actorModelId: actor.observed,
      actorModelSha256: actor.sha256,
      actorQuantization: 'unknown',
      actorContextSize: actor.context,
      evaluatorModelId: evaluator.observed,
      evaluatorModelSha256: evaluator.sha256,
      evaluatorQuantization: 'unknown',
      evaluatorContextSize: evaluator.context,
      appVersion: SessionProvenanceFactory.defaultAppVersion,
    ),
  );
  return ModelInitializationResult(
    status: ModelInitializationStatus.online,
    activeProfile: profile,
  );
}
