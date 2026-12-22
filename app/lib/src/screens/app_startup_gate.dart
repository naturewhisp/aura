import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:aura_core/aura_offline.dart';
import '../platform/embedded_engine.dart';
import '../state_management/game_controller_notifier.dart';
import '../state_management/ui_failure_message.dart';
import '../updates/update_install_controller.dart';
import 'boot_menu_screen.dart';
import 'first_run_model_setup_screen.dart';

/// Destinazione iniziale calcolata dal gate di avvio dell'applicazione.
enum StartupDestination {
  loading,
  onboarding,
  boot,
  error,
}

/// Gate di avvio dell'applicazione che valuta l'ambiente, il preflight ed i file di configurazione
/// prima di indirizzare l'utente verso la procedura guidata di onboarding o verso il BootMenuScreen.
class AppStartupGate extends StatefulWidget {
  final GameControllerNotifier notifier;
  final LocalInferenceServices? services;
  final FirstRunModelSetupFacade? firstRunFacade;
  final LlamaServerDependencyService? dependencyService;
  final Future<ModelInitializationResult> Function()? initializeModels;

  /// Callback di disconnessione inoltrato al [BootMenuScreen] (spegnimento coordinato).
  final Future<void> Function()? onDisconnect;

  /// Destinazione che salta l'ispezione della configurazione (test).
  final StartupDestination? initialStartupDestination;

  /// Motore interno all'app (Android); se assente si usa `llama-server`.
  final EmbeddedEngine? embeddedEngine;

  /// Installazione automatica degli aggiornamenti, inoltrata al [BootMenuScreen].
  final UpdateInstallController? updateInstall;

  const AppStartupGate({
    super.key,
    required this.notifier,
    this.services,
    this.firstRunFacade,
    this.dependencyService,
    this.initializeModels,
    this.onDisconnect,
    this.initialStartupDestination,
    this.embeddedEngine,
    this.updateInstall,
  });

  @override
  State<AppStartupGate> createState() => _AppStartupGateState();
}

class _AppStartupGateState extends State<AppStartupGate> {
  StartupDestination _destination = StartupDestination.loading;
  LocalInferenceServices? _services;
  Object? _startupError;

  /// Esito della valutazione iniziale già eseguita dal gate: il boot non la ripete.
  FirstRunSetupState? _validatedSetupState;
  bool _showErrorDetails = false;
  int _startupGeneration = 0;

  @override
  void initState() {
    super.initState();
    _initServicesAndResolve();
  }

  void _initServicesAndResolve() {
    if (widget.initialStartupDestination != null) {
      _destination = widget.initialStartupDestination!;
      return;
    }

    if (widget.embeddedEngine != null) {
      if (widget.notifier.isBootstrapped) {
        _destination = StartupDestination.boot;
      } else {
        _resolveEmbeddedEngine();
      }
      return;
    }

    _services = widget.services ?? widget.notifier.resolvedInferenceServices;

    // Ritorno dal terminale: runtime già avviato e servizi già risolti, nessuna
    // nuova ispezione della configurazione né nuova sequenza di boot.
    if (_services != null && widget.notifier.isBootstrapped) {
      _destination = StartupDestination.boot;
      return;
    }

    _resolveStartup();
  }

  /// Servizi effettivi; il fallback (solo senza risoluzione autoritativa) viene creato una volta.
  LocalInferenceServices _effectiveServices() {
    return _services ??= LocalInferenceServiceProvider.create(
      environment: AuraCliEnvironment.fromPlatform(),
    );
  }

  Future<void> _resolveEmbeddedEngine() async {
    bool configured;
    try {
      configured = await widget.embeddedEngine!.isConfigured();
    } catch (_) {
      // La configurazione guidata mostra lo stato e permette di rimediare.
      configured = false;
    }
    if (!mounted) return;
    setState(() {
      _destination =
          configured ? StartupDestination.boot : StartupDestination.onboarding;
    });
  }

