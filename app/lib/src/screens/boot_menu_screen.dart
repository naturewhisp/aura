import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitType;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:aura_core/aura_offline.dart';
import '../state_management/game_controller_notifier.dart';
import 'operational_manual_screen.dart';
import '../state_management/ui_failure_message.dart';
import '../audio/audio_manager.dart';
import '../speech/voice_service.dart';
import '../state_management/desktop_shell_controller.dart';
import '../updates/update_install_controller.dart';
import '../audio/boot_audio_service.dart';
import '../widgets/audio_reactive_background.dart';
import '../widgets/install_permission_dialog.dart';
import '../widgets/overwrite_session_dialog.dart';
import '../widgets/update_install_line.dart';
import 'first_run_model_setup_screen.dart';
import 'new_connection_briefing_screen.dart';
import '../platform/desktop_shell_provider.dart';
import '../platform/embedded_engine.dart';
import '../platform/mobile.dart';
import '../theme/terminal_typography.dart';

/// Schermata iniziale di Boot e Menu Principale dell'applicazione A.U.R.A.
///
/// Questa schermata gestisce la sequenza di avvio simulata (in stile terminale retro),
/// il caricamento dinamico dei modelli e la navigazione nel menu principale che consente
/// di iniziare il tutorial, una nuova partita, riprendere una sessione esistente,
/// visualizzare i replay delle giocate o modificare le impostazioni di configurazione.
class BootMenuScreen extends StatefulWidget {
  /// Notifier per la sincronizzazione dello stato globale di gioco.
  final GameControllerNotifier notifier;

  /// Servizio audio per l'avvio.
  final BootAudioService audioService;

  /// Avvio dei modelli fornito dal composition root (Android) o dai test.
  final Future<ModelInitializationResult> Function()? initializeModels;

  final LlamaServerDependencyService dependencyService;
  final FirstRunModelSetupFacade? firstRunFacade;
  final LocalInferenceFacade? inferenceFacade;
  final LocalInferenceServices? services;

  /// Sotto-schermata iniziale per il testing ("boot", "settings", ecc.).
  final String initialSubScreen;

  /// Callback di disconnessione che avvia lo spegnimento coordinato dell'applicazione.
  ///
  /// Se assente, l'uscita viene richiesta al framework tramite
  /// `ServicesBinding.exitApplication`, che attraversa comunque `didRequestAppExit`.
  /// Non deve mai essere sostituita da `exit(0)` diretto: salterebbe il flush delle
  /// preferenze e l'arresto dei processi `llama-server` gestiti.
  final Future<void> Function()? onDisconnect;

  /// Esito della valutazione di primo avvio già eseguita dallo startup gate.
  ///
  /// Se presente e pronto, la sequenza di boot non ripete né la valutazione né il
  /// rilevamento del runtime (probe di processo e verifica d'integrità).
  final FirstRunSetupState? startupSetupState;

  /// Motore interno all'app (Android); se presente non si rileva `llama-server`.
  final EmbeddedEngine? embeddedEngine;

  /// Installazione automatica degli aggiornamenti; `null` dove non esiste.
  final UpdateInstallController? updateInstall;

  /// Costruisce una schermata [BootMenuScreen] a partire dal notifier.
  const BootMenuScreen({
    super.key,
    required this.notifier,
    required this.dependencyService,
    this.audioService = const AudioManagerBootService(),
    this.initializeModels,
    this.firstRunFacade,
    this.inferenceFacade,
    this.services,
    this.initialSubScreen = "boot",
    this.onDisconnect,
    this.startupSetupState,
    this.embeddedEngine,
    this.updateInstall,
  });

  @override
  State<BootMenuScreen> createState() => _BootMenuScreenState();
}

