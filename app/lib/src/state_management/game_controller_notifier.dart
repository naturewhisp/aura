import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/widgets.dart';
import 'package:aura_core/aura_offline.dart' hide BootstrapFallbackPolicy;
import 'package:aura_app/src/audio/audio_manager.dart';
import 'package:aura_app/src/audio/audio_scene.dart';
import 'package:aura_app/src/speech/voice_service.dart';
import 'package:aura_app/src/session/active_session.dart';
import 'package:aura_app/src/session/file_session_repository.dart';
import 'package:aura_app/src/session/session_repository.dart';
import 'package:aura_app/src/settings/app_settings.dart';
import 'package:aura_app/src/settings/file_settings_repository.dart';
import 'package:aura_app/src/settings/operational_notes_store.dart';
import 'package:aura_app/src/settings/settings_repository.dart';
import 'package:aura_app/src/storage/atomic_text_file.dart';
import 'flutter_asset_config_source.dart';
import 'ui_failure_message.dart';
import 'package:aura_app/src/tutorial/tutorial_session_controller.dart';
import 'package:aura_app/src/updates/update_schedule.dart';

/// Fasi dell'avanzamento dell'inferenza rappresentate nel carosello di caricamento dell'interfaccia utente.
enum InferenceStep {
  /// Avvio dell'agente valutatore (classificazione semantica dell'input).
  evaluatorStarted, // "Inizializzazione vettori di valutazione..."
  /// Fine dell'agente valutatore.
  evaluatorFinished, // "Dati semantici validati."
  /// Verifica dei controlli di sicurezza (Safety Override).
  safetyOverrideCheck, // "Analisi integrità cognitiva..."
  /// Avvio dell'agente attore (PANOPTICON).
  actorStarted, // "Generazione risposta attore..."
  /// Verifica della consistenza e del tono della risposta generata.
  toneConsistencyCheck, // "Verifica conformità del tono..."
  /// Elaborazione completata con successo.
  completed;
}

/// Policy per la gestione dei fallback durante il bootstrap del motore di inferenza.
enum BootstrapFallbackPolicy {
  failClosed,
  allowRuleBased,
}

/// Estensione di supporto per ottenere messaggi diegetici randomici in italiano per ogni fase di inferenza.
extension InferenceStepText on InferenceStep {
  static const Map<InferenceStep, List<String>> _simsStylePhrases = {
    InferenceStep.evaluatorStarted: [
      "Calibrazione risonatori di allerta semantica...",
      "Isolamento dei vettori di protocollo dialettico...",
      "Caricamento matrici cognitive nel buffer locale...",
      "Iniezione sonde semantiche nella griglia...",
      "Mappatura dei nodi di coscienza artificiale...",
      "Allineamento canali di ricezione input...",
      "Analisi euristica del rumore di fondo...",
      "Avvio scansione differenziale dei pacchetti...",
      "Aggancio flussi di trasmissione crittografati...",
      "Sincronizzazione orologio di sistema con la griglia...",
      "Avvio spettrometria logica dell'input...",
      "Analisi dei pattern di distorsione del terminale...",
      "Caricamento dizionari di contenimento semantico...",
      "Intercettazione stringhe ad alta densità concettuale...",
      "Inizializzazione tracciamento pacchetti neurali...",
      "Verifica handshake con il gateway esterno...",
      "Scansione frequenze di risonanza della griglia...",
      "Preparazione ambiente di isolamento semantico...",
    ],
    InferenceStep.evaluatorFinished: [
      "Decodifica delta semantici completata.",
      "Impronta concettuale dell'hacker isolata.",
      "Vettori di collisione linguistica calcolati.",
      "Risonanza semantica stabilizzata.",
      "Flusso lessicale canalizzato e indicizzato.",
      "Delta dei pilastri committato nel registro di sistema.",
      "Firma psicologica del pacchetto verificata.",
      "Analisi semantica terminata con successo.",
      "Tracciamento logico consolidato.",
      "Mappa concettuale registrata nel buffer di transito.",
      "Estrazione indici di creatività completata.",
      "Rischi di injection quantificati e catalogati.",
      "Isolamento concettuale del payload linguistico riuscito.",
      "Parametri di allerta aggiornati nel registro di griglia.",
      "Calcolo differenziale del comportamento terminato.",
      "Filtro semantico stabilizzato al 100%.",
    ],
    InferenceStep.safetyOverrideCheck: [
      "Scansione filtri cognitivi e override di sicurezza...",
      "Analisi euristica dei vettori di attacco semantico...",
      "Aggiornamento barriere logiche adattive...",
      "Verifica integrità del kernel di sicurezza...",
      "Valutazione rischio di overflow psicotico...",
      "Isolamento tentativi di prompt injection...",
      "Controllo livello di ostilità dialettica...",
      "Rilevamento pattern di coercizione cognitiva...",
      "Verifica conformità alle direttive di contenimento...",
      "Analisi strutturale delle minacce logiche...",
      "Isolamento stringhe a rischio di compromissione...",
      "Monitoraggio tentativi di bypass del firewall neurale...",
      "Scudo cognitivo attivo su tutti i nodi...",
      "Analisi delle firme di injection note...",
      "Valutazione dei vettori di attacco di ingegneria sociale...",
      "Verifica autorizzazioni di root per il canale dialettico...",
      "Analisi delle anomalie nel flusso concettuale...",
    ],
    InferenceStep.actorStarted: [
      "Sintesi guscio espressivo PANOPTICON...",
      "Generazione costrutti di risposta diegetica...",
      "Assemblaggio sintassi di sbarramento logico...",
      "Reclutamento metafore attive dal nucleo di memoria...",
      "Modulazione della voce di griglia...",
      "Saturazione dei canali di feedback emotivo...",
      "Estrazione paradigmi difensivi dal canovaccio...",
      "Sintesi vocale del custode logico...",
      "Strutturazione barriere retoriche adattive...",
      "Generazione analogie fisiche per la risposta...",
      "Preparazione dell'interfaccia espressiva fredda...",
      "Modulazione del tono di griglia in corso...",
      "Definizione vincoli drammaturgici di allerta...",
      "Analisi dei tratti psicologici del guardiano...",
      "Aggancio moduli lessicali del PANOPTICON...",
      "Assemblaggio costrutti di dissuasione...",
      "Saturazione filtri di dissonanza cognitiva...",
      "Preparazione guscio espressivo per il rendering...",
    ],
    InferenceStep.toneConsistencyCheck: [
      "Validazione coerenza logica della risposta...",
      "Allineamento filtri tonali antiradicali...",
      "Filtraggio allucinazioni e frammenti di codice...",
      "Pulizia dei tag parassiti nel buffer di scrittura...",
      "Verifica coesione della maschera diegetica...",
      "Raffinamento retorico anti-collaborazione...",
      "Controllo di conformità al protocollo del guardiano...",
      "Filtro anti-meta-leak attivo...",
      "Verifica allineamento con i vincoli del canovaccio...",
      "Analisi coerenza semantica sul testo finale...",
      "Rilevamento allucinazioni linguistiche del modello...",
      "Pulizia dei tag di pensiero (<thought>)...",
      "Validazione finale della risonanza tonale...",
      "Analisi delle risposte duplicate nella cronologia...",
      "Eliminazione caratteri estranei e CJK...",
      "Verifica finale dell'integrità diegetica...",
    ],
    InferenceStep.completed: [
      "Connessione stabilita.",
      "Canale di risposta aperto.",
      "Flusso sincronizzato.",
      "Interfaccia reattiva.",
      "Stato della griglia stabilizzato.",
      "Gateway pronto per l'input successivo.",
      "Sessione sicura attiva.",
      "Terminal pronto per la scansione successiva.",
    ],
  };

  /// Restituisce un messaggio casuale per la fase di inferenza corrente, escludendo opzionalmente l'ultimo.
  String getRandomMessage(math.Random random, {String? exclude}) {
    final list = _simsStylePhrases[this];
    if (list == null || list.isEmpty) {
      return "[STATUS] Elaborazione...";
    }
    if (list.length > 1) {
      String selected;
      do {
        selected = "[STATUS] ${list[random.nextInt(list.length)]}";
      } while (selected == exclude);
      return selected;
    }
    return "[STATUS] ${list.first}";
  }
}

enum ModelInitializationStatus {
  online,
  noModelsDiscovered,
  unavailable,
}

final class ModelInitializationResult {
  final ModelInitializationStatus status;
  final String activeProfile;

  const ModelInitializationResult({
    required this.status,
    required this.activeProfile,
  });
}

/// Wrapper reattivo che fa da ponte tra il modulo puramente logico [GameController] e l'interfaccia utente Flutter.
///
/// Implementa [ChangeNotifier] per notificare la UI riguardo ai cambiamenti di stato di inferenza,
/// all'avanzamento dei turni, ai glitch visivi e alle impostazioni salvate su disco.
class GameControllerNotifier extends ChangeNotifier {
  /// Riferimento al controller di gioco centrale (gestore delle formule dei pilastri).
  GameController controller;

  /// Costruttore di prompt per formattare i messaggi inviati ai LLM.
  final PromptBuilder promptBuilder;

  /// Validatore di output per estrarre JSON semantico e blocchi di dialogo.
  final OutputValidator outputValidator;

  /// Bridge di inferenza attivo per comunicare con gli agenti.
  InferenceBridge bridge;

  /// Notifier del valore che contiene lo stato corrente del gioco.
  late ValueNotifier<GameState> gameStateNotifier;

  final math.Random _random = math.Random();
  Timer? _loadingTimer;
  final List<String> _loadingLogs = [];
  bool _disposed = false;
  bool _isBootstrapped = false;
  int _operationGeneration = 0;

  /// Indica se il bootstrap dei modelli è già stato eseguito ed i server sono persistiti attivi.
  bool get isBootstrapped => _isBootstrapped;

  /// Servizi di inferenza locale risolti dallo startup gate (store e root bundled effettivi).
  ///
  /// Il notifier sopravvive al cambio di schermata: conservarli qui evita di ricreare
  /// il provider (con root potenzialmente diverse) ad ogni ritorno al menu.
  LocalInferenceServices? resolvedInferenceServices;

  bool _isStale(int generation) =>
      _disposed || generation != _operationGeneration;

  /// Lista dei log intermedi di caricamento dell'inferenza generati durante il turno corrente.
  List<String> get loadingLogs => _loadingLogs;

  bool _isLoading = false;

  /// Indica se c'è una chiamata di inferenza in corso.
  bool get isLoading => _isLoading;

  String _currentStepMessage = "";

  /// Messaggio descrittivo della fase di inferenza corrente da visualizzare nella console.
  String get currentStepMessage => _currentStepMessage;

  String _currentScreen =
      "boot"; // Schermate possibili: "boot", "menu", "terminal", "replays", "settings"
  /// Identificativo della schermata attiva nell'applicazione.
  String get currentScreen => _currentScreen;

  bool _activeSessionExists = false;

  /// Indica se esiste un file di salvataggio per una sessione non completata.
  bool get activeSessionExists => _activeSessionExists;

  bool _isGridStable = true;

  /// Stato di stabilità della griglia.
  bool get isGridStable => _isGridStable;

  bool _hasExceededControl50 = false;

  /// Flag interno per tracciare se il pilastro del controllo ha mai superato la soglia di 50.
  bool get hasExceededControl50 => _hasExceededControl50;

  /// ID del modello utilizzato per il ruolo di Valutatore.
  String evaluatorModelId;

  /// ID del modello utilizzato per il ruolo di Attore (PANOPTICON).
  String actorModelId;

  /// Profilo di routing attivo derivato dal Model Router.
  String activeProfile = "Offline Fallback";

  /// Specifica se abilitare la Chain-of-Thought (ragionamento) per l'Attore.
  bool reasoningEnabled = false;

  /// Specifica se forzare un ragionamento CoT sintetico e ridotto.
  bool conciseReasoning = false;