  Future<void> _resolveStartup() async {
    final generation = ++_startupGeneration;
    if (!mounted) return;

    setState(() {
      _destination = StartupDestination.loading;
      _startupError = null;
    });

    try {
      if (widget.services == null &&
          widget.firstRunFacade == null &&
          _services == null) {
        String? desktopBundledRoot;
        try {
          if (!Platform.environment.containsKey('FLUTTER_TEST')) {
            final exeDir = File(Platform.resolvedExecutable).parent;
            final directManifest =
                File('${exeDir.path}\\runtime\\runtime-manifest.json');
            if (directManifest.existsSync()) {
              desktopBundledRoot = exeDir.path;
            } else {
              // Se siamo in un runner di sviluppo locale privo di runtime adiacente,
              // verifichiamo la presenza dell'installazione per-utente (%LOCALAPPDATA%\Programs\AURA)
              final localAppData = Platform.environment['LOCALAPPDATA'];
              if (localAppData != null && localAppData.isNotEmpty) {
                final installedManifest = File(
                    '$localAppData\\Programs\\AURA\\runtime\\runtime-manifest.json');
                if (installedManifest.existsSync()) {
                  desktopBundledRoot = '$localAppData\\Programs\\AURA';
                }
              }
            }
          }
        } catch (_) {}
        final env = AuraCliEnvironment.fromPlatform(
          explicitBundledRoot: desktopBundledRoot,
        );
        String effectiveStore = env.appManagedRoot;
        if (env.candidates != null) {
          const storeResolver = AppManagedStoreResolver(
              fileSystem: LocalProvisioningFileSystem());
          effectiveStore = await storeResolver.resolveEffectiveStore(
            candidates: env.candidates!,
          );
        }
        final effectiveEnv = AuraCliEnvironment(
          appManagedRoot: effectiveStore,
          bundledRoot: env.bundledRoot,
          candidates: env.candidates,
        );
        _services = LocalInferenceServiceProvider.create(
          environment: effectiveEnv,
        );
        widget.notifier.resolvedInferenceServices = _services;
      }

      final facade = widget.firstRunFacade ?? _services!.firstRunFacade;
      final setupState = await facade.evaluateInitialState();

      if (!mounted || generation != _startupGeneration) return;

      if (setupState.isReadyForBoot) {
        setState(() {
          _validatedSetupState = setupState;
          _destination = StartupDestination.boot;
        });
      } else {
        setState(() {
          _destination = StartupDestination.onboarding;
        });
      }
    } catch (e) {
      if (!mounted || generation != _startupGeneration) return;
      setState(() {
        _startupError = e;
        _destination = StartupDestination.error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    switch (_destination) {
      case StartupDestination.loading:
        return const Scaffold(
          backgroundColor: Colors.black,
          body: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircularProgressIndicator(color: Color(0xFF00FF66)),
                SizedBox(height: 16),
                Text(
                  'AURA_INIT> CHECKING SYSTEM CONFIGURATION...',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    color: Color(0xFF00FF66),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        );

      case StartupDestination.onboarding:
        final engine = widget.embeddedEngine;
        if (engine != null) {
          return engine.buildSetup(
            onComplete: () =>
                setState(() => _destination = StartupDestination.boot),
          );
        }
        final services = _effectiveServices();
        final facade = widget.firstRunFacade ?? services.firstRunFacade;
        return FirstRunModelSetupScreen(
          firstRunFacade: facade,
          inferenceFacade: services.inferenceFacade,
          forceReconfigure: false,
          onComplete: () {
            _resolveStartup();
          },
        );

      case StartupDestination.boot:
        final services = _effectiveServices();
        final depService =
            widget.dependencyService ?? services.dependencyService;
        return BootMenuScreen(
          notifier: widget.notifier,
          dependencyService: depService,
          initializeModels:
              widget.embeddedEngine?.initialize ?? widget.initializeModels,
          // Con un motore dichiarato la procedura guidata desktop non si applica.
          firstRunFacade: widget.firstRunFacade ??
              (widget.embeddedEngine == null ? services.firstRunFacade : null),
          embeddedEngine: widget.embeddedEngine,
          updateInstall: widget.updateInstall,
          inferenceFacade: services.inferenceFacade,
          services: services,
          onDisconnect: widget.onDisconnect,
          initialSubScreen: widget.notifier.isBootstrapped ? "menu" : "boot",
          startupSetupState: _validatedSetupState,
        );

      case StartupDestination.error:
        return Scaffold(
          backgroundColor: Colors.black,
          body: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: Color(0xFFFFB000), size: 48),
                  const SizedBox(height: 16),
                  const Text(
                    'IMPOSSIBILE VERIFICARE LA CONFIGURAZIONE LOCALE',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: Color(0xFFFFB000),
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Si è verificato un errore durante l\'ispezione del runtime. È possibile riprovare la diagnosi o avviare la procedura guidata.',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      color: Color(0xFF88CCA0),
                      fontSize: 12,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (_showErrorDetails && _startupError != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF001A08),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF005522)),
                      ),
                      child: Text(
                        'Dettagli Tecnici: ${uiFailureMessage(_startupError!)}',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          color: Color(0xFFFF5555),
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00FF66),
                          foregroundColor: Colors.black,
                        ),
                        onPressed: _resolveStartup,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('RIPROVA'),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF00FF66),
                          side: const BorderSide(color: Color(0xFF00FF66)),
                        ),
                        onPressed: () {
                          setState(() {
                            _destination = StartupDestination.onboarding;
                          });
                        },
                        icon: const Icon(Icons.build, size: 18),
                        label: const Text('AVVIA CONFIGURAZIONE GUIDATA'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _showErrorDetails = !_showErrorDetails;
                      });
                    },
                    child: Text(
                      _showErrorDetails
                          ? 'NASCONDI DETTAGLI'
                          : 'MOSTRA DETTAGLI TECNICI',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        color: Color(0xFF4D9966),
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    }
  }
}
