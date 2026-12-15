import 'package:aura_core/aura_core.dart';

import '../../../main.dart';
import '../../screens/app_startup_gate.dart';
import '../../state_management/game_controller_notifier.dart';
import 'android_inference_bridge.dart';

/// Backend dichiarato nei replay delle partite giocate su Android.
const String androidRuntimeBackend = 'android_litert_lm';

/// Composition root Android: cartella dati dell'app, motori del telefono e nessuna
/// ricerca di `llama-server` o della configurazione desktop.
Future<AuraApp> createAndroidApp({AndroidInferenceBridge? bridge}) async {
  final engine = bridge ?? AndroidInferenceBridge();
  final dataDirectory = await engine.dataDirectory();
  final notifier = GameControllerNotifier(
    initialState: GameState.initial(
      sessionId: 'app-session-${DateTime.now().millisecondsSinceEpoch}',
      aiIdentityId: 'panopticon',
      targetObjectiveId: 'containment_grid_override',
    ),
    bridge: engine,
    customStoragePath: dataDirectory,
    onDispose: engine.unload,
  );
  return AuraApp(
    notifier: notifier,
    initialStartupDestination: StartupDestination.boot,
    engineLabel: 'GEMINI NANO + GEMMA 4 E4B (GPU)',
    initializeModels: () => startAndroidEngines(
      engine: engine,
      notifier: notifier,
      modelPath: '$dataDirectory/models/${AndroidModelSpec.fileName}',
    ),
  );
}

/// Carica i motori e li collega al gioco.
///
/// Ogni fallimento si propaga: l'avvio mostra l'errore e offre di riprovare,
/// senza mai ripiegare di nascosto sul motore a regole.
Future<ModelInitializationResult> startAndroidEngines({
  required AndroidInferenceBridge engine,
  required GameControllerNotifier notifier,
  required String modelPath,
}) async {
  final status = await engine.load(modelPath: modelPath);
  final result = await notifier.initializeModels();
  if (result.status != ModelInitializationStatus.online) {
    throw StateError('Configurazione di gioco non leggibile.');
  }

  const actorId = AndroidInferenceBridge.e4bModelId;
  final usesNano = status.evaluatorReady;
  final evaluatorId = usesNano ? AndroidInferenceBridge.nanoModelId : actorId;
  final profile = usesNano ? 'Gemini Nano + Gemma 4 E4B' : 'Gemma 4 E4B';
  notifier.attachEmbeddedRuntime(
    actorModelId: actorId,
    evaluatorModelId: evaluatorId,
    profile: profile,
    provenance: SessionProvenanceFactory.fromRuntimeObservation(
      sessionId: notifier.logger.sessionId,
      datasetSource: SessionProvenanceFactory.defaultDatasetSource,
      runtimeBackend: androidRuntimeBackend,
      runtimeAcceleration: 'gpu',
      llamaCppBuild: 'unknown',
      actorModelId: '${AndroidModelSpec.repository}/'
          '${AndroidModelSpec.fileName}@${AndroidModelSpec.revision}',
      actorModelSha256: AndroidModelSpec.sha256,
      actorQuantization: 'unknown',
      actorContextSize: status.contextTokens,
      // Nano è aggiornato da Google: versione, impronta e contesto non sono noti.
      evaluatorModelId: usesNano
          ? evaluatorId
          : '${AndroidModelSpec.repository}/'
              '${AndroidModelSpec.fileName}@${AndroidModelSpec.revision}',
      evaluatorModelSha256: usesNano ? '' : AndroidModelSpec.sha256,
      evaluatorQuantization: 'unknown',
      evaluatorContextSize: usesNano ? 0 : status.contextTokens,
      appVersion: SessionProvenanceFactory.defaultAppVersion,
    ),
  );
  return ModelInitializationResult(
    status: ModelInitializationStatus.online,
    activeProfile: profile,
  );
}