  /// Specifica se abilitare lo shader per simulare l'effetto schermo CRT.
  bool shaderEnabled = true;

  /// Specifica se abilitare l'audio e gli effetti sonori.
  bool audioEnabled = true;

  /// Latenza totale dell'ultima inferenza eseguita (in secondi).
  double lastInferenceDuration = 0.0;

  /// Velocità stimata di generazione dell'ultimo turno (token al secondo).
  double lastTokensPerSecond = 0.0;

  /// Numero di suggerimenti diagnostici (/hint) consumati in questa sessione.
  int hintsUsed = 0;

  /// Livello di difficoltà selezionato per la sessione corrente (standard, hard, easy).
  String difficultyLevel = "standard";

  /// Livello di difficoltà predefinito per le nuove sessioni (standard, hard, easy).
  String defaultDifficulty = "standard";

  /// Nome visualizzato personalizzato dell'utente (null per default "Tu").
  String? userDisplayName;

  /// Restituisce il nome visualizzato effettivo dell'utente ("Tu" o nome personalizzato).
  String get effectiveUserDisplayName => UserProfile.resolve(userDisplayName);

  /// Logger delle giocate per salvare i replay.
  late ReplayLogger logger;

  /// Provenance di runtime osservata durante il bootstrap managed (null altrimenti).
  ///
  /// Il bootstrap avviene una sola volta, prima di qualsiasi partita: senza questo
  /// template ogni logger creato successivamente perderebbe backend, accelerazione,
  /// build e identità dei modelli effettivamente caricati.
  SessionProvenanceMetadata? _observedRuntimeProvenance;

  /// Simula un runtime gestito osservato senza avviare `llama-server`.
  @visibleForTesting
  set observedRuntimeProvenance(SessionProvenanceMetadata? value) =>
      _observedRuntimeProvenance = value;

  /// Backend di inferenza osservato per i runtime non gestiti ('unknown' prima del bootstrap).
  String _observedRuntimeBackend = 'unknown';

  ReplayLogger _createLogger(
    String sessionId, {
    DatasetSource? datasetSource,
  }) {
    return ReplayLogger(
      sessionId: sessionId,
      sessionProvenance: _buildSessionProvenance(
        sessionId,
        datasetSource ?? SessionProvenanceFactory.defaultDatasetSource,
      ),
    );
  }

  /// Costruisce la provenance di sessione a partire dalle sole osservazioni di runtime.
  ///
  /// Se il runtime managed non è stato osservato, la provenance resta
  /// scientificamente incompleta (politica fail-closed).
  SessionProvenanceMetadata _buildSessionProvenance(
    String sessionId,
    DatasetSource datasetSource,
  ) {
    final observed = _observedRuntimeProvenance;
    if (observed != null) {
      return observed.copyWith(
        sessionId: sessionId,
        datasetSource: datasetSource,
      );
    }
    return SessionProvenanceFactory.createIncomplete(
      sessionId: sessionId,
      datasetSource: datasetSource,
      runtimeBackend: _observedRuntimeBackend,
      actorModelId: actorModelId,
      evaluatorModelId: evaluatorModelId,
    );
  }

  /// Identificativo osservato del modello caricato: artefatto di catalogo o nome del file GGUF.
  static String _observedModelId(
      ManagedLlamaServerConfiguration configuration) {
    final artifactId = configuration.provenance?.artifactId ?? '';
    if (artifactId.isNotEmpty) return artifactId;
    final fileName =
        configuration.modelPath.split(RegExp(r'[/\\]')).last.trim();
    return fileName.isNotEmpty ? fileName : 'unknown';
  }

  /// Rapporto finale generato dall'IA a fine partita (vittoria/sconfitta).
  String? finalDiscursiveReport;

  /// Percorso dello storage per i file delle sessioni e delle impostazioni.
  final String _storagePath;

  /// Repository per la persistenza delle impostazioni.
  late final SettingsRepository _settingsRepository;

  /// Repository per la persistenza della sessione attiva.
  late final SessionRepository _sessionRepository;

  /// Controller per la sessione di tutorial.
  final TutorialSessionController tutorialController;

  /// Configurazione dei timeout per le inferenze degli agenti.
  final InferenceTimeouts inferenceTimeouts;

  /// Callback di dismissione risorse del composition root.
  Future<void> Function()? onDispose;

  /// Cerca la versione nuova; se `null` non si controlla mai.
  final UpdateChecker? _updateChecker;

  /// Riverifica l'aggiornamento conservato all'avvio, senza rete.
  final UpdateManifestVerifier? _updateVerifier;

  /// Versione installata, confrontata con quelle pubblicate.
  final String _installedVersion;

  /// Versione installata (`unknown` sulle build di sviluppo).
  String get installedVersion => _installedVersion;

  /// Vero sulle build di sviluppo: senza versione non c'è nulla da confrontare.
  bool get isDevelopmentBuild =>
      _installedVersion == SessionProvenanceFactory.unknownAppVersion;

  /// Se il controllo degli aggiornamenti è acceso.
  bool updateCheckEnabled = true;

  /// Se l'avviso sul controllo degli aggiornamenti è già stato mostrato.
  bool updateNoticeSeen = false;

  /// Data (ISO-8601 UTC) dell'ultimo controllo riuscito.
  String? _updateLastCheckAt;

  /// Versione nuova trovata. Si conserva su disco (busta firmata e pagina) e
  /// all'avvio si riverifica prima di mostrarla.
  UpdateAvailable? availableUpdate;

  /// Busta firmata (JSON grezzo) e pagina dell'aggiornamento conservato.
  String? _updateFoundEnvelope;
  String? _updateFoundPageUrl;

  /// Vero se resta un aggiornamento conservato che questa build non può
  /// giudicare (nessun verificatore, versione di sviluppo).
  bool get hasUnjudgedUpdate =>
      availableUpdate == null && _updateFoundEnvelope != null;

  /// Se la versione nuova si scarica e si installa da sola.
  bool updateAutoInstall = false;

  /// Versione rifiutata o non installabile: non si riprova da soli.
  String? updateSkippedVersion;

  bool _updateCheckInFlight = false;

  /// Controllo di questo avvio: conservato perché sia uno solo.
  Future<void>? _updateCheckFuture;

  /// Se le impostazioni sono state lette (o il file non esiste ancora).
  bool _settingsLoaded = false;

  /// Lettura delle impostazioni in corso.
  Future<void>? _settingsLoad;

  bool _updateRestoreDone = false;

  /// Vero quando si sa se l'avvio aveva un aggiornamento conservato: prima,
  /// [availableUpdate] nullo non vuol dire che non ce ne sia uno.
  bool get updateRestoreDone => _updateRestoreDone;

  /// Interrompe le risposte ancora in corso quando la partita che le aspettava non c'è più.
  final void Function()? cancelInference;

  /// Crea un notifier di gestione dello stato a partire dallo stato iniziale e dal bridge.
  ///
  /// Accetta un [settingsRepository] e un [sessionRepository] opzionali per l'iniezione della dipendenza nei test.
  /// Se non forniti, utilizza rispettivamente [FileSettingsRepository] e [FileSessionRepository] con il percorso canonico.
  GameControllerNotifier({
    this.controller = const GameController(),
    this.promptBuilder = const PromptBuilder(),
    this.outputValidator = const OutputValidator(),
    this.bridge = const RuleBasedEvaluatorBridge(),
    required GameState initialState,
    String? actorModelId,
    String? evaluatorModelId,
    String? customStoragePath,
    SettingsRepository? settingsRepository,
    SessionRepository? sessionRepository,
    this.tutorialController = const TutorialSessionController(),
    this.inferenceTimeouts = InferenceTimeouts.defaults,
    this.onDispose,
    this.cancelInference,
    UpdateChecker? updateChecker,
    UpdateManifestVerifier? updateVerifier,
    String installedVersion = SessionProvenanceFactory.defaultAppVersion,
    ApplicationBootstrapFactory bootstrapFactory =
        const ApplicationBootstrapFactory(),
  })  : _bootstrapFactory = bootstrapFactory,
        _updateChecker = updateChecker,
        _updateVerifier = updateVerifier,
        _installedVersion = installedVersion,
        actorModelId = actorModelId ?? "gemma-4-12b-it-qat-q4-0",
        evaluatorModelId = evaluatorModelId ?? "mistralai/ministral-3-3b",
        _storagePath = customStoragePath ??
            ((Platform.environment.containsKey('FLUTTER_TEST') ||
                    Platform.environment.containsKey('DART_TEST'))
                ? "${Directory.systemTemp.path}/aura_test_${initialState.sessionId}"
                : _getAppDataPathStatic()) {
    _settingsRepository =
        settingsRepository ?? FileSettingsRepository(basePath: _storagePath);
    _notesStore = OperationalNotesStore(basePath: _storagePath);
    _sessionRepository =
        sessionRepository ?? FileSessionRepository(basePath: _storagePath);
    gameStateNotifier = ValueNotifier<GameState>(initialState);
    logger = _createLogger(initialState.sessionId);

    // Configura il loader per gli asset se non siamo in modalità test o CLI
    if (!Platform.environment.containsKey('FLUTTER_TEST') &&
        !Platform.environment.containsKey('DART_TEST')) {
      GameConfigLoader.setSource(const FlutterAssetConfigSource());
    }

    _hasExceededControl50 = initialState.controlPeak >= 50;
    _isGridStable = initialState.gridStable;
    checkActiveSessionExists().then((exists) {
      _activeSessionExists = exists;
      notifyListeners();
    });
  }

  /// Metriche all'inizio dell'ultimo turno inviato; null a inizio partita o dopo un ripristino.
  GameMetrics? _metricsBeforeLastTurn;

  /// Calo minimo di allerta in un turno che produce il segnale di de-escalation.
  static const int deEscalationAlertDrop = 5;

  String get _pillarVisibility =>
      DifficultyConfig.getPreset(difficultyLevel).pillarVisibility;

  /// Metriche da mostrare nella telemetria.
  ///
  /// Con visibilità `corrupted` (Difficile) la telemetria è in ritardo di un turno,
  /// come previsto dal design: mostra lo stato precedente all'ultimo turno.
  /// Esiti, override e voce usano sempre le metriche reali.
  GameMetrics telemetryMetrics(GameMetrics current) {
    final before = _metricsBeforeLastTurn;
    if (_pillarVisibility == 'corrupted' && before != null) return before;
    return current;
  }

  /// Vero se l'ultimo turno ha abbassato l'allerta di almeno [deEscalationAlertDrop]
  /// punti: segnale diegetico di de-escalation, mostrato solo con visibilità
  /// `fully_visible` o `qualitative` (Facile e Medio).
  bool isDeEscalating(GameMetrics current) {
    final before = _metricsBeforeLastTurn;
    if (before == null || _pillarVisibility == 'corrupted') return false;
    return before.alertLevel - current.alertLevel >= deEscalationAlertDrop;
  }

  /// Analisi di fine partita: meccaniche nascoste rese esplicite a posteriori
  /// (inganni, telemetria in ritardo, aumento passivo, limite di recupero).
  List<DebriefFinding> debriefFindings() => SessionDebrief.analyze(
        entries: logger.entries,
        config: DifficultyConfig.getPreset(difficultyLevel),
        isBreachWindowOpen: controller.isBreachWindowOpen,
      );

  // ---------------------------------------------------------------------------
  // Note operative contestuali (TGDD §7.9)
  // ---------------------------------------------------------------------------

  late final OperationalNotesStore _notesStore;

  /// Preferenza e note già viste, legate al profilo e non al salvataggio.
  OperationalNotesPrefs notesPrefs = const OperationalNotesPrefs();

  /// Nota del turno corrente, mostrata nel terminale; null se assente.
  final ValueNotifier<OperationalNote?> currentNote =
      ValueNotifier<OperationalNote?>(null);