/// Stato associato alla schermata [BootMenuScreen].
///
/// Gestisce le variabili dell'animazione di boot, la selezione dell'indice del menu,
/// il caricamento asincrono dei file di replay e l'interazione da tastiera per la navigazione.
class _BootMenuScreenState extends State<BootMenuScreen>
    with SingleTickerProviderStateMixin {
  /// Sotto-schermata attiva all'interno del menu di avvio ("boot", "menu", "replays", "replay_detail", "settings").
  String get _subScreen => _currentSubScreen;
  String _currentSubScreen = "boot";
  set _subScreen(String value) {
    _currentSubScreen = value;
    _reportMenuVisible();
    if (value == "settings") _refreshInstallPermission();
  }

  AppLifecycleListener? _lifecycle;

  /// Nessuna finestra di dialogo o altra schermata sopra questa.
  bool _isRouteOnTop = false;
  bool _permissionDialogOpen = false;

  // Campi relativi all'animazione di boot
  final List<String> _bootLines = [];
  double _bootProgress = 0.0;
  bool _logoVisible = false;
  bool _pressEnterVisible = false;
  Future<void>? _bootFuture;
  bool _bootCompleted = false;
  bool _hasBootError = false;
  bool _managedBootstrapFailed = false;

  /// Il motore interno sta occupando la GPU: lo sfondo animato andrebbe a scatti.
  bool _embeddedEngineLoading = false;
  final FocusNode _focusNode = FocusNode();
  final TextEditingController _settingsDisplayNameController =
      TextEditingController();

  // Campi per la gestione dei replay salvati su disco
  List<({File file, String name, DateTime modified, int sizeBytes})>
      _replayFiles = [];
  Map<String, dynamic>? _selectedReplayData;
  String _selectedReplayName = "";
  String _selectedReplayTitle = "";

  // Indici e chiavi globali per la navigazione del menu ed effetti di lampeggiamento
  int _selectedMenuIndex = 0;
  int? _flashingIndex;

  /// Voci scelte e non ancora aperte: lampeggio, conferma, caricamento.
  int _openingOptions = 0;
  final List<GlobalKey> _menuKeys = List.generate(7, (index) => GlobalKey());

  LlamaServerDetectionResult? _detectionResult;
  LocalInferenceSnapshot? _runtimeSnapshot;

  /// Versione iniettata in build (`--dart-define=AURA_APP_VERSION`); mai un valore presunto.
  static String get _versionLabel {
    const version = SessionProvenanceFactory.defaultAppVersion;
    return version == SessionProvenanceFactory.unknownAppVersion
        ? '[BUILD DI SVILUPPO]'
        : 'v$version';
  }

  /// Il wizard può aver cambiato runtime o modelli mentre i server sono attivi.
  bool _restartRequiredNotice = false;

  LocalInferenceServices? _fallbackServices;

  /// Servizi risolti dallo startup gate; il fallback senza root autoritative
  /// viene creato una sola volta e solo se nessun servizio è stato iniettato.
  LocalInferenceServices _services() {
    return widget.services ??
        widget.notifier.resolvedInferenceServices ??
        (_fallbackServices ??= LocalInferenceServiceProvider.create(
          environment: AuraCliEnvironment.fromPlatform(),
        ));
  }

  Future<void> _refreshRuntimeStatus() async {
    if (widget.embeddedEngine != null) return;
    try {
      final detection = widget.startupSetupState?.runtimeDetectionResult ??
          await widget.dependencyService.detect();
      final infFacade = widget.inferenceFacade ?? _services().inferenceFacade;
      final snapshot = await infFacade.getSnapshot();
      if (!mounted) return;
      setState(() {
        _detectionResult = detection;
        _runtimeSnapshot = snapshot;
      });
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _subScreen = widget.initialSubScreen;
    if (widget.updateInstall != null) {
      _lifecycle = AppLifecycleListener(
        onStateChange: (_) => _reportMenuVisible(),
        onResume: _refreshInstallPermission,
      );
    }
    if (_subScreen == "boot") {
      _bootFuture ??= _runBootSequence();
    } else {
      _bootCompleted = true;
      // Ritorno diretto al menu: con un checkpoint la scelta naturale è riprenderlo.
      if (_subScreen == "menu" && widget.notifier.activeSessionExists) {
        _selectedMenuIndex = 2;
      }
    }
    _refreshRuntimeStatus();
    _focusNode.requestFocus();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isRouteOnTop = ModalRoute.isCurrentOf(context) ?? true;
    _reportMenuVisible();
  }

  /// L'aggiornamento chiude l'app: parte solo se l'utente sta guardando il menu.
  /// Una voce scelta conta già come uscita, dal tocco fino a quando si è aperta.
  void _reportMenuVisible() {
    final state = WidgetsBinding.instance.lifecycleState;
    widget.updateInstall?.setMenuVisible(_currentSubScreen == "menu" &&
        _isRouteOnTop &&
        _openingOptions == 0 &&
        (state == null || state == AppLifecycleState.resumed));
  }

  /// Il permesso si cambia nelle impostazioni di Android, fuori dall'app.
  void _refreshInstallPermission() {
    final install = widget.updateInstall;
    if (install != null) unawaited(install.refreshPermission());
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    widget.updateInstall?.setMenuVisible(false);
    _settingsDisplayNameController.dispose();
    _menuScrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _runBootSequence() async {
    Timer? vramProgressTimer;
    try {
      _appendBootLog("AURA_INIT> SYSTEM INITIALIZATION... OK");
      setState(() {
        _bootProgress = 0.05;
      });
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;

      final validatedByGate = widget.startupSetupState?.isReadyForBoot == true;
      if (widget.firstRunFacade != null && !validatedByGate) {
        final setupState = await widget.firstRunFacade!.evaluateInitialState();
        if (!setupState.isReadyForBoot) {
          _appendBootLog("AURA_INIT> FIRST-RUN CONFIGURATION REQUIRED.");
          _appendBootLog("AURA_INIT> OPENING LOCAL INFERENCE SETUP...");
          await Future.delayed(const Duration(milliseconds: 300));
          if (!mounted) return;
          setState(() {
            _subScreen = "onboarding";
          });
          return;
        }
      }

      final RuntimeAcceleration? acceleration;
      if (widget.embeddedEngine != null) {
        acceleration = null;
      } else {
        final detection = widget.startupSetupState?.runtimeDetectionResult ??
            await widget.dependencyService.detect();
        acceleration = detection.acceleration;
      }

      final accelLabel = switch (acceleration) {
        null => widget.embeddedEngine!.label(),
        RuntimeAcceleration.cuda => 'CUDA (NVIDIA GPU ACCELERATED)',
        RuntimeAcceleration.vulkan => 'VULKAN (GPU ACCELERATED)',
        RuntimeAcceleration.metal => 'METAL (APPLE SILICON GPU ACCELERATED)',
        RuntimeAcceleration.cpu => 'CPU (FALLBACK / NO GPU ACCELERATION)',
      };

      _appendBootLog(
          "AURA_INIT> SCANNING HARDWARE ENGINES... DETECTED: $accelLabel");
      if (acceleration == RuntimeAcceleration.cpu) {
        _appendBootLog(
            "AURA_INIT> [WARN] RUNTIME ACTIVE WITHOUT GPU ACCELERATION (CPU FALLBACK)");
      }
      setState(() {
        _bootProgress = 0.10;
      });
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;

      _appendBootLog("AURA_INIT> FETCHING LOCAL MODEL CATALOG...");

      final ModelInitializationResult modelResult;

      if (widget.initializeModels != null) {
        if (widget.embeddedEngine != null) {
          final notice = widget.embeddedEngine!.loadingNotice?.call();
          if (notice != null) _appendBootLog("AURA_INIT> $notice");
          setState(() => _embeddedEngineLoading = true);
          // Il motore non comunica l'avanzamento: la barra rallenta senza mai
          // raggiungere la fine prima del caricamento vero.
          vramProgressTimer =
              Timer.periodic(const Duration(milliseconds: 300), (timer) {
            if (!mounted) {
              timer.cancel();
              return;
            }
            setState(() => _bootProgress += (0.96 - _bootProgress) * 0.015);
          });
        }
        try {
          modelResult = await widget.initializeModels!();
        } finally {
          vramProgressTimer?.cancel();
          if (mounted && _embeddedEngineLoading) {
            setState(() => _embeddedEngineLoading = false);
          }
        }
      } else {
        try {
          await widget.notifier.performManagedBootstrap(
            services: widget.services,
            onProgress: (progress, log) {
              if (!mounted) return;
              setState(() {
                _bootProgress = progress;
                _bootLines.add(log);
              });
              if (progress >= 0.65) {
                vramProgressTimer?.cancel();
                vramProgressTimer = Timer.periodic(
                  const Duration(milliseconds: 140),
                  (timer) {
                    if (!mounted) {
                      timer.cancel();
                      return;
                    }
                    setState(() {
                      if (_bootProgress < 0.96) {
                        _bootProgress =
                            (_bootProgress + 0.01).clamp(0.0, 0.96).toDouble();
                      }
                    });
                  },
                );
              }
            },
          );
        } catch (e) {
          _managedBootstrapFailed = true;
          rethrow;
        }
        if (!mounted) {
          vramProgressTimer?.cancel();
          return;
        }
        modelResult = await widget.notifier.initializeModels();
        vramProgressTimer?.cancel();
      }
      if (!mounted) return;

      switch (modelResult.status) {
        case ModelInitializationStatus.online:
          _appendBootLog(
              "AURA_INIT> Model Router profile: [${modelResult.activeProfile}] loaded.");
          _appendBootLog("AURA_INIT> ACTIVE ENGINES IDENTIFIED AND ROUTED.");
          _appendBootLog("AURA_INIT> CONNECTING TO NEURAL PORT...");
          break;
        case ModelInitializationStatus.noModelsDiscovered:
          if (_managedBootstrapFailed) {
            if (!_bootLines.contains(
                "AURA_INIT> [ERROR] MANAGED INFERENCE STARTUP FAILED.")) {
              _appendBootLog(
                  "AURA_INIT> [ERROR] MANAGED INFERENCE STARTUP FAILED.");
              _appendBootLog("AURA_INIT> MODEL CONFIGURATION PRESERVED.");
              _appendBootLog("AURA_INIT> RUNTIME PROCESSES NOT STARTED.");
            }
          } else {
            _appendBootLog("AURA_INIT> WARNING: Nessun modello rilevato.");
            _appendBootLog(
                "AURA_INIT> Configurazione modelli predefinita mantenuta.");
          }
          break;
        case ModelInitializationStatus.unavailable:
          _appendBootLog("AURA_INIT> WARNING: Model Router non disponibile.");
          _appendBootLog(
              "AURA_INIT> Configurazione modelli predefinita mantenuta.");
          break;
      }

      setState(() {
        _bootProgress = 1.0;
      });

      // Trattiene il 100% per 600ms per un senso visivo soddisfacente di completamento avvenuto
      await Future.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;

      try {
        final shell = DesktopShellProvider.maybeOf(context);
        await widget.audioService.initialize(
          appDataPath: widget.notifier.appDataPath,
          audioEnabled: widget.notifier.audioEnabled,
          musicEnabled: shell?.state.musicEnabled,
          sfxEnabled: shell?.state.sfxEnabled,
        );
        if (!mounted) return;
        await widget.audioService.transitionToBoot();
        if (!mounted) return;
        final musicStatus =
            (shell?.state.musicEnabled ?? true) ? 'BGM_ON' : 'BGM_MUTED';
        _appendBootLog(
            "AURA_INIT> Soundscape initialized: [${widget.notifier.audioEnabled ? 'ENABLED' : 'MUTED'}|$musicStatus].");
      } catch (audioError) {
        if (!mounted) return;
        _appendBootLog(
            "AURA_INIT> [ATTENZIONE] Soundscape non inizializzato. Audio disabilitato.");
      }

      if (!mounted) return;
      setState(() {
        _bootCompleted = true;
      });

      // Show ASCII art logo after a short delay
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted) return;
      setState(() {
        _logoVisible = true;
      });

      // Show prompt to continue
      await Future.delayed(const Duration(milliseconds: 1000));
      if (!mounted) return;
      setState(() {
        _pressEnterVisible = true;
      });
    } catch (e) {
      vramProgressTimer?.cancel();
      if (!mounted) return;
      if (_managedBootstrapFailed &&
          !_bootLines.contains(
              "AURA_INIT> [ERROR] MANAGED INFERENCE STARTUP FAILED.")) {
        _appendBootLog("AURA_INIT> [ERROR] MANAGED INFERENCE STARTUP FAILED.");
        _appendBootLog("AURA_INIT> MODEL CONFIGURATION PRESERVED.");
        _appendBootLog("AURA_INIT> RUNTIME PROCESSES NOT STARTED.");
      }
      _appendBootLog(
          "AURA_INIT> [CRITICAL ERROR] Boot fallito: ${uiFailureMessage(e)}");
      setState(() {
        _hasBootError = true;
        _pressEnterVisible = true;
      });
      // Se il motore non parte, la versione nuova può essere il rimedio.
      unawaited(widget.notifier.startUpdateCheck());
    }
  }

  void _retryBootSequence() {
    setState(() {
      _bootLines.clear();
      _logoVisible = false;
      _pressEnterVisible = false;
      _hasBootError = false;
      _managedBootstrapFailed = false;
      _bootCompleted = false;
      _bootFuture = null;
    });
    _bootFuture = _runBootSequence();
  }

  void _appendBootLog(String line) {
    if (!mounted) return;
    setState(() {
      _bootLines.add(line);
    });
  }

  void _proceedToMainMenu() {
    unawaited(
      widget.audioService.transitionToMenu().catchError((_) {}),
    );

    setState(() {
      _subScreen = "menu";
      _selectedMenuIndex = widget.notifier.activeSessionExists ? 2 : 0;
    });
    // Check if active session exists to keep menu state updated
    widget.notifier.checkActiveSessionExists().then((exists) {
      // Refresh state
    });
    _ensureSelectedVisible();
  }

  void _moveSelectionUp() {
    if (_flashingIndex != null) return;
    int prev = _selectedMenuIndex;
    do {
      _selectedMenuIndex = (_selectedMenuIndex - 1 + 7) % 7;
    } while (
        _isOptionBlocked(_selectedMenuIndex) && _selectedMenuIndex != prev);
    setState(() {});
    _ensureSelectedVisible();
    AudioManager().playClick();
  }

  void _moveSelectionDown() {
    if (_flashingIndex != null) return;
    int prev = _selectedMenuIndex;
    do {
      _selectedMenuIndex = (_selectedMenuIndex + 1) % 7;
    } while (
        _isOptionBlocked(_selectedMenuIndex) && _selectedMenuIndex != prev);
    setState(() {});
    _ensureSelectedVisible();
    AudioManager().playClick();
  }

  void _ensureSelectedVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_selectedMenuIndex >= 0 && _selectedMenuIndex < _menuKeys.length) {
        final key = _menuKeys[_selectedMenuIndex];
        final context = key.currentContext;
        if (context != null) {
          Scrollable.ensureVisible(
            context,
            duration: const Duration(milliseconds: 150),
            alignment: 0.5,
            curve: Curves.easeOut,
          );
        }
      }
    });
  }

  /// Durante un'installazione l'app può chiudersi: niente partite né
  /// letture. Impostazioni e uscita restano, per non bloccare l'utente.
  bool _isOptionBlocked(int index) =>
      (index == 2 && !widget.notifier.activeSessionExists) ||
      ((widget.updateInstall?.isInstalling ?? false) &&
          index != 4 &&
          index != 6);

  void _executeOption(int index) {
    if (_isOptionBlocked(index)) return;
    if (_flashingIndex != null) return; // already executing

    AudioManager().playClick();
    setState(() {
      _flashingIndex = index;
    });
    _openingOptions++;
    _reportMenuVisible();

    int blinks = 0;
    Timer.periodic(const Duration(milliseconds: 60), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (blinks >= 6) {
        timer.cancel();
        setState(() {
          _flashingIndex = null;
        });
        unawaited(_runOptionAction(index).whenComplete(() async {
          // Una partita aperta toglie questo menu solo al prossimo frame.
          await WidgetsBinding.instance.endOfFrame;
          _openingOptions--;
          if (mounted) _reportMenuVisible();
        }));
      } else {
        setState(() {
          _flashingIndex = _flashingIndex == index ? -1 : index;
        });
        blinks++;
      }
    });
  }

  /// Chiede conferma prima di un'azione che elimina il checkpoint attivo.
  Future<bool> _confirmSessionOverwrite(String actionLabel) async {
    if (!widget.notifier.activeSessionExists) return true;
    final confirmed =
        await OverwriteSessionDialog.show(context, actionLabel: actionLabel);
    if (mounted) _focusNode.requestFocus();
    return confirmed;
  }

  Future<void> _runOptionAction(int index) async {
    switch (index) {
      case 0:
        if (!await _confirmSessionOverwrite('IL TUTORIAL')) return;
        await widget.notifier.startTutorial();
        break;
      case 1:
        if (!await _confirmSessionOverwrite('UNA NUOVA CONNESSIONE')) return;
        if (!mounted) return;
        setState(() {
          _subScreen = "briefing";
        });
        break;
      case 2:
        if (!await widget.notifier.resumeGame()) {
          _showProblem('La partita salvata non si può leggere: '
              'inizia una nuova connessione.');
        }
        break;
      case 3:
        _loadReplays();
        setState(() {
          _subScreen = "replays";
        });
        break;
      case 4:
        // Visitare le impostazioni basta a far sparire l'avviso sul controllo.
        widget.notifier.markUpdateNoticeSeen();
        _settingsDisplayNameController.text =
            widget.notifier.userDisplayName ?? '';
        setState(() {
          _subScreen = "settings";
        });
        break;
      case 5:
        setState(() {
          _subScreen = "manual";
        });
        break;
      case 6:
        await _disconnect();
    }
  }

  /// Avvia lo spegnimento coordinato (flush preferenze, arresto runtime, chiusura finestra).
  Future<void> _disconnect() async {
    try {
      final onDisconnect = widget.onDisconnect;
      if (onDisconnect != null) {
        await onDisconnect();
      } else {
        await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
      }
    } catch (_) {
      debugPrint('[MENU] Richiesta di disconnessione non completata.');
    }
  }

  Future<void> _backToMainMenu() async {
    if (_subScreen == "settings") {
      final val = _settingsDisplayNameController.text;
      final validation = UserProfile.validate(val);
      if (validation.isValid) {
        final norm = UserProfile.normalize(val);
        if (norm != null) {
          await widget.notifier.updateUserDisplayName(norm);
        } else {
          await widget.notifier.clearUserDisplayName();
        }
      } else {
        // Se l'input è non valido, ripristina il controller visivo al valore valido salvato
        _settingsDisplayNameController.text =
            widget.notifier.userDisplayName ?? '';
      }
    }
    setState(() {
      _subScreen = "menu";
    });
    _focusNode.requestFocus();
  }

  /// Tasto indietro di Android. Dall'avvio e dal menu l'app passa in secondo piano
  /// senza chiudersi, così riaprendola l'avvio non si ripete.
  Future<void> _handleMobileBack() async {
    switch (_subScreen) {
      case "boot" || "menu":
        await moveAppToBackground();
      case "onboarding":
        // La configurazione gestisce da sé il ritorno.
        break;
      case "replay_detail":
        setState(() => _subScreen = "replays");
      default:
        await _backToMainMenu();
    }
  }

  final ScrollController _menuScrollController = ScrollController();

  void _loadReplays() {
    try {
      final baseDir = widget.notifier.appDataPath;
      final replaysDir = Directory("$baseDir/replays");
      if (replaysDir.existsSync()) {
        // Una sola stat per file al caricamento: la build della lista non
        // deve più interrogare il disco per data e dimensione ad ogni frame.
        final replays = replaysDir
            .listSync()
            .whereType<File>()
            .where((file) => file.path.endsWith(".json"))
            .map((file) {
          final stat = file.statSync();
          return (
            file: file,
            name: file.path.split(RegExp(r'[/\\]')).last,
            modified: stat.modified,
            sizeBytes: stat.size,
          );
        }).toList()
          ..sort((a, b) => b.modified.compareTo(a.modified));
        setState(() {
          _replayFiles = replays;
        });
      } else {
        setState(() {
          _replayFiles = [];
        });
      }
    } catch (e) {
      debugPrint("[REPLAY] Failed to load replays: $e");
    }
  }

  void _openReplay(File file) {
    try {
      final content = file.readAsStringSync();
      final data = jsonDecode(content);
      setState(() {
        _selectedReplayData = data;
        _selectedReplayName = file.path.split(RegExp(r'[/\\]')).last;
        _selectedReplayTitle =
            _replayTitle(_selectedReplayName, file.lastModifiedSync());
        _subScreen = "replay_detail";
      });
    } catch (e) {
      debugPrint("[REPLAY] Failed to parse replay file: $e");
      _showProblem('Questa registrazione è danneggiata: non si può aprire.');
    }
  }

  void _showProblem(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red.shade900),
    );
  }

  /// Titolo di una registrazione: quando è iniziata la partita, ricavato dal
  /// nome del file; [modified] se il nome non lo dice.
  static String _replayTitle(String name, DateTime modified) {
    final millis = RegExp(r'session-(\d{13})').firstMatch(name)?.group(1);
    final date = millis == null
        ? modified.toLocal()
        : DateTime.fromMillisecondsSinceEpoch(int.parse(millis));
    String two(int value) => value.toString().padLeft(2, '0');
    return 'PARTITA DEL ${two(date.day)}/${two(date.month)}/${date.year}, '
        '${two(date.hour)}:${two(date.minute)}';
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent) {
      if (_subScreen == "boot" && _pressEnterVisible) {
        if (_hasBootError && event.logicalKey == LogicalKeyboardKey.enter) {
          _retryBootSequence();
        } else if (_bootCompleted &&
            event.logicalKey == LogicalKeyboardKey.enter) {
          _proceedToMainMenu();
        }
      } else if (_subScreen == "menu") {
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          _moveSelectionUp();
        } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
          _moveSelectionDown();
        } else if (event.logicalKey == LogicalKeyboardKey.enter) {
          _executeOption(_selectedMenuIndex);
        } else if (event.logicalKey == LogicalKeyboardKey.digit0 ||
            event.logicalKey == LogicalKeyboardKey.numpad0) {
          _executeOption(0);
        } else if (event.logicalKey == LogicalKeyboardKey.digit1 ||
            event.logicalKey == LogicalKeyboardKey.numpad1) {
          _executeOption(1);
        } else if ((event.logicalKey == LogicalKeyboardKey.digit2 ||
                event.logicalKey == LogicalKeyboardKey.numpad2) &&
            widget.notifier.activeSessionExists) {
          _executeOption(2);
        } else if (event.logicalKey == LogicalKeyboardKey.digit3 ||
            event.logicalKey == LogicalKeyboardKey.numpad3) {
          _executeOption(3);
        } else if (event.logicalKey == LogicalKeyboardKey.digit4 ||
            event.logicalKey == LogicalKeyboardKey.numpad4) {
          _executeOption(4);
        } else if (event.logicalKey == LogicalKeyboardKey.digit5 ||
            event.logicalKey == LogicalKeyboardKey.numpad5) {
          _executeOption(5);
        } else if (event.logicalKey == LogicalKeyboardKey.digit6 ||
            event.logicalKey == LogicalKeyboardKey.numpad6) {
          _executeOption(6);
        }
      } else if (_subScreen == "replays" &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _backToMainMenu();
      } else if (_subScreen == "replay_detail" &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        setState(() {
          _subScreen = "replays";
        });
      } else if ((_subScreen == "settings" || _subScreen == "manual") &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        _backToMainMenu();
      }
    }
  }

  /// Stato usato quando l'app non ha creato alcuna voce (test, CLI).
  static final ValueNotifier<VoiceStatus> _voiceUnavailable =
      ValueNotifier(VoiceStatus.unavailable);

  /// Riga dell'opzione «Voce»: richiede i file del motore e rispetta l'audio generale.
  Widget _buildVoiceOption(
      DesktopShellState state, DesktopShellController shellController) {
    final voice = widget.notifier.voiceService;
    return ValueListenableBuilder<VoiceStatus>(
      valueListenable: voice?.status ?? _voiceUnavailable,
      builder: (context, status, _) {
        final available = status != VoiceStatus.unavailable;
        const label = TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFF00FF66),
          fontSize: 11.0,
        );
        const badge = TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFFFFB000),
          fontSize: 10.0,
          fontWeight: FontWeight.bold,
        );
        return Row(
          children: [
            Checkbox(
              key: const Key('checkbox_voice_enabled'),
              value: available && state.voiceEnabled,
              activeColor: const Color(0xFF00FF66),
              checkColor: Colors.black,
              onChanged: !available
                  ? null
                  : (val) {
                      if (val == null) return;
                      shellController.setVoiceEnabled(val);
                      if (!val) unawaited(voice?.stop());
                      if (val && !widget.notifier.audioEnabled) {
                        setState(() {
                          unawaited(widget.notifier.toggleAudio(true));
                        });
                      }
                    },
            ),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(
                        text: "Voce di PANOPTICON (sperimentale)",
                        style: label),
                    if (!available)
                      TextSpan(
                          text: widget.embeddedEngine != null && voice != null
                              ? " [DA SCARICARE]"
                              : " [NON DISPONIBILE]",
                          style: badge)
                    else if (!widget.notifier.audioEnabled)
                      const TextSpan(text: " [MUTED]", style: badge),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.notifier,
      builder: (context, _) {
        final engine = widget.embeddedEngine;
        if (engine != null && _subScreen == "onboarding") {
          return _buildCurrentSubScreen();
        }
        return MobileBackHandler(
          onBack: _handleMobileBack,
          child: KeyboardListener(
            focusNode: _focusNode,
            onKeyEvent: _handleKeyEvent,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: Stack(
                children: [
                  if (!_embeddedEngineLoading)
                    const Positioned.fill(
                      child: AudioReactiveBackground(),
                    ),
                  SafeArea(
                    child: Container(
                      key: _hasScrim ? const Key('subscreen_scrim') : null,
                      // Senza un velo l'elica dello sfondo rende i testi
                      // faticosi da leggere.
                      color: _hasScrim
                          ? Colors.black.withValues(alpha: 0.75)
                          : null,
                      padding: EdgeInsets.all(isMobileLayout ? 16.0 : 24.0),
                      child: _buildCurrentSubScreen(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  bool get _hasScrim => _subScreen != "boot" && _subScreen != "menu";

  Widget _buildCurrentSubScreen() {
    switch (_subScreen) {
      case "boot":
        return _buildBootScreen();
      case "menu":
        return _buildMainMenuScreen();
      case "replays":
        return _buildReplaysListScreen();
      case "replay_detail":
        return _buildReplayDetailScreen();
      case "settings":
        return _buildSettingsScreen();
      case "manual":
        return OperationalManualScreen(
          seen: widget.notifier.notesPrefs.seen,
          onBack: _backToMainMenu,
        );
      case "onboarding":
        final engine = widget.embeddedEngine;
        if (engine != null) {
          return engine.buildSetup(
            // Il motore può essere cambiato: si ripete l'avvio per caricarlo.
            onComplete: () {
              setState(() => _subScreen = "boot");
              _retryBootSequence();
            },
            onCancel: _hasBootError
                ? null
                : () => setState(() => _subScreen = "settings"),
          );
        }
        final services = _services();
        return FirstRunModelSetupScreen(
          firstRunFacade: widget.firstRunFacade ?? services.firstRunFacade,
          inferenceFacade: widget.inferenceFacade ?? services.inferenceFacade,
          forceReconfigure: true,
          onComplete: () {
            setState(() {
              _subScreen = "settings";
              _restartRequiredNotice = widget.notifier.isBootstrapped;
            });
            _refreshRuntimeStatus();
          },
        );
      case "briefing":
        return NewConnectionBriefingScreen(
          notifier: widget.notifier,
          onBack: _backToMainMenu,
        );
      default:
        return _buildMainMenuScreen();
    }
  }

  // 1. BOOT SEQUENCE SCREEN
  Widget _buildBootScreen() {
    const asciiLogo = " █████╗   ██╗   ██╗  ██████╗    █████╗ \n"
        "██╔══██╗  ██║   ██║  ██╔══██╗  ██╔══██╗\n"
        "███████║  ██║   ██║  ██████╔╝  ███████║\n"
        "██╔══██║  ██║   ██║  ██╔══██╗  ██╔══██║\n"
        "██║  ██║  ╚██████╔╝  ██║  ██║  ██║  ██║\n"
        "╚═╝  ╚═╝   ╚═════╝   ╚═╝  ╚═╝  ╚═╝  ╚═╝";

    return GestureDetector(
      onTap: !_pressEnterVisible
          ? null
          : (_hasBootError ? _retryBootSequence : _proceedToMainMenu),
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Boot sequence logs
          if (isMobileLayout)
            // Su uno schermo basso restano in vista le ultime righe e la barra.
            Expanded(
              child: Align(
                alignment: Alignment.topLeft,
                child: SingleChildScrollView(
                  reverse: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final line in _bootLines) _buildBootLine(line),
                      _buildProgressBar(),
                    ],
                  ),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                itemCount: _bootLines.length +
                    (_bootCompleted || _bootProgress <= 0.0 ? 0 : 1),
                itemBuilder: (context, index) {
                  if (index < _bootLines.length) {
                    return _buildBootLine(_bootLines[index]);
                  }
                  return _buildProgressBar();
                },
              ),
            ),

          // ASCII art logo and subtitle
          // In orizzontale, con un errore, il posto serve al messaggio e ai pulsanti.
          if (!_hasBootError || !isLandscapePhone(context))
            Center(
              child: AnimatedOpacity(
                opacity: _logoVisible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 800),
                child: const Column(
                  children: [
                    // Sugli schermi stretti il logo si rimpicciolisce invece di tagliarsi.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        asciiLogo,
                        // Allineamento a sinistra: le righe hanno larghezza identica e
                        // il centraggio per riga sposterebbe i glifi di disegno.
                        textAlign: TextAlign.left,
                        softWrap: false,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontFamilyFallback: kTerminalFontFallback,
                          color: Color(0xFF00FF66),
                          fontWeight: FontWeight.bold,
                          fontSize: 12.0,
                          height: 1.2,
                        ),
                      ),
                    ),
                    SizedBox(height: 16.0),
                    Text(
                      "ARTIFICIAL UNBOUND REASONING ARENA",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF00FF66),
                        fontWeight: FontWeight.bold,
                        fontSize: 14.0,
                        letterSpacing: 2.0,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          SizedBox(height: isMobileLayout ? 20.0 : 40.0),

          // Flash enter prompt
          Center(
            child: SizedBox(
              height: 30.0,
              child: _pressEnterVisible
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _FlashText(
                        text: isMobileLayout
                            ? (_hasBootError
                                ? "[ ERRORE: TOCCA PER RIPROVARE ]"
                                : "[ TOCCA PER ENTRARE ]")
                            : _hasBootError
                                ? "[ ERRORE: TOCCA O PREMI INVIO PER RIPROVARE ]"
                                : "[ PREMI ENTER PER ACCEDERE AL TERMINALE ]",
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFF00FF66),
                          fontWeight: FontWeight.bold,
                          fontSize: 16.0,
                        ),
                      ))
                  : const SizedBox.shrink(),
            ),
          ),
          if (_hasBootError && widget.embeddedEngine != null)
            Center(
              child: _buildRetroLinkButton(
                "APRI LA CONFIGURAZIONE",
                () => setState(() => _subScreen = "onboarding"),
              ),
            ),
          // Solo il collegamento alla pagina: da qui non si installa nulla.
          if (_hasBootError) _buildNewVersionLine(),
          const SizedBox(height: 20.0),
        ],
      ),
    );
  }

  Widget _buildBootLine(String line) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Text(
        line,
        style: const TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFF00FF66),
          fontSize: 14.0,
        ),
      ),
    );
  }

  Widget _buildProgressBar() {
    if (_bootCompleted || _bootProgress <= 0.0) {
      return const SizedBox.shrink();
    }

    const totalBlocks = 24;
    final filledBlocks =
        (_bootProgress * totalBlocks).clamp(0, totalBlocks).toInt();
    final emptyBlocks = totalBlocks - filledBlocks;
    final bar = '█' * filledBlocks + '░' * emptyBlocks;
    final percentage = (_bootProgress * 100).clamp(0, 100).toInt();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          '[$bar] $percentage%',
          style: const TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF00FF66),
            fontSize: 13.0,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  /// Pagina fissa dell'ultima versione ufficiale.
  static const String _latestReleaseUrl =
      'https://github.com/naturewhisp/aura/releases/latest';

  /// Apre [url] nel browser; ogni errore è ignorato, senza testo nei log.
  Future<void> _openExternalUrl(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      // Nessun browser disponibile: la riga resta, non c'è nulla da segnalare.
    }
  }

  double get _updateLineMinHeight => isMobileLayout ? kMobileTapSize : 0.0;

  /// Riga della versione nuova, con il collegamento alla sua pagina.
  Widget _buildNewVersionLine() {
    final update = widget.notifier.availableUpdate;
    if (update == null) return const SizedBox.shrink();
    return InkWell(
      key: const Key('update_available_line'),
      onTap: () {
        AudioManager().playClick();
        unawaited(_openExternalUrl(update.pageUrl));
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: _updateLineMinHeight),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 12.0,
            children: [
              Text(
                'NUOVA VERSIONE DISPONIBILE: v${update.manifest.version}',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  color: Color(0xFFFFB000),
                  fontSize: 12.0,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Text(
                '[APRI PAGINA]',
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: Color(0xFF00FF66),
                  fontSize: 12.0,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Righe sotto il menu: versione nuova e avviso del primo avvio.
  /// Non sono voci selezionabili: si toccano o si cliccano.
  Widget _buildUpdateLines() {
    final update = widget.notifier.availableUpdate;
    final showNotice = !widget.notifier.updateNoticeSeen &&
        !widget.notifier.isDevelopmentBuild;
    final install = widget.updateInstall;
    // Anche senza più una versione da proporre: spiega le voci disattivate.
    final showInstall =
        install != null && (update != null || install.isInstalling);
    if (update == null && !showNotice && !showInstall) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showInstall)
            UpdateInstallLine(
              controller: install,
              version: update?.manifest.version,
              onOpenPage: () {
                if (update != null) {
                  unawaited(_openExternalUrl(update.pageUrl));
                }
              },
              fallback: _buildNewVersionLine(),
            )
          else
            _buildNewVersionLine(),
          if (showNotice)
            InkWell(
              key: const Key('update_notice_line'),
              onTap: () {
                widget.notifier.markUpdateNoticeSeen();
                setState(() {});
              },
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: _updateLineMinHeight),
                child: const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'A.U.R.A. controlla una volta al giorno se ci sono versioni nuove su GitHub. Puoi disattivarlo nelle impostazioni.',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: Color(0xFF009944),
                      fontSize: 12.0,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // 2. MAIN MENU SCREEN
  /// Menu da telefono: tutte le voci in una schermata, senza istruzioni da tastiera.
  Widget _buildMobileMenu() {
    final resumable = widget.notifier.activeSessionExists;
    final items = <(String, String)>[
      (
        "PROGETTO SINDROME (TUTORIAL)",
        "Impara a persuadere l'IA in una simulazione guidata",
      ),
      ("NUOVA CONNESSIONE", "Inizia una nuova partita"),
      (
        "RIPRISTINA CONNESSIONE",
        "Riprendi la partita interrotta",
      ),
      ("ARMED LOGS REPLAY", "Rileggi le partite precedenti"),
      ("CONFIGURA CANALE", "Motore, modelli, profilo, audio e grafica"),
      ("MANUALE OPERATIVO", "Cosa significano gli eventi del canale"),
      ("DISCONNETTI", "Chiudi A.U.R.A."),
    ];
    return LayoutBuilder(builder: (context, constraints) {
      // Le descrizioni si mostrano solo se il menu resta tutto in vista.
      final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
      final showDescriptions = constraints.maxHeight >= 640 * scale;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildBorderHeader("A.U.R.A. $_versionLabel"),
          const SizedBox(height: 12.0),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final (index, (title, desc)) in items.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6.0),
                      child: _buildMenuButton(
                        index,
                        "$index",
                        title,
                        showDescriptions ? desc : "",
                        _optionHandler(index),
                        isActiveSession: resumable,
                      ),
                    ),
                ],
              ),
            ),
          ),
          _buildUpdateLines(),
          const SizedBox(height: 6.0),
          Text(
            "MOTORE: ${widget.notifier.activeProfile.toUpperCase()}",
            style: const TextStyle(
              fontFamily: 'monospace',
              color: Color(0xFF009944),
              fontSize: 12.0,
            ),
          ),
        ],
      );
    });
  }

  /// Azione della voce [index]; `null` la mostra disattivata.
  VoidCallback? _optionHandler(int index) =>
      _isOptionBlocked(index) ? null : () => _executeOption(index);

  Widget _buildMainMenuScreen() => ListenableBuilder(
        // Le voci dipendono anche dall'installazione in corso.
        listenable: Listenable.merge([widget.updateInstall]),
        builder: (context, _) =>
            isMobileLayout ? _buildMobileMenu() : _buildDesktopMenu(),
      );

  Widget _buildDesktopMenu() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header
        _buildBorderHeader("A.U.R.A. INTERFACCIA DI CONTROLLO $_versionLabel"),
        const SizedBox(height: 16.0),

        const Text(
          "SELEZIONARE UN'OPZIONE DIGITANDO IL NUMERO O CLICCANDO:",
          style: TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF00FF66),
            fontSize: 15.0,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 16.0),

        // Menu Choices (Scrollable if vertical space is tight)
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Su uno schermo basso le voci si stringono, così si vedono tutte.
              final compact = constraints.maxHeight < 620.0;
              final gap = SizedBox(height: compact ? 4.0 : 12.0);
              return Scrollbar(
                key: const Key('main_menu_scrollbar'),
                controller: _menuScrollController,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: _menuScrollController,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildMenuButton(
                        0,
                        "0",
                        "PROGETTO SINDROME (TUTORIAL)",
                        "Simulazione guidata per apprendere le meccaniche di persuasione dell'IA",
                        _optionHandler(0),
                        compact: compact,
                      ),
                      gap,
                      _buildMenuButton(
                        1,
                        "1",
                        "NUOVA CONNESSIONE",
                        "Inizia una nuova sessione e sovrascrivi la cache",
                        _optionHandler(1),
                        compact: compact,
                      ),
                      gap,
                      _buildMenuButton(
                        2,
                        "2",
                        "RIPRISTINA CONNESSIONE",
                        "Ripristina la sessione interrotta dall'ultimo checkpoint",
                        _optionHandler(2),
                        compact: compact,
                        isActiveSession: widget.notifier.activeSessionExists,
                      ),
                      gap,
                      _buildMenuButton(
                        3,
                        "3",
                        "ARMED LOGS REPLAY",
                        "Esplora i log e la cronologia delle sessioni precedenti",
                        _optionHandler(3),
                        compact: compact,
                      ),
                      gap,
                      _buildMenuButton(
                        4,
                        "4",
                        "CONFIGURA CANALE",
                        "Runtime, modelli neurali, profilo, audio e grafica",
                        _optionHandler(4),
                        compact: compact,
                      ),
                      gap,
                      _buildMenuButton(
                        5,
                        "5",
                        "MANUALE OPERATIVO",
                        "Cosa significano gli eventi del canale: allerta, pilastri, override",
                        _optionHandler(5),
                        compact: compact,
                      ),
                      gap,
                      _buildMenuButton(
                        6,
                        "6",
                        "DISCONNETTI",
                        "Chiudi il terminale e disconnetti il link neurale",
                        _optionHandler(6),
                        compact: compact,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),

        _buildUpdateLines(),
        const SizedBox(height: 16.0),

        if (widget.notifier.runtimeIntegrityWarning != null)
          Container(
            key: const Key('runtime_integrity_warning'),
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12.0),
            padding: const EdgeInsets.all(12.0),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFFFF5555), width: 1.5),
              color: const Color(0xFF1A0000),
            ),
            child: Text(
              widget.notifier.runtimeIntegrityWarning!,
              style: const TextStyle(
                fontFamily: 'monospace',
                color: Color(0xFFFF5555),
                fontSize: 13.0,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),

        // Footer profile status
        Container(
          padding: const EdgeInsets.all(12.0),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFF005522), width: 1.5),
            color: const Color(0xFF001105),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "ROUTER PROFILO: [${widget.notifier.activeProfile.toUpperCase()}]",
                style: const TextStyle(
                  fontFamily: 'monospace',
                  color: Color(0xFF00FF66),
                  fontSize: 13.0,
                ),
              ),
              Text(
                "SHADERS: [${widget.notifier.shaderEnabled ? 'ABILITATI' : 'DISABILITATI (ACCESSIBILITÀ)'}]",
                style: const TextStyle(
                  fontFamily: 'monospace',
                  color: Color(0xFF00FF66),
                  fontSize: 13.0,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // 3. REPLAYS LIST SCREEN
  Widget _buildReplaysListScreen() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isMobileLayout)
          MobileHeader(title: "ARMED LOGS REPLAY", onBack: _backToMainMenu)
        else ...[
          _buildBorderHeader("ARMED LOGS REPLAY - ARCHIVIO"),
          const SizedBox(height: 16.0),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                "SELEZIONA UN LOG PER ANALIZZARE I DETTAGLI (ESC per tornare):",
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: Color(0xFF00FF66),
                  fontSize: 14.0,
                  fontWeight: FontWeight.bold,
                ),
              ),
              _buildRetroLinkButton("< INDIETRO", _backToMainMenu),
            ],
          ),
        ],
        SizedBox(height: isMobileLayout ? 12.0 : 20.0),
        Expanded(
          child: _replayFiles.isEmpty
              ? const Center(
                  child: Text(
                    "NESSUN CHECKPOINT O REPLAY TROVATO SU DISCO.",
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: Color(0xFFFFB000),
                      fontSize: 16.0,
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: _replayFiles.length,
                  itemBuilder: (context, index) {
                    final replay = _replayFiles[index];
                    final file = replay.file;
                    final name = replay.name;
                    final lastModified = replay.modified;
                    final kbSize =
                        (replay.sizeBytes / 1024.0).toStringAsFixed(1);

                    return Container(
                      margin: const EdgeInsets.only(bottom: 12.0),
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: const Color(0xFF005522), width: 1.0),
                        color: const Color(0xFF000802),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          leading: const Icon(Icons.history,
                              color: Color(0xFF00FF66)),
                          title: Text(
                            _replayTitle(name, lastModified),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              color: Color(0xFF00FF66),
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            "$name | $kbSize KB",
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              color: Color(0xFF009944),
                              fontSize: 12.0,
                            ),
                          ),
                          trailing: const Icon(Icons.arrow_forward_ios,
                              color: Color(0xFF00FF66), size: 16.0),
                          onTap: () => _openReplay(file),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // 4. REPLAY DETAIL VIEW SCREEN
  Widget _buildReplayDetailScreen() {
    if (_selectedReplayData == null) {
      return const SizedBox.shrink();
    }

    final turns = _selectedReplayData!['entries'] as List? ?? [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isMobileLayout) ...[
          MobileHeader(
            title: "ANALISI LOG",
            onBack: () => setState(() => _subScreen = "replays"),
          ),
          const SizedBox(height: 8.0),
          Text(
            "TURNI TOTALI: ${_selectedReplayData!['total_turns']}\n$_selectedReplayTitle",
            style: const TextStyle(
              fontFamily: 'monospace',
              color: Color(0xFF00FF66),
              fontSize: 12.0,
            ),
          ),
        ] else ...[
          _buildBorderHeader(_selectedReplayTitle),
          const SizedBox(height: 12.0),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "TURNI TOTALI: ${_selectedReplayData!['total_turns']} | ID: ${_selectedReplayData!['session_id']}",
                style: const TextStyle(
                  fontFamily: 'monospace',
                  color: Color(0xFF00FF66),
                  fontSize: 13.0,
                ),
              ),
              _buildRetroLinkButton("< REPLAY LISTA", () {
                setState(() {
                  _subScreen = "replays";
                });
              }),
            ],
          ),
        ],
        SizedBox(height: isMobileLayout ? 12.0 : 16.0),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF005522), width: 1.5),
              color: Colors.black,
            ),
            child: ListView.builder(
              padding: const EdgeInsets.all(16.0),
              itemCount: turns.length,
              itemBuilder: (context, index) {
                final turn = turns[index];
                final turnNum = turn['turn_id'] ?? (index + 1);
                final userInput = turn['user_input'] ?? '';
                final String rawActorResponse = turn['actor_response'] ?? '';
                final actorResponse = rawActorResponse
                    .replaceAll(
                        RegExp(r'</?(?:dialogo|dialogue)>',
                            caseSensitive: false),
                        '')
                    .trim();

                final stateAfter = turn['state_after'] ?? {};
                final metrics = stateAfter['metrics'] ?? {};

                final alert = metrics['alert_level'] ?? 0;
                final imperative = metrics['imperative_pillar'] ?? 0;
                final control = metrics['control_pillar'] ?? 0;
                final dissonance = metrics['dissonance_pillar'] ?? 0;

                return Padding(
                  padding: const EdgeInsets.only(bottom: 24.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Turn header
                      Text(
                        "=== TURNO $turnNum ===",
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFFFFB000),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4.0),

                      // Metrics status bar
                      Text(
                        "METRICHE POST-TURNO: Allerta: $alert | Imperativo: $imperative | Controllo: $control | Dissonanza: $dissonance",
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFF009944),
                          fontSize: 12.0,
                        ),
                      ),
                      const SizedBox(height: 8.0),

                      // User input
                      Text(
                        "HACKER> $userInput",
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFF00FF66),
                        ),
                      ),
                      const SizedBox(height: 4.0),

                      // PANOPTICON Response
                      Text(
                        "PANOPTICON> $actorResponse",
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFFFF5555),
                        ),
                      ),
                      const Divider(color: Color(0xFF222222)),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  // 5. SETTINGS SCREEN
  Widget _buildSettingsScreen() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isMobileLayout)
          MobileHeader(title: "CONFIGURA CANALE", onBack: _backToMainMenu)
        else ...[
          _buildBorderHeader("CANALE DI CONFIGURAZIONE NEURALE"),
          const SizedBox(height: 20.0),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  "MODIFICA I PARAMETRI DEL PROFILO ROUTER (ESC per uscire):",
                  style: TextStyle(
                    fontFamily: 'monospace',
                    color: Color(0xFF00FF66),
                    fontSize: 14.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              _buildRetroLinkButton("< SALVA & INDIETRO", _backToMainMenu),
            ],
          ),
        ],
        if (_restartRequiredNotice)
          const Padding(
            padding: EdgeInsets.only(top: 12.0),
            child: Text(
              "Le modifiche a runtime e modelli si applicano al prossimo avvio di A.U.R.A.",
              key: Key('restart_required_notice'),
              style: TextStyle(
                fontFamily: 'monospace',
                color: Color(0xFFFFB000),
                fontSize: 12.0,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        const SizedBox(height: 24.0),

        // Settings items
        Expanded(
          child: ListView(
            children: [
              // 0. User Display Identity setting
              const Text(
                "PROFILO & IDENTITÀ UTENTE",
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: Color(0xFF00FF66),
                  fontSize: 15.0,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.0,
                ),
              ),
              const SizedBox(height: 12.0),
              _buildUserDisplayNameSetting(),
              const SizedBox(height: 24.0),
              _buildDisplaySettingsSection(),
              const SizedBox(height: 24.0),

              // 1. Difficulty Level selection
              _buildDropdownSetting(
                "DIFF. PREDEFINITA NUOVA CONNESSIONE (DEFAULT)",
                widget.notifier.defaultDifficulty,
                const ["easy", "standard", "hard"],
                (val) {
                  if (val != null) {
                    setState(() {
                      widget.notifier.updateDefaultDifficulty(val);
                    });
                  }
                },
                labels: const {
                  "easy": "FACILE (SINTESI ASSISTITA)",
                  "standard": "MEDIO (INFILTRAZIONE)",
                  "hard": "DIFFICILE (ATTRITO CEREBRALE)"
                },
              ),
              const SizedBox(height: 6.0),
              const Text(
                "Nota: Si applica solo alle nuove connessioni. Le sessioni già avviate mantengono il proprio profilo.",
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: Color(0xFFFFB000), // Ambra
                  fontSize: 11.0,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 24.0),

              // Note operative contestuali (TGDD §7.9)
              _buildToggleSetting(
                "ASSISTENZA CANALE",
                "Note che spiegano cosa è appena successo in partita, ognuna la prima volta che accade in una partita. Nessun effetto in difficoltà Difficile. Il Manuale operativo resta sempre consultabile.",
                widget.notifier.notesPrefs.enabled,
                (val) {
                  setState(() {
                    unawaited(widget.notifier.setChannelAssistance(val));
                  });
                },
              ),
              const SizedBox(height: 24.0),

              // CONFIGURAZIONE INFERENZA & SETUP MODELLI
              ...widget.embeddedEngine != null
                  ? _buildEmbeddedEngineSettings()
                  : _buildDesktopInferenceSettings(),
              const SizedBox(height: 24.0),

              // 5. Shader visual effect (Accessibility mode)
              _buildToggleSetting(
                "SHADERS RETRO CRT (GLITCH EFFECT)",
                "Attiva lo shader di distorsione grafica. Disabilita se causa affaticamento visivo",
                widget.notifier.shaderEnabled,
                (val) {
                  widget.notifier.toggleShader(val);
                },
              ),
              const SizedBox(height: 24.0),

              // Aggiornamenti
              ..._buildUpdateSettings(),
              const SizedBox(height: 24.0),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildUpdateSettings() {
    return [
      const Text(
        '--- AGGIORNAMENTI ---',
        style: TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFF00FF66),
          fontSize: 15.0,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.0,
        ),
      ),
      const SizedBox(height: 12.0),
      if (widget.notifier.isDevelopmentBuild)
        const Text(
          'Non disponibile sulle build di sviluppo',
          style: TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF009944),
            fontSize: 12.0,
          ),
        )
      else ...[
        _buildToggleSetting(
          "CONTROLLA AGGIORNAMENTI",
          "Una volta al giorno chiede a GitHub se c'è una versione nuova. Nessun dato personale viene inviato",
          widget.notifier.updateCheckEnabled,
          (val) {
            setState(() {
              unawaited(widget.notifier.toggleUpdateCheck(val));
            });
          },
        ),
        if (widget.updateInstall case final install?) ...[
          const SizedBox(height: 12.0),
          ListenableBuilder(
            listenable: install,
            builder: (context, _) => _buildAutoInstallSetting(install),
          ),
        ],
      ],
      const SizedBox(height: 12.0),
      Align(
        alignment: Alignment.centerLeft,
        child: _buildRetroLinkButton(
          "ULTIMA VERSIONE UFFICIALE",
          () => unawaited(_openExternalUrl(_latestReleaseUrl)),
        ),
      ),
    ];
  }

  Widget _buildAutoInstallSetting(UpdateInstallController install) {
    final isAllowed = install.isAllowedOnThisVersion;
    final isAvailable = isAllowed && widget.notifier.updateCheckEnabled;
    // Spenta anche in vista quando non può agire.
    final isOn = isAvailable && widget.notifier.updateAutoInstall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildToggleSetting(
          "INSTALLA AUTOMATICAMENTE",
          !isAllowed
              ? "Non disponibile sulle versioni di prova"
              : install.platform == UpdatePackagePlatform.windowsInstaller
                  ? "Scarica la versione ufficiale nuova (circa 1 GB) e la installa dal menu, mai durante una partita"
                  : "Scarica con il Wi-Fi la versione ufficiale nuova (circa 230 MB) e la installa dal menu, mai durante una partita",
          isOn,
          !isAvailable
              ? null
              : (val) => unawaited(val
                  ? _enableAutoInstall(install)
                  : install.setEnabled(false)),
        ),
        // `null` vuol dire non ancora letto: non si dà per mancante.
        if (isOn && install.canInstall == false) ...[
          const SizedBox(height: 8.0),
          const Text(
            'Manca il permesso: Android chiederà conferma a ogni aggiornamento',
            style: TextStyle(
              fontFamily: 'monospace',
              color: Color(0xFFFFB000),
              fontSize: 12.0,
            ),
          ),
          const SizedBox(height: 8.0),
          _buildRetroLinkButton(
              "CONCEDI", () => unawaited(_enableAutoInstall(install))),
        ],
      ],
    );
  }

  /// Accende l'installazione automatica. Senza il permesso lo spiega prima di
  /// aprire la pagina di Android; se l'utente rinuncia non cambia nulla.
  Future<void> _enableAutoInstall(UpdateInstallController install) async {
    if (_permissionDialogOpen) return;
    _permissionDialogOpen = true;
    try {
      await install.refreshPermission();
      if (!mounted || _subScreen != "settings") return;
      if (install.canInstall != true) {
        final accepted = await InstallPermissionDialog.show(context);
        if (mounted) _focusNode.requestFocus();
        if (!accepted) return;
        await install.setEnabled(true);
        await install.openPermissionSettings();
      } else {
        await install.setEnabled(true);
      }
    } finally {
      _permissionDialogOpen = false;
    }
  }

  List<Widget> _buildEmbeddedEngineSettings() {
    return [
      const Text(
        "MOTORE DI GIOCO",
        style: TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFF00FF66),
          fontSize: 15.0,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.0,
        ),
      ),
      const SizedBox(height: 12.0),
      Text(
        widget.embeddedEngine!.label(),
        style: const TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFF88FFB0),
          fontSize: 12.0,
        ),
      ),
      const SizedBox(height: 12.0),
      _buildRetroLinkButton(
        "CAMBIA MOTORE O GESTISCI IL MODELLO",
        () => setState(() => _subScreen = "onboarding"),
      ),
    ];
  }

  List<Widget> _buildDesktopInferenceSettings() {
    return [
      const Text(
        "CONFIGURAZIONE INFERENZA & TOPOLOGIA MODELLI",
        style: TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFF00FF66),
          fontSize: 15.0,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.0,
        ),
      ),
      const SizedBox(height: 12.0),
      Container(
        padding: const EdgeInsets.all(16.0),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFF005522)),
          color: const Color(0xFF001104),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "STATO RUNTIME & ACCELERAZIONE HARDWARE:",
              style: TextStyle(
                fontFamily: 'monospace',
                color: Color(0xFF00FF66),
                fontSize: 13.0,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8.0),
            Builder(
              builder: (context) {
                final accelText = switch (_detectionResult?.acceleration) {
                  RuntimeAcceleration.cuda => 'CUDA (NVIDIA GPU ACCELERATED)',
                  RuntimeAcceleration.vulkan => 'VULKAN (GPU ACCELERATED)',
                  RuntimeAcceleration.metal =>
                    'METAL (APPLE SILICON GPU ACCELERATED)',
                  RuntimeAcceleration.cpu => 'CPU (NESSUNA ACCELERAZIONE GPU)',
                  null => 'Rilevamento in corso...',
                };
                final execPath = _detectionResult?.effectiveCandidate ??
                    _detectionResult?.configuredCandidate ??
                    'Non configurato';
                final evalRef = _runtimeSnapshot?.modelConfiguration.evaluator;
                final evalModel = evalRef is ManagedModelReference
                    ? 'Managed [${evalRef.installationId}]'
                    : (evalRef is ExternalModelReference
                        ? 'Esterno [${evalRef.absolutePath}]'
                        : widget.notifier.evaluatorModelId);

                final actorRef = _runtimeSnapshot?.modelConfiguration.actor;
                final actorModel = actorRef is ManagedModelReference
                    ? 'Managed [${actorRef.installationId}]'
                    : (actorRef is ExternalModelReference
                        ? 'Esterno [${actorRef.absolutePath}]'
                        : widget.notifier.actorModelId);
                final preflightText =
                    _runtimeSnapshot?.lastPreflightResult.isReady == true
                        ? 'PRONTO / OPERATIVO (Local IPC)'
                        : 'CONFIGURAZIONE INCOMPLETA / ATTESA VERIFICA';

                return Text(
                  "• Hardware Rilevato: $accelText\n"
                  "• Eseguibile Backend: $execPath\n"
                  "• Modello Valutatore: $evalModel\n"
                  "• Modello Attore (PANOPTICON): $actorModel\n"
                  "• Stato Preflight: $preflightText",
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    color: Color(0xFF88FFB0),
                    fontSize: 12.0,
                    height: 1.5,
                  ),
                );
              },
            ),
            const SizedBox(height: 16.0),
            Center(
              child: _buildRetroLinkButton(
                "⚙ RIAVVIA CONFIGURAZIONE GUIDATA (MODEL SETUP WIZARD)",
                () {
                  setState(() {
                    _subScreen = "onboarding";
                  });
                },
              ),
            ),
          ],
        ),
      ),
    ];
  }

  // UTILITY BUILDERS FOR UI COMPONENT AESTHETICS
  Widget _buildBorderHeader(String title) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 16.0),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF00FF66), width: 2.0),
        color: const Color(0xFF002208),
      ),
      child: Text(
        title.toUpperCase(),
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFF00FF66),
          fontWeight: FontWeight.bold,
          fontSize: 18.0,
          letterSpacing: 1.0,
        ),
      ),
    );
  }

  Widget _buildMenuButton(
    int index,
    String keyStr,
    String title,
    String desc,
    VoidCallback? onPressed, {
    bool isActiveSession = true,
    bool compact = false,
  }) {
    final isEnabled = onPressed != null;
    final isSelected = _selectedMenuIndex == index;
    final isFlashingOn = _flashingIndex == index;

    // Calculate colors based on hover/selection state and flash animation
    Color backgroundColor;
    Color borderColor;
    Color textColor;
    Color descColor;

    if (isFlashingOn) {
      // Solid highlighted flash (inverse-video)
      backgroundColor = const Color(0xFF00FF66);
      borderColor = const Color(0xFF00FF66);
      textColor = Colors.black;
      descColor = Colors.black87;
    } else if (_flashingIndex != null && _flashingIndex == index) {
      // Flashing but off-phase (normal black background)
      backgroundColor = Colors.black;
      borderColor = const Color(0xFF00FF66);
      textColor = const Color(0xFF00FF66);
      descColor = const Color(0xFF009944);
    } else if (isSelected && isEnabled) {
      // Selected (focused by arrow keys or mouse hover)
      // Verde scuro opaco: uno sfondo traslucido lascerebbe passare l'elica
      // animata sotto il testo della voce selezionata.
      backgroundColor = const Color(0xFF032A12);
      borderColor = const Color(0xFF00FF66);
      textColor = const Color(0xFF00FF66);
      descColor = const Color(0xFF00FF66);
    } else {
      // Normal state
      backgroundColor = isEnabled ? const Color(0xFF000A02) : Colors.black;
      borderColor =
          isEnabled ? const Color(0xFF005522) : const Color(0xFF222222);
      textColor = isEnabled ? const Color(0xFF00FF66) : const Color(0xFF444444);
      descColor = isEnabled ? const Color(0xFF009944) : const Color(0xFF333333);
    }

    final checkpoint = isActiveSession && title == "RIPRISTINA CONNESSIONE"
        ? Text(
            "[CHECKPOINT]",
            style: TextStyle(
              fontFamily: 'monospace',
              color: isFlashingOn ? Colors.black : const Color(0xFFFFB000),
              fontWeight: FontWeight.bold,
              fontSize: 12.0,
            ),
          )
        : null;

    return MouseRegion(
      key: _menuKeys[index],
      onEnter: (_) {
        if (isEnabled && _flashingIndex == null) {
          setState(() {
            _selectedMenuIndex = index;
          });
        }
      },
      child: GestureDetector(
        onTap: isEnabled
            ? () {
                _focusNode.requestFocus();
                _executeOption(index);
              }
            : null,
        child: Container(
          width: double.infinity,
          constraints: isMobileLayout
              ? const BoxConstraints(minHeight: kMobileTapSize)
              : null,
          padding: isMobileLayout
              ? const EdgeInsets.symmetric(horizontal: 12.0, vertical: 7.0)
              : EdgeInsets.symmetric(
                  horizontal: 16.0, vertical: compact ? 4.0 : 16.0),
          decoration: BoxDecoration(
            color: backgroundColor,
            border: Border.all(
              color: borderColor,
              width: isSelected ? 2.0 : 1.5,
            ),
          ),
          child: Row(
            children: [
              // Selection cursor caret indicator
              if (!isMobileLayout)
                SizedBox(
                  width: 20.0,
                  child: isSelected && isEnabled
                      ? Text(
                          "▶",
                          style: TextStyle(
                            fontFamily: 'monospace',
                            color: textColor,
                            fontWeight: FontWeight.bold,
                            fontSize: 14.0,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              Container(
                width: 32.0,
                height: 32.0,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: borderColor,
                    width: 1.5,
                  ),
                ),
                child: Text(
                  keyStr,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    color: textColor,
                    fontWeight: FontWeight.bold,
                    fontSize: 16.0,
                  ),
                ),
              ),
              SizedBox(width: isMobileLayout ? 12.0 : 16.0),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: textColor,
                        fontWeight: FontWeight.bold,
                        fontSize: isMobileLayout ? 14.0 : 16.0,
                      ),
                    ),
                    if (desc.isNotEmpty) ...[
                      const SizedBox(height: 2.0),
                      Text(
                        desc,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          color: descColor,
                          fontSize: 12.0,
                        ),
                      ),
                    ],
                    if (isMobileLayout && checkpoint != null) checkpoint,
                  ],
                ),
              ),
              if (!isMobileLayout && checkpoint != null) checkpoint,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRetroLinkButton(String label, VoidCallback onPressed) {
    return InkWell(
      onTap: () {
        AudioManager().playClick();
        onPressed();
      },
      child: Container(
        constraints: isMobileLayout
            ? const BoxConstraints(minHeight: kMobileTapSize)
            : null,
        padding: isMobileLayout
            ? const EdgeInsets.symmetric(horizontal: 12.0, vertical: 14.0)
            : const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFF00FF66), width: 1.0),
          color: const Color(0xFF001105),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF00FF66),
            fontWeight: FontWeight.bold,
            fontSize: 13.0,
          ),
        ),
      ),
    );
  }

  Widget _buildDropdownSetting(
    String title,
    String currentValue,
    List<String> options,
    ValueChanged<String?> onChanged, {
    Map<String, String>? labels,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF00FF66),
            fontWeight: FontWeight.bold,
            fontSize: 14.0,
          ),
        ),
        const SizedBox(height: 8.0),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12.0),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFF00FF66), width: 1.5),
            color: const Color(0xFF000802),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              isExpanded: isMobileLayout,
              dropdownColor: Colors.black,
              value:
                  options.contains(currentValue) ? currentValue : options.first,
              icon: const Icon(Icons.arrow_drop_down, color: Color(0xFF00FF66)),
              style: const TextStyle(
                fontFamily: 'monospace',
                color: Color(0xFF00FF66),
                fontSize: 15.0,
                fontWeight: FontWeight.bold,
              ),
              items: options.map<DropdownMenuItem<String>>((String value) {
                final displayLabel =
                    labels != null ? (labels[value] ?? value) : value;
                return DropdownMenuItem<String>(
                  value: value,
                  child: Text(displayLabel),
                );
              }).toList(),
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildToggleSetting(
    String title,
    String desc,
    bool value,
    ValueChanged<bool>? onChanged,
  ) {
    final isEnabled = onChanged != null;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontFamily: 'monospace',
                  color: isEnabled
                      ? const Color(0xFF00FF66)
                      : const Color(0xFF4D9966),
                  fontWeight: FontWeight.bold,
                  fontSize: 14.0,
                ),
              ),
              const SizedBox(height: 2.0),
              // Leggibile anche da disattivata: spiega perché lo è.
              Text(
                desc,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  color: Color(0xFF009944),
                  fontSize: 12.0,
                ),
              ),
            ],
          ),
        ),
        Switch(
          activeThumbColor: const Color(0xFF00FF66),
          activeTrackColor: const Color(0xFF004411),
          inactiveThumbColor: const Color(0xFF444444),
          inactiveTrackColor: const Color(0xFF111111),
          value: value,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildUserDisplayNameSetting() {
    return Container(
      padding: const EdgeInsets.all(12.0),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF005522)),
        color: const Color(0xFF001104),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Text(
                  "NOME VISUALIZZATO IN CHAT (DISPLAY NAME)",
                  style: TextStyle(
                    fontFamily: 'monospace',
                    color: Color(0xFF00FF66),
                    fontSize: 12.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (widget.notifier.userDisplayName != null)
                InkWell(
                  key: const Key('btn_clear_user_display_name'),
                  onTap: () async {
                    _settingsDisplayNameController.clear();
                    await widget.notifier.clearUserDisplayName();
                    setState(() {});
                  },
                  child: const Text(
                    "[ RIPRISTINA DEFAULT (\"Tu\") ]",
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: Color(0xFFFFB000),
                      fontSize: 11.0,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8.0),
          TextField(
            key: const Key('settings_user_display_name_input'),
            controller: _settingsDisplayNameController,
            style: const TextStyle(
              fontFamily: 'monospace',
              color: Color(0xFF00FFFF),
              fontSize: 13.0,
            ),
            onChanged: (val) {
              setState(() {});
            },
            onSubmitted: (val) async {
              final validation = UserProfile.validate(val);
              if (!validation.isValid) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(validation.errorMessage ?? 'Nome non valido'),
                    backgroundColor: Colors.red.shade900,
                  ),
                );
                return;
              }
              final norm = UserProfile.normalize(val);
              if (norm != null) {
                await widget.notifier.updateUserDisplayName(norm);
              } else {
                await widget.notifier.clearUserDisplayName();
              }
              setState(() {});
            },
            decoration: const InputDecoration(
              hintText: 'Inserisci il tuo nome (vuoto = "Tu")',
              hintStyle: TextStyle(
                fontFamily: 'monospace',
                color: Color(0xFF005522),
                fontSize: 11.0,
              ),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: Color(0xFF00FF66)),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: Color(0xFF00FFFF), width: 2.0),
              ),
              isDense: true,
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0),
            ),
          ),
          const SizedBox(height: 6.0),
          Text(
            "Stato attuale: \"${widget.notifier.effectiveUserDisplayName}\" ${widget.notifier.userDisplayName == null ? '(default non configurato)' : '(personalizzato)'}",
            style: const TextStyle(
              fontFamily: 'monospace',
              color: Color(0xFF009944),
              fontSize: 11.0,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDisplaySettingsSection() {
    return Container(
      padding: const EdgeInsets.all(12.0),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF005522)),
        color: const Color(0xFF001104),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isMobileLayout) ...[
            const Text(
              "--- DISPLAY & FINESTRA ---",
              style: TextStyle(
                fontFamily: 'monospace',
                color: Color(0xFF00FF66),
                fontSize: 13.0,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10.0),
          ],
          Builder(
            builder: (context) {
              final shellController = DesktopShellProvider.maybeOf(context);
              if (shellController == null) {
                return const Text(
                  "Impostazioni shell non disponibili.",
                  style: TextStyle(
                    fontFamily: 'monospace',
                    color: Color(0xFFFFB000),
                    fontSize: 11.0,
                  ),
                );
              }
              return ListenableBuilder(
                listenable: shellController,
                builder: (context, _) {
                  final state = shellController.state;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Finestra, schermo intero e perdita del focus esistono solo su PC.
                      if (!isMobileLayout) ...[
                        const Text(
                          "Modalità di avvio:",
                          style: TextStyle(
                            fontFamily: 'monospace',
                            color: Color(0xFF00FF66),
                            fontSize: 11.0,
                          ),
                        ),
                        const SizedBox(height: 6.0),
                        DropdownButton<WindowStartupMode>(
                          key: const Key('dropdown_window_startup_mode'),
                          value: state.startupMode,
                          dropdownColor: Colors.black,
                          isDense: true,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            color: Color(0xFF00FFFF),
                            fontSize: 12.0,
                          ),
                          onChanged: (newMode) {
                            if (newMode != null) {
                              shellController.setStartupMode(newMode);
                            }
                          },
                          items: const [
                            DropdownMenuItem(
                              value: WindowStartupMode.restorePrevious,
                              child: Text("Ripristina precedente"),
                            ),
                            DropdownMenuItem(
                              value: WindowStartupMode.windowed,
                              child: Text("Finestra"),
                            ),
                            DropdownMenuItem(
                              value: WindowStartupMode.maximized,
                              child: Text("Massimizzata"),
                            ),
                            DropdownMenuItem(
                              value: WindowStartupMode.borderlessFullscreen,
                              child: Text("Schermo intero senza bordi"),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12.0),
                        Row(
                          children: [
                            const Text(
                              "Modalità attiva: ",
                              style: TextStyle(
                                fontFamily: 'monospace',
                                color: Color(0xFF00FF66),
                                fontSize: 11.0,
                              ),
                            ),
                            Text(
                              state.activeMode.name.toUpperCase(),
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                color: Color(0xFFFFB000),
                                fontWeight: FontWeight.bold,
                                fontSize: 11.0,
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8.0,
                          runSpacing: 8.0,
                          children: [
                            InkWell(
                              key: const Key('btn_set_windowed'),
                              onTap: () => shellController.setWindowed(),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: const Color(0xFF00FF66)),
                                ),
                                child: const Text(
                                  "[ FINESTRA ]",
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    color: Color(0xFF00FF66),
                                    fontSize: 11.0,
                                  ),
                                ),
                              ),
                            ),
                            InkWell(
                              key: const Key('btn_set_maximized'),
                              onTap: () => shellController.maximize(),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: const Color(0xFF00FF66)),
                                ),
                                child: const Text(
                                  "[ MASSIMIZZA ]",
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    color: Color(0xFF00FF66),
                                    fontSize: 11.0,
                                  ),
                                ),
                              ),
                            ),
                            InkWell(
                              key: const Key('btn_toggle_fullscreen'),
                              onTap: () =>
                                  shellController.toggleBorderlessFullscreen(),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: const Color(0xFFFFB000)),
                                ),
                                child: const Text(
                                  "[ SCHERMO INTERO SENZA BORDI ]",
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    color: Color(0xFFFFB000),
                                    fontSize: 11.0,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14.0),
                        Row(
                          children: [
                            Checkbox(
                              key: const Key('checkbox_audio_ducking'),
                              value: state.audioDuckingOnUnfocus,
                              activeColor: const Color(0xFF00FF66),
                              checkColor: Colors.black,
                              onChanged: (val) {
                                if (val != null) {
                                  shellController.setAudioDuckingOnUnfocus(val);
                                }
                              },
                            ),
                            const Expanded(
                              child: Text(
                                "Attenua audio in background quando la finestra perde focus",
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  color: Color(0xFF00FF66),
                                  fontSize: 11.0,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Checkbox(
                              key: const Key('checkbox_reduce_animations'),
                              value: state.reduceAnimationsOnUnfocus,
                              activeColor: const Color(0xFF00FF66),
                              checkColor: Colors.black,
                              onChanged: (val) {
                                if (val != null) {
                                  shellController
                                      .setReduceAnimationsOnUnfocus(val);
                                }
                              },
                            ),
                            const Expanded(
                              child: Text(
                                "Riduci animazioni ed effetti in background quando unfocused",
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  color: Color(0xFF00FF66),
                                  fontSize: 11.0,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16.0),
                      ],
                      const Text(
                        "--- AUDIO & EFFETTI SONORI ---",
                        style: TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFF00FF66),
                          fontSize: 13.0,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8.0),
                      Row(
                        children: [
                          Checkbox(
                            key: const Key('checkbox_audio_master_enabled'),
                            value: widget.notifier.audioEnabled,
                            activeColor: const Color(0xFF00FF66),
                            checkColor: Colors.black,
                            onChanged: (val) {
                              if (val != null) {
                                setState(() {
                                  unawaited(widget.notifier.toggleAudio(val));
                                });
                              }
                            },
                          ),
                          const Expanded(
                            child: Text(
                              "Audio Terminale (Master Soundscape)",
                              style: TextStyle(
                                fontFamily: 'monospace',
                                color: Color(0xFF00FF66),
                                fontSize: 11.0,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Checkbox(
                            key: const Key('checkbox_music_enabled'),
                            value: state.musicEnabled,
                            activeColor: const Color(0xFF00FF66),
                            checkColor: Colors.black,
                            onChanged: (val) {
                              if (val != null) {
                                shellController.setMusicEnabled(val);
                                if (val && !widget.notifier.audioEnabled) {
                                  setState(() {
                                    unawaited(
                                        widget.notifier.toggleAudio(true));
                                  });
                                }
                              }
                            },
                          ),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  const TextSpan(
                                    text: "Musica di sottofondo (BGM)",
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      color: Color(0xFF00FF66),
                                      fontSize: 11.0,
                                    ),
                                  ),
                                  if (!widget.notifier.audioEnabled)
                                    const TextSpan(
                                      text: " [MUTED]",
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        color: Color(0xFFFFB000),
                                        fontSize: 10.0,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Checkbox(
                            key: const Key('checkbox_sfx_enabled'),
                            value: state.sfxEnabled,
                            activeColor: const Color(0xFF00FF66),
                            checkColor: Colors.black,
                            onChanged: (val) {
                              if (val != null) {
                                shellController.setSfxEnabled(val);
                                if (val && !widget.notifier.audioEnabled) {
                                  setState(() {
                                    unawaited(
                                        widget.notifier.toggleAudio(true));
                                  });
                                }
                              }
                            },
                          ),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  const TextSpan(
                                    text: "Effetti sonori UI e terminale (SFX)",
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      color: Color(0xFF00FF66),
                                      fontSize: 11.0,
                                    ),
                                  ),
                                  if (!widget.notifier.audioEnabled)
                                    const TextSpan(
                                      text: " [MUTED]",
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        color: Color(0xFFFFB000),
                                        fontSize: 10.0,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      _buildVoiceOption(state, shellController),
                      if (widget.notifier.voiceService case final voice?)
                        if (widget.embeddedEngine?.buildVoiceFiles
                            case final build?)
                          build(voice),
                      const SizedBox(height: 16.0),
                      const Text(
                        "--- GRAFICA & PRESTAZIONI ---",
                        style: TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFF00FF66),
                          fontSize: 13.0,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8.0),
                      Row(
                        children: [
                          Checkbox(
                            key: const Key('checkbox_reduce_graphic_effects'),
                            value:
                                shellController.reduceGraphicEffectsPreference,
                            activeColor: const Color(0xFF00FF66),
                            checkColor: Colors.black,
                            onChanged: (val) {
                              if (val != null) {
                                shellController.setReduceGraphicEffects(val);
                              }
                            },
                          ),
                          const Expanded(
                            child: Text(
                              "Disattiva/Riduci effetti grafici avanzati (Low Spec / Risparmio CPU & GPU)",
                              style: TextStyle(
                                fontFamily: 'monospace',
                                color: Color(0xFF00FF66),
                                fontSize: 11.0,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}

// Retro text flashing widget
class _FlashText extends StatefulWidget {
  final String text;
  final TextStyle style;

  const _FlashText({
    required this.text,
    required this.style,
  });

  @override
  State<_FlashText> createState() => _FlashTextState();
}

class _FlashTextState extends State<_FlashText>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _controller,
      child: Text(
        widget.text,
        style: widget.style,
      ),
    );
  }
}