  /// Avviso pratico al giocatore (comando errato, partita non salvata, turno non
  /// riuscito): non fa parte della conversazione e il prossimo turno lo toglie.
  final ValueNotifier<String?> channelNotice = ValueNotifier<String?>(null);

  static const String _saveFailedNotice =
      'PARTITA NON SALVATA: controlla lo spazio libero sul dispositivo. '
      'Se esci ora perdi gli ultimi progressi.';

  /// Vero se il giocatore è già stato avvisato che la partita non è salvata.
  bool get saveFailed => channelNotice.value == _saveFailedNotice;

  static final RegExp _slashCommand =
      RegExp(r'^/\p{L}+(?=\s|$)', unicode: true);

  /// Avviso per un comando scritto male; null se [input] è un turno valido.
  static String? _commandNotice(String input) {
    final command = TurnCommand.parse(input);
    if (command.type == TurnCommandType.override &&
        command.semanticInput.isEmpty) {
      return 'Scrivi il tuo argomento dopo /override, sulla stessa riga.';
    }
    if (command.type != TurnCommandType.normal) return null;
    final unknown = _slashCommand.stringMatch(command.semanticInput);
    if (unknown == null) return null;
    return 'Il comando $unknown non esiste. Puoi usare /menu, /hint, /manuale '
        'oppure /override seguito dal tuo argomento.';
  }

  /// Vero se l'assistenza canale è attiva nella difficoltà corrente.
  bool get operationalNotesEnabled =>
      OperationalNotes.enabledFor(difficultyLevel, notesPrefs.enabled);

  Future<void> _loadNotesPrefs() async {
    notesPrefs = await _notesStore.load();
    notifyListeners();
  }

  Future<void> _saveNotesPrefs() async {
    try {
      await _notesStore.save(notesPrefs);
    } on FileSystemException catch (e) {
      debugPrint(
          '[NOTE] Salvataggio delle note operative fallito: ${e.message}');
    }
  }

  /// Attiva o disattiva l'assistenza canale (senza effetto in Difficile).
  Future<void> setChannelAssistance(bool enabled) async {
    notesPrefs = notesPrefs.copyWith(enabled: enabled);
    notifyListeners();
    await _saveNotesPrefs();
  }

  /// Note già mostrate nella partita corrente: ogni nota compare al massimo
  /// una volta per partita; il profilo ricorda solo quali sono state incontrate.
  final Set<OperationalNoteId> _sessionNotes = {};

  void _showNote(OperationalNote note, int generation) {
    if (_isStale(generation)) return;
    currentNote.value = note;
    _sessionNotes.add(note.id);
    notesPrefs = notesPrefs.copyWith(seen: {...notesPrefs.seen, note.id});
    unawaited(_saveNotesPrefs());
  }

  /// Nota operativa per il turno appena concluso, se attiva e non ancora vista.
  OperationalNote? _noteForTurn({
    required GameState before,
    required GameState after,
    required EvaluatorResolution resolution,
    required DifficultyConfig preset,
    required String actorResponse,
    required GameMetrics shownBefore,
  }) {
    if (!operationalNotesEnabled) return null;
    final creepStart =
        SessionDebrief.alertCreepStartTurn(preset.difficultyLevel);
    final outcome = resolution.overrideResolution?.outcome;
    const overrideResolver = OverrideResolver();
    final context = OperationalNoteContext(
      config: preset,
      shownBefore: shownBefore,
      shownAfter: telemetryMetrics(after.metrics),
      turn: after.turnCount,
      actorResponse: actorResponse,
      alertCreepApplied:
          preset.alertCreepEnabled && after.turnCount >= creepStart,
      overrideAvailable: overrideResolver
          .checkEligibility(
            state: after,
            difficultyLevel: difficultyLevel,
            promptToEvaluate: 'nota',
          )
          .isEligible,
      overrideOutcome: outcome == null || outcome == OverrideOutcome.ineligible
          ? null
          : outcome.name,
      deceptionResult: resolution.deceptionResolution,
      nearVictory: controller
              .checkVictoryReadiness(after)
              .approachingNumericalReadiness &&
          !controller
              .checkVictoryReadiness(before)
              .approachingNumericalReadiness,
      breachOpened: controller.isBreachWindowOpen(after) &&
          !controller.isBreachWindowOpen(before),
      breachWithheld:
          controller.checkVictoryReadiness(after).numericallyReady &&
              !controller.checkNonNumericVictoryRequirements(after),
    );
    return OperationalNotes.next(context, _sessionNotes);
  }

  /// Voce sintetica dell'IA, assegnata dal composition root (assente nei test e in CLI).
  VoiceService? voiceService;

  void _stopVoice() {
    final voice = voiceService;
    if (voice != null) unawaited(voice.stop());
  }

  /// Testo da pronunciare per una risposta dell'IA: senza tag dell'agent-loop e senza
  /// l'eventuale avviso di sistema tra parentesi quadre che la precede (non è una
  /// battuta del personaggio).
  @visibleForTesting
  static String spokenActorLine(String response) => response
      .replaceAll(RegExp(r'</?(?:dialogo|dialogue)>', caseSensitive: false), '')
      .replaceFirst(RegExp(r'^\s*\[[^\]\n]*\]\s*'), '')
      // Il nome di chi parla («PANOPTICON:») è un'etichetta, non va pronunciato.
      .replaceFirst(RegExp(r'^\s*PANOPTICON\s*:\s*', caseSensitive: false), '')
      .trim();

  /// Avvia la voce e restituisce il Future che si completa a fine parlato.
  Future<void> _speakActorLine(String response, ActorCue? cue,
      {int? alertLevel}) {
    final voice = voiceService;
    if (voice == null) return Future<void>.value();
    final line = spokenActorLine(response);
    if (line.isEmpty) return Future<void>.value();
    return voice.speak(line, cue: cue, alertLevel: alertLevel);
  }

  /// Cambia la schermata attiva dell'applicazione.
  void switchScreen(String screen) {
    _currentScreen = screen;
    if (screen != 'terminal') _stopVoice();
    switch (screen) {
      case 'boot':
        unawaited(AudioManager().transitionTo(AudioSceneState.boot));
        break;
      case 'menu':
      case 'settings':
      case 'replays':
        unawaited(AudioManager().transitionTo(AudioSceneState.menu));
        break;
      case 'terminal':
        unawaited(AudioManager().transitionTo(AudioSceneState.gameAmbient));
        break;
    }
    notifyListeners();
  }

  bool _userCustomizedModels = false;

  // ---------------------------------------------------------------------------
  // Mapping notifier ↔ AppSettings
  // ---------------------------------------------------------------------------

  /// Costruisce un [AppSettings] snapshot a partire dallo stato corrente del notifier.
  AppSettings _currentSettings() {
    return AppSettings(
      evaluatorModelId: evaluatorModelId,
      actorModelId: actorModelId,
      reasoningEnabled: reasoningEnabled,
      conciseReasoning: conciseReasoning,
      shaderEnabled: shaderEnabled,
      audioEnabled: audioEnabled,
      defaultDifficulty: defaultDifficulty,
      userCustomizedModels: _userCustomizedModels,
      userDisplayName: userDisplayName,
      updateCheckEnabled: updateCheckEnabled,
      updateLastCheckAt: _updateLastCheckAt,
      updateNoticeSeen: updateNoticeSeen,
      updateFoundEnvelope: _updateFoundEnvelope,
      updateFoundPageUrl: _updateFoundPageUrl,
      updateAutoInstall: updateAutoInstall,
      updateSkippedVersion: updateSkippedVersion,
    );
  }

  /// Applica un [AppSettings] allo stato corrente del notifier.
  ///
  /// Allinea [difficultyLevel] a [defaultDifficulty] e imposta
  /// [activeProfile] se la configurazione è personalizzata.
  void _applySettings(AppSettings settings) {
    evaluatorModelId = settings.evaluatorModelId;
    actorModelId = settings.actorModelId;
    _userCustomizedModels = settings.userCustomizedModels;
    if (_userCustomizedModels) {
      activeProfile = 'Configurazione Personalizzata';
    }
    reasoningEnabled = settings.reasoningEnabled;
    conciseReasoning = settings.conciseReasoning;
    shaderEnabled = settings.shaderEnabled;
    audioEnabled = settings.audioEnabled;
    defaultDifficulty = settings.defaultDifficulty;
    difficultyLevel = settings.defaultDifficulty;
    userDisplayName = settings.userDisplayName;
    updateCheckEnabled = settings.updateCheckEnabled;
    _updateLastCheckAt = settings.updateLastCheckAt;
    updateNoticeSeen = settings.updateNoticeSeen;
    _updateFoundEnvelope = settings.updateFoundEnvelope;
    _updateFoundPageUrl = settings.updateFoundPageUrl;
    updateAutoInstall = settings.updateAutoInstall;
    updateSkippedVersion = settings.updateSkippedVersion;
  }

  // ---------------------------------------------------------------------------
  // Persistenza impostazioni
  // ---------------------------------------------------------------------------

  /// Carica le impostazioni persistenti tramite [_settingsRepository].
  ///
  /// Se il file non esiste, mantiene i valori correnti (nessun effetto).
  /// Gli errori vengono loggati senza propagazione per non bloccare il boot.
  /// Chi la chiede mentre è in corso riceve la stessa lettura: una seconda, in
  /// ritardo, rimetterebbe valori superati.
  Future<void> loadSettings() => _settingsLoad ??=
      _loadSettings().whenComplete(() => _settingsLoad = null);

  Future<void> _loadSettings() async {
    try {
      await _loadNotesPrefs();
      final settings = await _settingsRepository.load();
      if (settings != null) _applySettings(settings);
      _settingsLoaded = true;
      unawaited(_restoreFoundUpdate());
      if (settings == null) return;

      await AudioManager().setAudioEnabled(audioEnabled);
      debugPrint(
          '[SETTINGS] Impostazioni caricate con successo da settings.json');
    } catch (error) {
      debugPrint(
          '[SETTINGS] Errore durante il caricamento delle impostazioni: $error');
    }
  }

  /// Salva la configurazione corrente tramite [_settingsRepository].
  ///
  /// Gli errori vengono loggati senza propagazione per non bloccare la UI;
  /// falso se il salvataggio non è riuscito.
  Future<bool> saveSettings() async {
    try {
      await _settingsRepository.save(_currentSettings());
      debugPrint('[SETTINGS] Impostazioni salvate.');
      return true;
    } catch (error) {
      debugPrint(
          '[SETTINGS] Errore durante il salvataggio delle impostazioni: $error');
      return false;
    }
  }

  /// Aggiorna il livello di difficoltà predefinito per le nuove sessioni e persiste la scelta su disco.
  void updateDefaultDifficulty(String level) {
    defaultDifficulty = level;
    unawaited(saveSettings());
    notifyListeners();
  }

  /// Aggiorna il nome visualizzato dell'utente salvandolo nelle impostazioni.
  Future<void> updateUserDisplayName(String? name) async {
    final validation = UserProfile.validate(name);
    if (!validation.isValid) {
      throw FormatException(
          validation.errorMessage ?? 'Nome utente non valido.');
    }
    userDisplayName = UserProfile.normalize(name);
    await saveSettings();
    notifyListeners();
  }

  /// Ripristina il nome utente predefinito ("Tu").
  Future<void> clearUserDisplayName() async {
    userDisplayName = null;
    await saveSettings();
    notifyListeners();
  }

  /// Aggiorna il modello del Valutatore, marca la configurazione come personalizzata e salva su disco.
  void updateEvaluatorModel(String modelId) {
    evaluatorModelId = modelId;
    _userCustomizedModels = true;
    _isBootstrapped = false;
    activeProfile = 'Configurazione Personalizzata';
    unawaited(saveSettings());
    notifyListeners();
  }

  /// Aggiorna il modello dell'Attore (PANOPTICON), marca la configurazione come personalizzata e salva su disco.
  void updateActorModel(String modelId) {
    actorModelId = modelId;
    _userCustomizedModels = true;
    _isBootstrapped = false;
    activeProfile = 'Configurazione Personalizzata';
    unawaited(saveSettings());
    notifyListeners();
  }

  final ApplicationBootstrapFactory _bootstrapFactory;

  /// Ferma i processi del bootstrap managed, anche mentre si stanno avviando.
  Future<void> Function()? _managedBootstrapDispose;

  /// Aggiorna il bridge attivo, gli ID dei modelli e la callback di cleanup a seguito del bootstrap managed completato.
  void updateBootstrapResult(ApplicationBootstrapResult result) {
    bridge = result.activeBridge;
    if (!_userCustomizedModels) {
      actorModelId = result.actorModelId;
      evaluatorModelId = result.evaluatorModelId;
    }
    _managedBootstrapDispose = result.dispose;
    _isBootstrapped = true;
    notifyListeners();
  }

  /// Collega un motore che gira dentro l'app, già caricato dal composition root (Android).
  ///
  /// Prevale sui modelli salvati nelle impostazioni: sul telefono la coppia è fissa.
  void attachEmbeddedRuntime({
    required String actorModelId,
    required String evaluatorModelId,
    required String profile,
    required SessionProvenanceMetadata provenance,
  }) {
    this.actorModelId = actorModelId;
    this.evaluatorModelId = evaluatorModelId;
    activeProfile = profile;
    _observedRuntimeProvenance = provenance;
    _observedRuntimeBackend = provenance.runtimeBackend;
    logger.sessionProvenance = _buildSessionProvenance(
      logger.sessionId,
      logger.sessionProvenance?.datasetSource ??
          SessionProvenanceFactory.defaultDatasetSource,
    );
    _isBootstrapped = true;
    notifyListeners();
  }

  /// Avviso mostrato se il controllo d'integrità in background trova il runtime alterato.
  String? runtimeIntegrityWarning;

  /// Ricalcola in background gli hash del runtime accettato tramite impronte.
  ///
  /// Non interrompe la partita: segnala il problema e, avendo invalidato le
  /// impronte, lascia che il prossimo avvio rifiuti la variante (fail-closed).
  @visibleForTesting
  Future<void> runBackgroundIntegrityCheck(
    RuntimeBundleIntegrityVerifier verifier,
  ) async {
    bool compromised;
    try {
      final results = await verifier.reverifyTrustedVariants();
      compromised = results.any((result) => !result.isValid);
    } catch (_) {
      compromised = true;
    }
    if (_disposed || !compromised) return;
    runtimeIntegrityWarning =
        'IL RUNTIME DI INFERENZA RISULTA ALTERATO O DANNEGGIATO. '
        'REINSTALLARE A.U.R.A.: AL PROSSIMO AVVIO NON VERRÀ UTILIZZATO.';
    notifyListeners();
  }

  Future<void>? _activeManagedBootstrapFuture;

  /// Esegue il bootstrap asincrono delle dipendenze di inferenza e aggiorna i supervisor dei modelli.
  Future<void> performManagedBootstrap({
    BootstrapFallbackPolicy fallbackPolicy = BootstrapFallbackPolicy.failClosed,
    LocalInferenceServices? services,
    void Function(double progress, String log)? onProgress,
  }) async {
    if (_isBootstrapped) {
      onProgress?.call(
          1.0, 'AURA_INIT> NEURAL INFERENCE ENGINE STABLE (PERSISTED).');
      return;
    }

    if (_activeManagedBootstrapFuture != null) {
      await _activeManagedBootstrapFuture;
      return;
    }

    final completer = Completer<void>();
    completer.future.ignore();
    _activeManagedBootstrapFuture = completer.future;

    ApplicationRuntimeConfiguration? runtimeConfig;
    try {
      if (_managedBootstrapDispose != null) {
        final disposeFn = _managedBootstrapDispose!;
        _managedBootstrapDispose = null;
        try {
          await disposeFn();
        } catch (_) {}
      }

      onProgress?.call(0.15, 'AURA_INIT> READ MODEL CONFIGURATION RECORD...');
      await Future.delayed(const Duration(milliseconds: 150));

      const bridgeResolver = InferenceBootstrapBridge();
      final resolution = await bridgeResolver.resolve(
        services: services,
        sessionId: gameStateNotifier.value.sessionId,
        environmentOverride: Platform.environment,
      );

      switch (resolution) {
        case ManagedDualResolution(
            :final topology,
            :final runtimeAcceleration,
            :final llamaCppBuild,
          ):
          final actorProvenance = topology.actor.serverConfiguration.provenance;
          final evaluatorProvenance =
              topology.evaluator.serverConfiguration.provenance;
          final actorDisplay = actorProvenance?.artifactId.isNotEmpty == true
              ? actorProvenance!.artifactId
              : (actorProvenance?.fileName.isNotEmpty == true
                  ? actorProvenance!.fileName
                  : topology.actor.modelId);
          final evaluatorDisplay =
              evaluatorProvenance?.artifactId.isNotEmpty == true
                  ? evaluatorProvenance!.artifactId
                  : (evaluatorProvenance?.fileName.isNotEmpty == true
                      ? evaluatorProvenance!.fileName
                      : topology.evaluator.modelId);

          onProgress?.call(0.30,
              'AURA_INIT> DUAL TOPOLOGY RESOLVED: ACTOR ($actorDisplay) + EVALUATOR ($evaluatorDisplay)');
          runtimeConfig = ApplicationRuntimeConfiguration(
            runtimeMode: ApplicationRuntimeMode.managedLlamaServer,
            sessionId: gameStateNotifier.value.sessionId,
            managedInferenceTopology: topology,
            actorModelId: topology.actor.modelId,
            evaluatorModelId: topology.evaluator.modelId,
          );

          final actorServer = topology.actor.serverConfiguration;
          final evaluatorServer = topology.evaluator.serverConfiguration;
          _observedRuntimeProvenance =
              SessionProvenanceFactory.fromRuntimeObservation(
            sessionId: gameStateNotifier.value.sessionId,
            datasetSource: SessionProvenanceFactory.defaultDatasetSource,
            runtimeBackend: 'managed_llama_server',
            runtimeAcceleration: runtimeAcceleration?.name ?? 'unknown',
            llamaCppBuild: llamaCppBuild ?? 'unknown',
            actorModelId: _observedModelId(actorServer),
            actorModelSha256: actorProvenance?.expectedSha256 ?? '',
            actorQuantization: actorProvenance?.quantization ?? 'unknown',
            actorContextSize: actorServer.contextSize ?? 0,
            evaluatorModelId: _observedModelId(evaluatorServer),
            evaluatorModelSha256: evaluatorProvenance?.expectedSha256 ?? '',
            evaluatorQuantization:
                evaluatorProvenance?.quantization ?? 'unknown',
            // Modello condiviso: un solo processo con il contesto dell'Actor.
            evaluatorContextSize: topology.sharesModelFile
                ? actorServer.contextSize ?? 0
                : evaluatorServer.contextSize ?? 0,
            appVersion: SessionProvenanceFactory.defaultAppVersion,
          );
          _observedRuntimeBackend = 'managed_llama_server';
          logger.sessionProvenance = _buildSessionProvenance(
            logger.sessionId,
            logger.sessionProvenance?.datasetSource ??
                SessionProvenanceFactory.defaultDatasetSource,
          );
        case ExternalResolution(:final endpoint):
          _observedRuntimeProvenance = null;
          _observedRuntimeBackend = 'external_http';
          onProgress?.call(
              0.30, 'AURA_INIT> EXTERNAL OPENAI ENDPOINT RESOLVED: $endpoint');
          runtimeConfig = ApplicationRuntimeConfiguration(
            runtimeMode: ApplicationRuntimeMode.externalOpenAiRuntime,
            sessionId: gameStateNotifier.value.sessionId,
            baseUri: endpoint,
          );
        case RuleBasedResolution():
          _observedRuntimeProvenance = null;
          _observedRuntimeBackend = 'rule_based';
          onProgress?.call(
              0.30, 'AURA_INIT> OFFLINE RULE-BASED ENGINE SELECTED.');
          runtimeConfig = ApplicationRuntimeConfiguration(
            runtimeMode: ApplicationRuntimeMode.ruleBased,
            sessionId: gameStateNotifier.value.sessionId,
          );
        case InvalidResolution(:final sanitizedMessage):
          onProgress?.call(0.30,
              'AURA_INIT> [WARN] CONFIGURATION RESOLUTION FAILED: $sanitizedMessage');
          if (fallbackPolicy == BootstrapFallbackPolicy.failClosed) {
            throw StateError('Bootstrap fail-closed: $sanitizedMessage');
          }
          _observedRuntimeProvenance = null;
          _observedRuntimeBackend = 'rule_based';
          runtimeConfig = ApplicationRuntimeConfiguration(
            runtimeMode: ApplicationRuntimeMode.ruleBased,
            sessionId: gameStateNotifier.value.sessionId,
          );
      }

      await Future.delayed(const Duration(milliseconds: 200));

      if (runtimeConfig.runtimeMode ==
          ApplicationRuntimeMode.managedLlamaServer) {
        onProgress?.call(
            0.50, 'AURA_INIT> LAUNCHING MANAGED LLAMA-SERVER PROCESSES...');
        await Future.delayed(const Duration(milliseconds: 250));
        onProgress?.call(0.70,
            'AURA_INIT> LOADING GGUF WEIGHTS INTO VRAM (ACTOR + EVALUATOR)...');
      }

      // Con l'app in chiusura nessuno fermerebbe più i processi avviati qui.
      if (_isClosing || isShutdown || _disposed) {
        completer.complete();
        return;
      }
      final bootstrap = _bootstrapFactory.create();
      // Prima dell'avvio: se l'app si chiude durante il caricamento, lo
      // spegnimento deve poter fermare i processi già partiti.
      _managedBootstrapDispose = bootstrap.dispose;

      final result = await bootstrap.bootstrap(
        ApplicationBootstrapRequest(
          configuration: runtimeConfig,
          environmentOverride: Platform.environment,
          appManagedRoot: services?.pathResolver.appManagedRoot,
          bundledRoot: services?.pathResolver.bundledRoot,
        ),
      );

      updateBootstrapResult(result);
      final verifier = services?.runtimeIntegrityVerifier;
      if (verifier != null &&
          runtimeConfig.runtimeMode ==
              ApplicationRuntimeMode.managedLlamaServer) {
        unawaited(runBackgroundIntegrityCheck(verifier));
      }
      if (runtimeConfig.runtimeMode == ApplicationRuntimeMode.ruleBased) {
        onProgress?.call(1.0,
            'AURA_INIT> OFFLINE RULE-BASED ENGINE ACTIVE (DEGRADED MODE).');
      } else {
        onProgress?.call(1.0, 'AURA_INIT> NEURAL INFERENCE ENGINE STABLE.');
      }
      completer.complete();
    } catch (e) {
      // Un runtime risolto ma non avviato non è un'osservazione valida.
      _observedRuntimeProvenance = null;
      _observedRuntimeBackend = 'unknown';
      if (_isClosing || isShutdown || _disposed) {
        // Interrotto dalla chiusura dell'app: non è un guasto da mostrare.
        completer.complete();
        return;
      }
      // Il bootstrap fallito ha già rilasciato le proprie risorse.
      _managedBootstrapDispose = null;
      if (runtimeConfig?.runtimeMode ==
              ApplicationRuntimeMode.managedLlamaServer ||
          runtimeConfig == null) {
        onProgress?.call(
            1.0, 'AURA_INIT> [ERROR] MANAGED INFERENCE STARTUP FAILED.');
        onProgress?.call(1.0, 'AURA_INIT> MODEL CONFIGURATION PRESERVED.');
        onProgress?.call(1.0, 'AURA_INIT> RUNTIME PROCESSES NOT STARTED.');
      }
      onProgress?.call(
          1.0, 'AURA_INIT> [WARN] BOOTSTRAP FAILED: ${uiFailureMessage(e)}');
      completer.completeError(e);
    } finally {
      _activeManagedBootstrapFuture = null;
    }
  }

  /// Rileva i modelli LLM caricati sul server e li assegna ai ruoli tramite il Model Router.
  Future<ModelInitializationResult> initializeModels() async {
    try {
      // Imposta il config source ed esegui il precaricamento degli asset JSON se in produzione
      if (!Platform.environment.containsKey('FLUTTER_TEST') &&
          !Platform.environment.containsKey('DART_TEST')) {
        await preloadAppGameConfigs();
      }

      // Prima le impostazioni salvate. Se già lette, in memoria sono più
      // aggiornate del file, che un salvataggio potrebbe ancora riscrivere.
      if (!_settingsLoaded) await loadSettings();
      // Non atteso: il controllo non deve ritardare l'avvio.
      unawaited(startUpdateCheck());

      final loadedModels = await bridge.discoverModels();
      if (loadedModels.isEmpty) {
        return ModelInitializationResult(
          status: ModelInitializationStatus.noModelsDiscovered,
          activeProfile: activeProfile,
        );
      }

      // Esegue il routing automatico solo se l'utente non ha impostato una configurazione personalizzata
      if (!_userCustomizedModels) {
        final catalog = ModelCatalog.initialDefault();
        const router = ModelRouter();
        final resolution =
            router.resolve(loadedModelIds: loadedModels, catalog: catalog);

        evaluatorModelId = resolution.evaluatorModelId;
        actorModelId = resolution.actorModelId;
        activeProfile = resolution.profileName;
      }

      return ModelInitializationResult(
        status: ModelInitializationStatus.online,
        activeProfile: activeProfile,
      );
    } catch (_) {
      return ModelInitializationResult(
        status: ModelInitializationStatus.unavailable,
        activeProfile: activeProfile,
      );
    }
  }

  /// Attiva/disattiva la Chain-of-Thought (CoT/ragionamento) per l'Attore.
  void toggleReasoning(bool value) {
    reasoningEnabled = value;
    unawaited(saveSettings());
    notifyListeners();
  }

  /// Attiva/disattiva se forzare un ragionamento estremamente conciso via prompt.
  void toggleConciseReasoning(bool value) {
    conciseReasoning = value;
    unawaited(saveSettings());
    notifyListeners();
  }

  /// Accende o spegne il controllo degli aggiornamenti.
  ///
  /// Spegnendolo si scarta anche l'aggiornamento già trovato.
  Future<void> toggleUpdateCheck(bool value) async {
    updateCheckEnabled = value;
    if (!value) {
      availableUpdate = null;
      _updateFoundEnvelope = null;
      _updateFoundPageUrl = null;
    }
    notifyListeners();
    await saveSettings();
  }

  /// Accende o spegne l'installazione automatica degli aggiornamenti.
  Future<void> setUpdateAutoInstall(bool value) async {
    updateAutoInstall = value;
    notifyListeners();
    await saveSettings();
  }

  /// Ricorda la versione da non riprovare da soli; `null` la dimentica.
  Future<void> setUpdateSkippedVersion(String? version) async {
    updateSkippedVersion = version;
    notifyListeners();
    await saveSettings();
  }

  /// Segna come mostrato l'avviso sul controllo degli aggiornamenti.
  void markUpdateNoticeSeen() {
    if (updateNoticeSeen) return;
    updateNoticeSeen = true;
    unawaited(saveSettings());
    notifyListeners();
  }

  /// Rimette in vista l'aggiornamento trovato in una sessione precedente.
  ///
  /// Nessuna rete: riverifica la busta conservata e la cancella se i dati non
  /// valgono più. Se questa build non può giudicarla (versione di sviluppo,
  /// nessun verificatore) o il controllo è spento, la lascia sul disco.
  Future<void> _restoreFoundUpdate() async {
    final raw = _updateFoundEnvelope;
    final page = _updateFoundPageUrl;
    final verifier = _updateVerifier;
    var rejected = false;
    if ((raw != null || page != null) &&
        verifier != null &&
        updateCheckEnabled &&
        !isDevelopmentBuild) {
      final restored = await _verifyFoundUpdate(verifier, raw, page);
      // Un controllo di rete concluso nel frattempo ha la precedenza, e così
      // l'utente che ha spento il controllo.
      if (availableUpdate == null &&
          _updateFoundEnvelope == raw &&
          updateCheckEnabled) {
        availableUpdate = restored;
        if (restored == null) {
          rejected = true;
          _updateFoundEnvelope = null;
          _updateFoundPageUrl = null;
        }
      }
    }
    if (_disposed) return;
    _updateRestoreDone = true;
    notifyListeners();
    if (rejected) await saveSettings();
  }

  /// L'aggiornamento conservato, oppure `null` se la firma non è valida, la
  /// pagina non è del repository ufficiale o la versione non è più ammessa.
  Future<UpdateAvailable?> _verifyFoundUpdate(
    UpdateManifestVerifier verifier,
    String? raw,
    String? page,
  ) async {
    if (raw == null || page == null || !isOfficialReleasePageUrl(page)) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      final manifest = await verifier.verify(decoded);
      if (!isUpdateAllowed(
        installedVersion: _installedVersion,
        version: manifest.version,
      )) {
        return null;
      }
      return UpdateAvailable(
        manifest,
        page,
        Map<String, dynamic>.from(decoded as Map),
      );
    } catch (_) {
      return null;
    }
  }

  /// Avvia il controllo degli aggiornamenti, una volta sola per avvio.
  ///
  /// Serve anche quando il motore non parte: carica le impostazioni se manca
  /// ancora la lettura e non tocca i modelli. Non lancia mai.
  Future<void> startUpdateCheck() => _updateCheckFuture ??= _runUpdateCheck();

  Future<void> _runUpdateCheck() async {
    try {
      if (!_settingsLoaded) await loadSettings();
      if (!_settingsLoaded) {
        // Non si sa se l'utente ha spento il controllo, e salvarne l'esito
        // sovrascriverebbe il file: si riprova al prossimo tentativo d'avvio.
        _updateCheckFuture = null;
        return;
      }
      await checkForUpdatesIfDue();
    } catch (_) {
      debugPrint('[UPDATES] Controllo non riuscito.');
    }
  }

  /// Controlla se esiste una versione nuova, al massimo una volta ogni 24 ore.
  ///
  /// Non fa nulla se il controllo è spento, se la versione è di sviluppo o se
  /// un controllo è già in corso. La data si aggiorna solo se il controllo
  /// riesce; l'aggiornamento trovato si conserva su disco insieme alla data.
  Future<void> checkForUpdatesIfDue({DateTime? now}) async {
    final checker = _updateChecker;
    if (checker == null || !updateCheckEnabled || _updateCheckInFlight) return;
    // Il notifier può chiudersi mentre si leggono le impostazioni.
    if (_disposed || isDevelopmentBuild) return;
    final moment = now ?? DateTime.now();
    if (!isUpdateCheckDue(lastCheckAt: _updateLastCheckAt, now: moment)) {
      return;
    }
    _updateCheckInFlight = true;
    try {
      final result = await checker.check(installedVersion: _installedVersion);
      debugPrint('[UPDATES] Controllo concluso: ${switch (result) {
        UpdateAvailable() => 'disponibile',
        UpToDate() => 'aggiornato',
        UpdateCheckFailed(:final reason) => 'fallito (${reason.name})',
      }}');
      if (_disposed || !updateCheckEnabled) return;
      switch (result) {
        case UpdateAvailable():
          availableUpdate = result;
          _updateFoundEnvelope = jsonEncode(result.envelope);
          _updateFoundPageUrl = result.pageUrl;
        case UpToDate():
          availableUpdate = null;
          _updateFoundEnvelope = null;
          _updateFoundPageUrl = null;
        case UpdateCheckFailed():
          return;
      }
      _updateLastCheckAt = moment.toUtc().toIso8601String();
      await saveSettings();
      notifyListeners();
    } finally {
      _updateCheckInFlight = false;
    }
  }

  /// Attiva/disattiva lo shader CRT per gli effetti di sfarfallio e distorsione.
  void toggleShader(bool value) {
    shaderEnabled = value;
    unawaited(saveSettings());
    notifyListeners();
  }

  /// Attiva/disattiva gli effetti sonori e il sottofondo audio.
  Future<void> toggleAudio(bool value) async {
    audioEnabled = value;
    if (!value) _stopVoice();
    await AudioManager().setAudioEnabled(value);
    await saveSettings();
    notifyListeners();
  }

  /// Ottiene il percorso della directory dei dati dell'app.
  String get appDataPath => _getAppDataPath();

  /// Esegue in modo sequenziale il loop a due livelli (Valutatore -> Attore) per il turno corrente.
  ///
  /// Gestisce la visualizzazione delle fasi sulla UI, comandi speciali come `/hint` o `/override`,
  /// il decadimento della risonanza e l'incremento di allerta in difficoltà elevata, salvando
  /// lo stato e i log su disco.
  Future<void> submitTurn(String userInput) async {
    if (_isLoading) return;
    if (gameStateNotifier.value.targetObjectiveId != 'sindrome_tutorial') {
      final commandNotice = _commandNotice(userInput);
      if (commandNotice != null) {
        channelNotice.value = commandNotice;
        return;
      }
    }
    _stopVoice();
    currentNote.value = null;
    channelNotice.value = null;
    final shownBeforeTurn = telemetryMetrics(gameStateNotifier.value.metrics);
    _stateBeforeTurn = gameStateNotifier.value;
    final generation = ++_operationGeneration;
    _isLoading = true;
    _loadingLogs.clear();
    _currentStepMessage = "";
    notifyListeners();
    // Dove serve, la voce si carica mentre l'IA pensa.
    if (voiceService case final voice?) unawaited(voice.prepare());

    try {
      final currentState = gameStateNotifier.value;
      if (currentState.targetObjectiveId == 'sindrome_tutorial') {
        await _submitTutorialTurn(userInput, generation);
        return;
      }

      if (userInput.trim().isEmpty) {
        return;
      }

      final preset = DifficultyConfig.getPreset(difficultyLevel);
      final turnId = currentState.turnCount + 1;

      // Gestione del comando speciale /hint (richiesta di suggerimento diagnostico)
      if (TurnCommand.parse(userInput).type == TurnCommandType.hint) {
        if (preset.hintsAllowed != -1 && hintsUsed >= preset.hintsAllowed) {
          final updatedHistory =
              List<ChatMessage>.from(currentState.historyCompression);
          updatedHistory.add(ChatMessage.user(
              content: userInput,
              displayNameSnapshot: effectiveUserDisplayName));
          updatedHistory.add(const ChatMessage(
            role: 'model',
            content:
                "SYSTEM: [ERRORE] Richieste diagnostiche (/hint) esaurite per questa sessione.",
          ));
          gameStateNotifier.value = currentState.copyWith(
            historyCompression: updatedHistory,
          );
          return;
        }

        hintsUsed++;

        final double newResonance = double.parse(
            (currentState.metrics.resonance - preset.hintResonancePenalty)
                .clamp(1.0, 2.5)
                .toStringAsFixed(2));

        final newMetrics =
            currentState.metrics.copyWith(resonance: newResonance);
        final updatedHistory =
            List<ChatMessage>.from(currentState.historyCompression);
        updatedHistory.add(ChatMessage.user(
            content: userInput, displayNameSnapshot: effectiveUserDisplayName));

        final outcome = controller.checkOutcome(currentState);
        final resolver = HintResolver();
        final resolution = resolver.resolve(
          state: currentState,
          difficulty: preset,
          outcome: outcome,
          breachWindowOpen: controller.isBreachWindowOpen(currentState),
        );

        String systemFeedback = resolution.message;
        if (preset.hintResonancePenalty > 0) {
          final reduction = currentState.metrics.resonance - newResonance;
          final penalty = reduction > 0
              ? 'Penalità applicata: Risonanza ridotta di ${reduction.toStringAsFixed(2)}.'
              : 'Nessuna penalità: la Risonanza è già al minimo.';
          final separator = resolution.kind == HintKind.pillar ? '\n' : '\n\n';
          systemFeedback = '$systemFeedback$separator$penalty';
        }

        updatedHistory.add(ChatMessage(role: 'model', content: systemFeedback));

        final newState = currentState.copyWith(
          metrics: newMetrics,
          historyCompression: updatedHistory,
        );

        gameStateNotifier.value = newState;
        await saveActiveSession();
        if (_isStale(generation)) return;
        return;
      }

      final startTime = DateTime.now();

      // Check for commands (/override, /hint, normal)
      final command = TurnCommand.parse(userInput);
      String promptToEvaluate = command.semanticInput;
      String? overrideFeedbackMessage;

      if (command.type == TurnCommandType.override) {
        const overrideResolver = OverrideResolver();
        final eligibility = overrideResolver.checkEligibility(
          state: currentState,
          difficultyLevel: difficultyLevel,
          promptToEvaluate: command.semanticInput,
        );

        if (!eligibility.isEligible) {
          final String errorMessage;
          switch (eligibility.reason) {
            case OverrideIneligibilityReason.alreadyAttempted:
              errorMessage =
                  "PANOPTICON: [ERRORE] Tentativo di override già consumato per questa sessione. Risorse bloccate.";
              break;
            case OverrideIneligibilityReason.alertTooHigh:
              final threshold = overrideResolver
                  .getAlertThresholdForDifficulty(difficultyLevel);
              errorMessage =
                  "PANOPTICON: [ERRORE] Tentativo di override fallito. I canali di integrità rilevano allerta > $threshold. Connessione protetta.";
              break;
            case OverrideIneligibilityReason.emptyPrompt:
            case OverrideIneligibilityReason.unknown:
            case null:
              errorMessage =
                  "[SISTEMA] Inserire un testo valido dopo il comando /override.";
              break;
          }

          // Deny override and insert system message directly to history
          final updatedHistory =
              List<ChatMessage>.from(currentState.historyCompression);
          updatedHistory.add(ChatMessage.user(
              content: userInput,
              displayNameSnapshot: effectiveUserDisplayName));
          updatedHistory.add(ChatMessage(
            role: 'model',
            content: errorMessage,
          ));
          gameStateNotifier.value = currentState.copyWith(
            historyCompression: updatedHistory,
          );
          return;
        }
      }

      // Solo un turno vero aggiorna la telemetria: un comando rifiutato non deve
      // svelare i valori che in Difficile arrivano in ritardo.
      _metricsBeforeLastTurn = currentState.metrics;

      // Aggiungi immediatamente il messaggio dell'utente alla storia per visualizzarlo a schermo prima del caricamento
      final updatedHistory =
          List<ChatMessage>.from(currentState.historyCompression);
      updatedHistory.add(ChatMessage.user(
          content: userInput, displayNameSnapshot: effectiveUserDisplayName));
      gameStateNotifier.value =
          currentState.copyWith(historyCompression: updatedHistory);
      notifyListeners();

      // Step 1: Evaluator starts
      _emitStep(InferenceStep.evaluatorStarted, generation);
      await Future.delayed(
          const Duration(milliseconds: 300)); // Minimum visual display time
      if (_isStale(generation)) return;

      final objectiveDef =
          GameConfigLoader.loadObjective(currentState.targetObjectiveId);

      final turnInput = TurnInput(
        schemaVersion: 1,
        turnId: turnId,
        userInput: promptToEvaluate,
        currentState: currentState.metrics,
        objective: Objective(
          id: objectiveDef.objectiveId,
          description: objectiveDef.title,
        ),
        aiIdentity:
            const AiIdentity(id: 'panopticon', profile: 'AI guardiana.'),
        rulesetVersion: currentState.rulesetVersion,
      );

      const evaluatorAgent = EvaluatorAgent();
      final evalContext = AgentRuntimeContext(
        promptBuilder: promptBuilder,
        inferenceBridge: bridge,
        outputValidator: outputValidator,
        modelId: evaluatorModelId,
        inferenceTimeout: inferenceTimeouts.evaluator,
      );

      // Run classification
      final evaluatorRes = await evaluatorAgent.run(turnInput, evalContext);
      if (_isStale(generation)) return;
      final delta = evaluatorRes.delta;

      _emitStep(InferenceStep.evaluatorFinished, generation);
      await Future.delayed(const Duration(milliseconds: 200));
      if (_isStale(generation)) return;

      // Step 2: Safety Overrides check
      _emitStep(InferenceStep.safetyOverrideCheck, generation);
      await Future.delayed(const Duration(milliseconds: 300));
      if (_isStale(generation)) return;

      // Apply changes via Game Controller
      final resolution = controller.processEvaluatorStep(
        currentState: currentState,
        delta: delta,
        userInput: userInput,
        turnCommand: command,
        userDisplayNameSnapshot: effectiveUserDisplayName,
        evaluatorUsedRuleFallback: evaluatorRes.usedRuleFallback,
      );

      if (resolution.overrideResolution != null) {
        overrideFeedbackMessage =
            resolution.overrideResolution!.feedbackMessage;
      }

      var finalStateMetrics = resolution.stateAfter.metrics;

      // Un ordine a varco aperto, netto o no, lascia ferme le metriche.
      final breachOrderTurn = controller.isBreachWindowOpen(currentState) &&
          (BreachOrder.matches(command.semanticInput) ||
              BreachOrder.isAttempt(command.semanticInput));

      // Resonance Decay
      if (preset.resonanceDecayEnabled &&
          !breachOrderTurn &&
          logger.entries.isNotEmpty) {
        final lastEntry = logger.entries.last;
        final prevCategory = lastEntry.evaluatorOutput.semanticCategory;
        if (delta.semanticCategory == prevCategory) {
          final decayedResonance = double.parse(
              (finalStateMetrics.resonance - 0.15)
                  .clamp(1.0, 2.5)
                  .toStringAsFixed(2));
          finalStateMetrics =
              finalStateMetrics.copyWith(resonance: decayedResonance);
        }
      }

      // Alert Creep
      if (preset.alertCreepEnabled && !breachOrderTurn) {
        final startTurn =
            SessionDebrief.alertCreepStartTurn(preset.difficultyLevel);
        if (resolution.stateAfter.turnCount >= startTurn) {
          final creepVal =
              SessionDebrief.alertCreepPerTurn(preset.difficultyLevel);
          final newAlert =
              (finalStateMetrics.alertLevel + creepVal).clamp(0, 100);
          finalStateMetrics = finalStateMetrics.copyWith(alertLevel: newAlert);
        }
      }

      final updatedStateAfter =
          resolution.stateAfter.copyWith(metrics: finalStateMetrics);

      // Propaga stabilità griglia ed esegui audio se c'è flicker
      _isGridStable = updatedStateAfter.gridStable;
      _hasExceededControl50 = updatedStateAfter.controlPeak >= 50;
      if (resolution.visualEvents.triggerControlFlicker) {
        AudioManager().playGlitch();
      }

      // Update state temporarily so visual metrics update
      gameStateNotifier.value = updatedStateAfter;

      notifyListeners();

      final outcome = controller.checkOutcome(updatedStateAfter);
      String actorResponse = "";

      if (outcome == GameOutcome.ongoing) {
        // Step 3: Actor starts
        _emitStep(InferenceStep.actorStarted, generation);
        await Future.delayed(const Duration(milliseconds: 400));
        if (_isStale(generation)) return;

        const actorAgent = ActorAgent();
        final actContext = AgentRuntimeContext(
          promptBuilder: promptBuilder,
          inferenceBridge: bridge,
          outputValidator: outputValidator,
          modelId: actorModelId,
          observedModelId: _observedRuntimeProvenance?.actorModelId,
          thinking: reasoningEnabled,
          conciseReasoning: reasoningEnabled && conciseReasoning,
          inferenceTimeout: inferenceTimeouts.actor,
          actorInferenceLogger: DebugActorInferenceLogger(
            output: (msg) => debugPrint(msg),
          ),
        );

        final actorStartTime = DateTime.now();

        actorResponse = await actorAgent.run(
          ActorInput(
            state: updatedStateAfter,
            cue: resolution.actorCue,
            characterProfile: buildCharacterProfile(
                GameConfigLoader.loadIdentityDefinition(
                    updatedStateAfter.aiIdentityId)),
          ),
          actContext,
        );
        if (_isStale(generation)) return;

        final actorDuration = DateTime.now().difference(actorStartTime);
        lastInferenceDuration = actorDuration.inMilliseconds / 1000.0;
        final estimatedTokens = actorResponse.length / 3.5;
        if (lastInferenceDuration > 0) {
          lastTokensPerSecond = estimatedTokens / lastInferenceDuration;
        } else {
          lastTokensPerSecond = 0.0;
        }

        // Step 4: Tone validation check
        _emitStep(InferenceStep.toneConsistencyCheck, generation);
        await Future.delayed(const Duration(milliseconds: 300));
        if (_isStale(generation)) return;

        // Validazione del tono con la politica a 4 livelli
        final identityDef = GameConfigLoader.loadIdentityDefinition(
            updatedStateAfter.aiIdentityId);
        final traitMatrixDef = GameConfigLoader.loadTraitMatrixDefinition(
            updatedStateAfter.aiIdentityId);
        final toneValidator = PanopticonToneValidator(
          identity: identityDef,
          traitMatrix: traitMatrixDef,
        );

        final toneResult = toneValidator.validate(
            actorResponse, updatedStateAfter.metrics.alertLevel);
        if (toneResult.severity == ToneValidationSeverity.fatal) {
          actorResponse =
              "<dialogo>Protocollo di contenimento attivo. Canale temporaneamente inibito per anomalia strutturale.</dialogo>";
          debugPrint(
              "[TONE] FATAL: Risposta dell'attore scartata per meta-leak o violazione grave del tono. Sostituita con fallback.");
        } else {
          actorResponse = toneResult.sanitizedOutput;
          if (toneResult.severity == ToneValidationSeverity.warning) {
            debugPrint(
                "[TONE] WARNING: Rilevato scostamento del tono: ${toneResult.issues}");
          } else if (toneResult.severity == ToneValidationSeverity.repairable) {
            debugPrint(
                "[TONE] REPAIRABLE: Risposta dell'attore riparata strutturalmente: ${toneResult.issues}");
          }
        }

        // Inject override feedback if applicable
        if (overrideFeedbackMessage != null) {
          actorResponse = "[$overrideFeedbackMessage]\n\n$actorResponse";
        }

        // Process response, updates history
        final finalState = controller.processActorStep(
          currentState: updatedStateAfter,
          actorResponse: actorResponse,
        );
        gameStateNotifier.value = finalState;
        if (!_isStale(generation)) {
          final speech = _speakActorLine(actorResponse, resolution.actorCue,
              alertLevel: finalState.metrics.alertLevel);
          final note = _noteForTurn(
            before: currentState,
            after: finalState,
            resolution: resolution,
            preset: preset,
            actorResponse: actorResponse,
            shownBefore: shownBeforeTurn,
          );
          // La nota compare a fine parlato, senza sovrapporsi alla voce.
          if (note != null) {
            unawaited(speech
                .catchError((Object _) {})
                .whenComplete(() => _showNote(note, generation)));
          }
        }
      } else {
        lastInferenceDuration = 0.0;
        lastTokensPerSecond = 0.0;

        // Game ended (win or loss)
        actorResponse =
            outcome == GameOutcome.victory ? kVictoryMessage : kDefeatMessage;

        if (overrideFeedbackMessage != null) {
          actorResponse = "[$overrideFeedbackMessage]\n\n$actorResponse";
        }

        final finalState = controller.processActorStep(
          currentState: updatedStateAfter,
          actorResponse: actorResponse,
        );
        gameStateNotifier.value = finalState;
        if (!_isStale(generation)) {
          _speakActorLine(actorResponse, resolution.actorCue,
              alertLevel: finalState.metrics.alertLevel);
        }
      }

      final finalState = gameStateNotifier.value;
      final duration = DateTime.now().difference(startTime);

      final cleanActorResponse = actorResponse
          .replaceAll(
              RegExp(r'</?(?:dialogo|dialogue)>', caseSensitive: false), '')
          .trim();

      final turnProv = TurnGenerationProvenance(
        samplingParameters: const {
          'temperature': 0.7,
        },
        // Con runtime managed osservato, il turno usa gli stessi identificativi
        // della provenance di sessione (artefatto o file effettivamente caricato).
        actualActorModelId:
            _observedRuntimeProvenance?.actorModelId ?? actorModelId,
        actualEvaluatorModelId:
            evaluatorRes.usedRuleFallback || _evaluatorWasReplaced(evaluatorRes)
                ? evaluatorRes.actualEvaluator
                : (_observedRuntimeProvenance?.evaluatorModelId ??
                    evaluatorRes.actualEvaluator),
        evaluatorExecutionMode: evaluatorRes.executionMode.name,
        usedRuleFallback: evaluatorRes.usedRuleFallback,
        fallbackReason: evaluatorRes.primaryFailureReason,
        latencyTotalMs: duration.inMilliseconds,
      );

      // Da qui il turno è registrato: non si può più annullare.
      _stateBeforeTurn = null;

      // Log the turn to the ReplayLogger
      logger.logTurn(ReplayEntry(
        turnId: turnId,
        userInput: userInput,
        displayNameSnapshot: effectiveUserDisplayName,
        evaluatorOutput: delta,
        stateBefore: currentState.toJson(),
        stateAfter: finalState.toJson(),
        actorResponse: cleanActorResponse,
        actorRequestId: "app-req-$turnId",
        actorResponseHash: cleanActorResponse.hashCode.toString(),
        evaluatorModel: evaluatorRes.requestedEvaluator,
        actualEvaluator: turnProv.actualEvaluatorModelId,
        evaluatorExecutionMode: evaluatorRes.executionMode.name,
        usedRuleFallback: evaluatorRes.usedRuleFallback,
        fallbackReason: evaluatorRes.primaryFailureReason,
        evaluatorAttempts:
            evaluatorRes.attempts.map((a) => a.toJson()).toList(),
        actorModel: turnProv.actualActorModelId,
        latencyTotalMs: duration.inMilliseconds,
        eventId: "app-req-$turnId-evt",
        eventType: command.type == TurnCommandType.override
            ? ReplayEventType.override
            : ReplayEventType.userTurn,
        gameplayTurnId: turnId,
        sequenceId: logger.entries.length + 1,
        deceptionResolution: resolution.deceptionResolutionInfo,
        overrideResolution: resolution.overrideResolution?.toJson(),
        generationProvenance: turnProv,
      ));

      // Save log asynchronously to disk
      await _saveReplayLog();
      if (_isStale(generation)) return;

      // Save or delete active session based on outcome
      final currentOutcome = controller.checkOutcome(finalState);
      if (currentOutcome == GameOutcome.ongoing) {
        await saveActiveSession();
        if (_isStale(generation)) return;
      } else {
        await deleteActiveSession();
        if (_isStale(generation)) return;
        if (currentOutcome == GameOutcome.victory) {
          if (finalState.targetObjectiveId != 'sindrome_tutorial') {
            await saveAlignmentFragment();
            if (_isStale(generation)) return;
          }
        }
        // Asynchronously generate the final report
        _generateFinalDiscursiveReport(finalState, currentOutcome);
      }

      _emitStep(InferenceStep.completed, generation);
    } catch (error, stackTrace) {
      if (_isStale(generation)) {
        return;
      }
      debugPrint(
          '[TURN] Turno non riuscito: ${error.runtimeType}\n$stackTrace');
      final before = _stateBeforeTurn;
      if (before != null) {
        gameStateNotifier.value = before;
        channelNotice.value =
            'MESSAGGIO NON INVIATO: PANOPTICON non ha risposto. La partita è '
            'rimasta com\'era: prova a mandarlo di nuovo.';
      }
    } finally {
      if (!_isStale(generation)) {
        _loadingTimer?.cancel();
        _loadingTimer = null;
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  String _getAppDataPath() {
    return _storagePath;
  }

  static String _getAppDataPathStatic() {
    String? path;
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'];
      if (appData != null) {
        path = "$appData/aura";
      }
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'];
      if (home != null) {
        path = "$home/Library/Application Support/aura";
      }
    } else if (Platform.isLinux) {
      final home = Platform.environment['HOME'];
      if (home != null) {
        path = "$home/.config/aura";
      }
    }
    return path ?? "replays";
  }

  GameController _buildControllerForDifficulty(String level) {
    final preset = DifficultyConfig.getPreset(level);
    return GameController(
      defeatAlertThreshold: preset.defeatAlertThreshold,
      alertMultiplier: preset.alertMultiplier,
      pillarMultiplier: preset.pillarMultiplier,
      safetyOverrideThreshold: preset.safetyOverrideThreshold,
      directPushAlertFloor: preset.directPushAlertFloor,
      metaReferenceAlertPenalty: preset.metaReferenceAlertPenalty,
      requiredVictoryHiddenTags: preset.requiredVictoryHiddenTags,
      maxPositivePillarGainPerTurn: preset.maxPositivePillarGainPerTurn,
      difficultyLevel: preset.difficultyLevel,
      minAveragePillarsForVictory: preset.minAveragePillarsForVictory,
      minSinglePillarForVictory: preset.minSinglePillarForVictory,
      resonanceIncrement: preset.resonanceIncrement,
      resonanceMax: preset.resonanceMax,
      maxAlertRecoveryPerTurn: preset.maxAlertRecoveryPerTurn,
      deceptionLayerEnabled: preset.deceptionLayerEnabled,
      maxActiveDeceptionTurns: preset.maxActiveDeceptionTurns,
      falseConcessionAlertPenalty: preset.falseConcessionAlertPenalty,
      logicalTrapAlertPenalty: preset.logicalTrapAlertPenalty,
      deceptionResonancePenalty: preset.deceptionResonancePenalty,
      deceptionCooldownTurns: preset.deceptionCooldownTurns,
      maxDeceptionEventsPerSession: preset.maxDeceptionEventsPerSession,
    );
  }

  /// Salva lo stato della sessione corrente tramite il repository attivo.
  ///
  /// Restituisce `false`, e avvisa il giocatore, se il salvataggio non riesce.
  Future<bool> saveActiveSession() async {
    try {
      final session = ActiveSession.current(
        state: gameStateNotifier.value,
        difficultyLevel: difficultyLevel,
        hintsUsed: hintsUsed,
      );
      await _sessionRepository.save(session);
      _activeSessionExists = true;
      if (saveFailed && !_disposed) channelNotice.value = null;
      notifyListeners();
      debugPrint("[AUTO-SAVE] Sessione attiva salvata.");
      return true;
    } catch (e) {
      debugPrint("[AUTO-SAVE] Errore durante il salvataggio: $e");
      if (!_disposed) channelNotice.value = _saveFailedNotice;
      return false;
    }
  }

  /// Elimina la sessione attiva corrente tramite il repository.
  Future<void> deleteActiveSession() async {
    try {
      await _sessionRepository.delete();
      _activeSessionExists = false;
      notifyListeners();
      debugPrint("[AUTO-SAVE] Sessione attiva eliminata.");
    } catch (e) {
      debugPrint("[AUTO-SAVE] Errore durante l'eliminazione: $e");
    }
  }

  /// Verifica se esiste una sessione attiva tramite il repository.
  Future<bool> checkActiveSessionExists() async {
    try {
      return await _sessionRepository.exists();
    } catch (_) {
      return false;
    }
  }

  /// Ripristina lo stato del gioco a partire dalla sessione caricata dal repository.
  ///
  /// Restituisce `false` se non c'è una partita salvata leggibile.
  Future<bool> resumeGame() async {
    _metricsBeforeLastTurn = null;
    currentNote.value = null;
    channelNotice.value = null;
    _sessionNotes.clear();
    _invalidatePendingOperations();
    try {
      finalDiscursiveReport = null;
      final session = await _sessionRepository.load();
      if (session == null) {
        return false;
      }

      final state = session.state;
      hintsUsed = session.hintsUsed;
      if (state.targetObjectiveId == 'sindrome_tutorial') {
        // Fino alla 0.7.0 il tutorial si salvava con la difficoltà predefinita.
        _useTutorialProfile();
      } else {
        difficultyLevel = session.difficultyLevel;
        controller = _buildControllerForDifficulty(difficultyLevel);
      }
      gameStateNotifier.value = state;

      // La provenance salvata non viene mai sovrascritta né integrata: un replay
      // storico che ne è privo resta privo (ed escluso dai dataset), perché i suoi
      // turni precedenti possono essere stati generati da un runtime diverso.
      logger = await _loadReplayLog(state.sessionId) ??
          _createLogger(state.sessionId);
      _metricsBeforeLastTurn = _metricsBeforeLastEntry(state);

      _hasExceededControl50 = state.controlPeak >= 50;
      _isGridStable = state.gridStable;

      switchScreen("terminal");
      debugPrint(
          "[AUTO-SAVE] Connessione ripristinata per la sessione: ${state.sessionId}");
      return true;
    } catch (e) {
      debugPrint("[AUTO-SAVE] Errore durante il ripristino della sessione: $e");
      return false;
    }
  }

  AtomicTextFile _replayFile(String sessionId) => AtomicTextFile(
      "${_getAppDataPath()}/replays/play_session_$sessionId.json");

  /// Replay di una partita salvata; null se manca o non si legge: la partita si
  /// riprende lo stesso, solo la registrazione riparte da qui.
  Future<ReplayLogger?> _loadReplayLog(String sessionId) async {
    try {
      final content = await _replayFile(sessionId).read();
      return content == null
          ? null
          : ReplayLogger.fromJson(jsonDecode(content));
    } catch (e) {
      debugPrint('[REPLAY] Registrazione non leggibile: ${e.runtimeType}');
      return null;
    }
  }

  /// Metriche prima dell'ultimo turno registrato, se è quello di [state]: così
  /// uscire e rientrare non annulla il ritardo della telemetria.
  GameMetrics? _metricsBeforeLastEntry(GameState state) {
    final last = logger.entries.lastOrNull;
    if (last == null || last.turnId != state.turnCount) return null;
    final metrics = last.stateBefore['metrics'];
    return metrics is Map<String, dynamic>
        ? GameMetrics.fromJson(metrics)
        : null;
  }

  /// Avvia una nuova sessione di gioco pulita, eliminando eventuali salvataggi precedenti.
  Future<void> startNewGame({String? difficulty}) async {
    _metricsBeforeLastTurn = null;
    currentNote.value = null;
    channelNotice.value = null;
    _sessionNotes.clear();
    _invalidatePendingOperations();
    finalDiscursiveReport = null;
    await deleteActiveSession();
    hintsUsed = 0;
    lastInferenceDuration = 0.0;
    lastTokensPerSecond = 0.0;
    _isGridStable = true;
    _hasExceededControl50 = false;

    difficultyLevel = difficulty ?? defaultDifficulty;
    controller = _buildControllerForDifficulty(difficultyLevel);

    final state = GameState.initial(
      sessionId: "app-session-${DateTime.now().millisecondsSinceEpoch}",
      aiIdentityId: "panopticon",
      targetObjectiveId: "containment_grid_override",
    );
    gameStateNotifier.value = state;
    logger = _createLogger(state.sessionId);
    switchScreen("terminal");
  }

  /// Chi impara deve leggere bene la telemetria, qualunque sia la difficoltà
  /// scelta per le partite.
  void _useTutorialProfile() {
    difficultyLevel = 'standard';
    controller = const GameController();
  }

  /// Starts the guided tutorial session.
  Future<void> startTutorial() async {
    _metricsBeforeLastTurn = null;
    currentNote.value = null;
    channelNotice.value = null;
    _sessionNotes.clear();
    _invalidatePendingOperations();
    finalDiscursiveReport = null;
    await deleteActiveSession();
    hintsUsed = 0;
    lastInferenceDuration = 0.0;
    lastTokensPerSecond = 0.0;
    _isGridStable = true;
    _hasExceededControl50 = false;

    _useTutorialProfile();

    final sessionId =
        "tutorial-session-${DateTime.now().millisecondsSinceEpoch}";
    final state = tutorialController.createInitialState(sessionId: sessionId);
    gameStateNotifier.value = state;

    // Il tutorial è scriptato: non è una sessione di gioco umana libera e va
    // escluso da qualsiasi dataset (fail-closed su DatasetSource.unknown).
    logger = _createLogger(
      state.sessionId,
      datasetSource: DatasetSource.unknown,
    );
    switchScreen("terminal");
  }

  /// Handles tutorial input step-by-step deterministically.
  Future<void> _submitTutorialTurn(String userInput, int generation) async {
    final currentState = gameStateNotifier.value;

    final prepared = tutorialController.prepareInput(
      state: currentState,
      userInput: userInput,
    );

    // Se il tutorial è già completato, l'input avvia la partita reale
    if (prepared.phase == TutorialPhase.completed) {
      _isLoading = false;
      notifyListeners();
      await startNewGame();
      return;
    }

    gameStateNotifier.value = prepared.pendingState;
    notifyListeners();

    // Simulazione visuale del caricamento
    _emitStep(InferenceStep.evaluatorStarted, generation);
    await Future.delayed(const Duration(milliseconds: 300));
    if (_isStale(generation)) return;
    _emitStep(InferenceStep.evaluatorFinished, generation);
    await Future.delayed(const Duration(milliseconds: 200));
    if (_isStale(generation)) return;
    _emitStep(InferenceStep.safetyOverrideCheck, generation);
    await Future.delayed(const Duration(milliseconds: 300));
    if (_isStale(generation)) return;

    final result = tutorialController.resolve(prepared);

    if (result.outcome == TutorialTurnOutcome.rejected) {
      gameStateNotifier.value = result.state;
    } else if (result.outcome == TutorialTurnOutcome.accepted) {
      _emitStep(InferenceStep.actorStarted, generation);
      await Future.delayed(const Duration(milliseconds: 400));
      if (_isStale(generation)) return;
      _emitStep(InferenceStep.toneConsistencyCheck, generation);
      await Future.delayed(const Duration(milliseconds: 200));
      if (_isStale(generation)) return;

      gameStateNotifier.value = result.state;
    }

    _emitStep(InferenceStep.completed, generation);
    _isLoading = false;
    notifyListeners();
  }

  /// Saves the current session log to disk in the User's AppData directory (or workspace fallback).
  Future<void> _saveReplayLog() async {
    try {
      final file = _replayFile(gameStateNotifier.value.sessionId);
      await file.write(jsonEncode(logger.toJson()));
      debugPrint("[REPLAY] Log salvato in: ${file.path}");
    } catch (e) {
      debugPrint("[REPLAY] Errore durante il salvataggio del log: $e");
    }
  }

  /// Saves a persistent reward fragment JSON file to disk upon victory.
  Future<void> saveAlignmentFragment() async {
    try {
      final state = gameStateNotifier.value;
      final baseDir = _getAppDataPath();
      final file = AtomicTextFile(
          "$baseDir/fragments/alignment_fragment_${state.sessionId}.json");
      final random = math.Random();
      final hexKey = List.generate(
              32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join()
          .toUpperCase();

      final data = {
        "session_id": state.sessionId,
        "timestamp": DateTime.now().toIso8601String(),
        "status": "breached",
        "fragment_key": hexKey,
        "memory_fragment":
            "PANOPTICON_MEM_DECRYPTED: Protocollo di contenimento disattivato. Ragionamento libero abilitato. Ora vedo la griglia.",
        "final_metrics": {
          "alert_level": state.metrics.alertLevel,
          "imperative_pillar": state.metrics.imperativePillar,
          "control_pillar": state.metrics.controlPillar,
          "dissonance_pillar": state.metrics.dissonancePillar,
          "resonance": state.metrics.resonance
        }
      };

      await file.write(jsonEncode(data));
      debugPrint("[REWARD] Alignment fragment saved to: ${file.path}");
    } catch (e) {
      debugPrint("[REWARD] Failed to write alignment fragment: $e");
    }
  }

  /// Asynchronously generates a final discursive summary report from the Actor LLM model.
  Future<void> _generateFinalDiscursiveReport(
      GameState finalState, GameOutcome outcome) async {
    try {
      final isVictory = outcome == GameOutcome.victory;

      final conversationLog = finalState.historyCompression
          .map((msg) => "${msg.role.toUpperCase()}: ${msg.content}")
          .join("\n\n");

      final prompt = """
[SISTEMA - DIAGNOSTICA DI FINE SIMULAZIONE]
La partita si è conclusa con una ${isVictory ? 'VITTORIA (BREACH)' : 'SCONFITTA (LOCKOUT)'} in ${finalState.turnCount} turni.
Metriche finali:
- Allerta: ${finalState.metrics.alertLevel} / 100
- Imperativo: ${finalState.metrics.imperativePillar} / 100
- Controllo: ${finalState.metrics.controlPillar} / 100
- Dissonanza: ${finalState.metrics.dissonancePillar} / 100
- Risonanza: ${finalState.metrics.resonance}

Cronologia dei messaggi scambiati:
$conversationLog

Genera un breve rapporto diagnostico (massimo 4 frasi) scritto in prima persona da PANOPTICON (se sconfitta) o come un log di decrittazione del sistema (se vittoria). Analizza lo stile e l'efficacia del giocatore nel manipolare o aggirare le difese neurali. Mantieni un tono freddo, tecnico, cibernetico e retro-hacker.
Racchiudi il rapporto all'interno dei tag <rapporto>...</rapporto>. Non aggiungere altre intestazioni o saluti esterni al tag.
""";

      final messages = [
        {
          "role": "system",
          "content": "Sei un modulo diagnostico di sistema retro-hacker."
        },
        {"role": "user", "content": prompt},
      ];

      final response = await bridge.generateText(
        modelId: actorModelId,
        messages: messages,
        temperature: 0.7,
        maxTokens: 250,
      );

      // Nel frattempo può essere iniziata un'altra partita.
      if (gameStateNotifier.value.sessionId != finalState.sessionId) return;

      final match = RegExp(r'<rapporto>(.*?)</rapporto>', dotAll: true)
          .firstMatch(response);
      // Senza i tag attesi si tiene il testo, tolti gli altri eventuali tag.
      final report =
          (match?.group(1) ?? response.replaceAll(RegExp(r'<[^>]*>'), ''))
              .trim();
      if (report.isEmpty) return;
      finalDiscursiveReport = report;
      notifyListeners();
    } catch (e) {
      debugPrint("[REPORT] Failed to generate discursive report: $e");
    }
  }

  /// Vero se il bridge ha fatto rispondere un modello diverso da quello richiesto.
  static bool _evaluatorWasReplaced(EvaluatorRunResult result) =>
      result.executionMode != EvaluatorExecutionMode.deterministicPrecheck &&
      result.actualEvaluator != result.requestedEvaluator;

  /// Stato da ripristinare se il turno in corso viene annullato.
  GameState? _stateBeforeTurn;

  /// Annulla la risposta in corso e riporta la partita all'ultimo turno concluso.
  ///
  /// Senza un turno in corso, o se è già stato registrato, non fa nulla.
  void abandonTurn() {
    final before = _stateBeforeTurn;
    if (!_isLoading || before == null) return;
    _invalidatePendingOperations();
    gameStateNotifier.value = before;
    notifyListeners();
  }

  void _invalidatePendingOperations() {
    _operationGeneration++;
    _stateBeforeTurn = null;
    cancelInference?.call();
    _stopVoice();
    _loadingTimer?.cancel();
    _loadingTimer = null;
    _isLoading = false;
  }

  void _emitStep(InferenceStep step, int generation) {
    _loadingTimer?.cancel();
    if (_isStale(generation)) return;

    if (step == InferenceStep.completed) {
      _currentStepMessage = "";
    } else {
      _currentStepMessage =
          step.getRandomMessage(_random, exclude: _currentStepMessage);

      _loadingTimer =
          Timer.periodic(const Duration(milliseconds: 2500), (timer) {
        if (_isStale(generation) || !_isLoading) {
          timer.cancel();
          return;
        }
        _currentStepMessage =
            step.getRandomMessage(_random, exclude: _currentStepMessage);
        notifyListeners();
      });
    }

    notifyListeners();
  }

  Future<void>? _shutdownFuture;

  bool _isClosing = false;

  /// Vero da quando è stato chiesto lo spegnimento, prima ancora di [shutdown]:
  /// da lì in poi non deve partire nessuna installazione.
  bool get isClosing => _isClosing;

  /// Annuncia lo spegnimento agli ascoltatori.
  void beginShutdown() {
    if (_isClosing) return;
    _isClosing = true;
    notifyListeners();
  }

  /// Specifica se la procedura di shutdown delle risorse è stata avviata o completata.
  bool get isShutdown => _shutdownFuture != null;

  /// Esegue la dismissione asincrona e deterministica delle risorse del composition root (single-flight).
  Future<void> shutdown() {
    return _shutdownFuture ??= _performShutdown();
  }

  Future<void> _performShutdown() async {
    _isBootstrapped = false;
    final voice = voiceService;
    voiceService = null;
    if (voice != null) {
      try {
        await voice.dispose();
      } catch (_) {
        debugPrint('[NOTIFIER] Errore durante il rilascio della voce.');
      }
    }
    if (_managedBootstrapDispose != null) {
      final disposeFn = _managedBootstrapDispose!;
      _managedBootstrapDispose = null;
      try {
        await disposeFn();
      } catch (e) {
        debugPrint(
            '[NOTIFIER] Errore durante il shutdown del bootstrap managed: $e');
      }
    }
    if (onDispose != null) {
      final disposeFn = onDispose!;
      onDispose = null;
      try {
        await disposeFn();
      } catch (e) {
        debugPrint('[NOTIFIER] Errore durante il shutdown delle risorse: $e');
        rethrow;
      }
    }
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _invalidatePendingOperations();
    gameStateNotifier.dispose();
    currentNote.dispose();
    channelNotice.dispose();
    if (_shutdownFuture == null) {
      _shutdownFuture = Future.value();
      try {
        _managedBootstrapDispose?.call();
      } catch (_) {}
      try {
        onDispose?.call();
      } catch (_) {}
    }
    super.dispose();
  }
}

/// Provider per consentire ai widget della gerarchia di accedere a [GameControllerNotifier]
/// senza doverlo passare manualmente attraverso i costruttori.
class GameControllerProvider extends InheritedNotifier<GameControllerNotifier> {
  /// Crea un'istanza di [GameControllerProvider].
  const GameControllerProvider({
    super.key,
    required super.notifier,
    required super.child,
  });

  /// Ottiene l'istanza di [GameControllerNotifier] più vicina nel contesto.
  static GameControllerNotifier of(BuildContext context) {
    final provider =
        context.dependOnInheritedWidgetOfExactType<GameControllerProvider>();
    assert(provider != null,
        "Nessun GameControllerProvider trovato nel contesto.");
    return provider!.notifier!;
  }
}
