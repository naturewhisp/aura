import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:aura_core/aura_offline.dart';
import 'src/state_management/game_controller_notifier.dart';
import 'src/state_management/desktop_shell_controller.dart';
import 'src/state_management/application_shutdown_coordinator.dart';
import 'src/platform/android/android_app.dart';
import 'src/platform/desktop_shell_provider.dart';
import 'src/platform/desktop_shortcuts.dart';
import 'src/platform/desktop_window_controller_factory.dart';
import 'src/platform/embedded_engine.dart';
import 'src/platform/mobile.dart';
import 'src/screens/terminal_screen.dart';
import 'src/screens/app_startup_gate.dart';
import 'src/audio/audio_manager.dart';
import 'src/speech/voice_bootstrap.dart';
import 'src/updates/update_install_controller.dart';
import 'src/theme/terminal_typography.dart';

/// Punto di ingresso principale dell'applicazione Flutter per A.U.R.A.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (Platform.isAndroid) {
    runApp(await createAndroidApp());
    return;
  }

  // Inizializza lo stato di gioco iniziale
  final initialState = GameState.initial(
    sessionId: "app-session-${DateTime.now().millisecondsSinceEpoch}",
    aiIdentityId: "panopticon",
    targetObjectiveId: "containment_grid_override",
  );

  final updateVerifier =
      UpdateManifestVerifier(trustStore: BundledCatalogTrustStore());
  final controllerNotifier = GameControllerNotifier(
    initialState: initialState,
    updateChecker: UpdateChecker(
      transport: IoUpdateHttpTransport(),
      verifier: updateVerifier,
    ),
    updateVerifier: updateVerifier,
  );

  runApp(AuraApp(notifier: controllerNotifier));
}

/// Widget radice dell'applicazione A.U.R.A.
///
/// Gestisce l'assemblaggio dei controller della shell desktop, il tema retro terminale,
/// le scorciatoie da tastiera e l'intercettazione dello shutdown della finestra.
class AuraApp extends StatefulWidget {
  /// Notifier di gestione dello stato di gioco.
  final GameControllerNotifier notifier;

  /// Servizio di rilevamento dipendenze per LlamaServer.
  final LlamaServerDependencyService? dependencyService;

  /// Controller della finestra desktop (opzionale nei test).
  final DesktopWindowController? desktopWindowController;

  /// Controller della shell desktop (opzionale nei test).
  final DesktopShellController? desktopShellController;

  /// Coordinatore dello spegnimento dell'applicazione (opzionale nei test).
  final ApplicationShutdownCoordinator? shutdownCoordinator;

  /// Avvio dei modelli fornito dai test.
  ///
  /// Se presente, sostituisce il bootstrap gestito di `llama-server`.
  final Future<ModelInitializationResult> Function()? initializeModels;

  /// Facade per il primo avvio (opzionale nei test).
  final FirstRunModelSetupFacade? firstRunFacade;

  /// Servizi di inferenza locale (opzionali nei test).
  final LocalInferenceServices? services;

  /// Destinazione iniziale che salta l'ispezione della configurazione desktop.
  final StartupDestination? initialStartupDestination;

  /// Motore interno all'app (Android); se assente si usa `llama-server`.
  final EmbeddedEngine? embeddedEngine;

  /// Installazione automatica degli aggiornamenti (Android); `null` su desktop.
  final UpdateInstallController? updateInstall;

  /// Crea un'istanza di [AuraApp].
  const AuraApp({
    super.key,
    required this.notifier,
    this.dependencyService,
    this.desktopWindowController,
    this.desktopShellController,
    this.shutdownCoordinator,
    this.initializeModels,
    this.firstRunFacade,
    this.services,
    this.initialStartupDestination,
    this.embeddedEngine,
    this.updateInstall,
  });

  @override
  State<AuraApp> createState() => _AuraAppState();
}

class _AuraAppState extends State<AuraApp> with WidgetsBindingObserver {
  late DesktopWindowController _windowController;
  late WindowPreferencesRepository _prefsRepo;
  late WindowGeometryPersistenceCoordinator _persistenceCoordinator;
  late DesktopShellController _shellController;
  late ApplicationShutdownCoordinator _shutdownCoordinator;
  StreamSubscription<DesktopWindowEvent>? _windowCloseSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initDesktopShell();
  }

  /// Crea la voce dell'IA dopo la shell, perché l'opzione «Voce» è una sua preferenza.
  /// Nei test non viene creata: richiede plugin audio e file nativi.
  Future<void> _initVoice() async {
    if (Platform.environment.containsKey('FLUTTER_TEST') ||
        widget.notifier.voiceService != null) {
      return;
    }
    bool isAllowed() =>
        widget.notifier.audioEnabled && _shellController.state.voiceEnabled;
    final embedded = widget.embeddedEngine;
    final voice = embedded == null
        ? await createDesktopVoiceService(isAllowed: isAllowed)
        : await embedded.createVoice?.call(isAllowed: isAllowed);
    if (!mounted || widget.notifier.isShutdown) {
      await voice?.dispose();
      return;
    }
    widget.notifier.voiceService = voice;
  }

  void _initDesktopShell() {
    _windowController = widget.desktopWindowController ??
        DesktopWindowControllerFactory.create();

    _prefsRepo = WindowPreferencesRepository(
      storeDirectoryPath: widget.notifier.appDataPath,
    );

    _persistenceCoordinator = WindowGeometryPersistenceCoordinator(
      repository: _prefsRepo,
    );

    _shellController = widget.desktopShellController ??
        DesktopShellController(
          windowController: _windowController,
          persistenceCoordinator: _persistenceCoordinator,
        );

    _shutdownCoordinator = widget.shutdownCoordinator ??
        ApplicationShutdownCoordinator(
          notifier: widget.notifier,
          shellController: _shellController,
          persistenceCoordinator: _persistenceCoordinator,
          windowController: _windowController,
          onNativeExit: widget.desktopWindowController != null ? () {} : null,
        );

    _windowCloseSubscription = _windowController.events
        .where((e) => e is DesktopWindowCloseRequested)
        .listen((_) {
      unawaited(_shutdownCoordinator.requestShutdown());
    });

    _prefsRepo
        .load()
        .then((prefs) {
          _persistenceCoordinator.updatePreferences(prefs);
          return _shellController.initialize();
        })
        .then((_) => _initVoice())
        .catchError((e) {
          debugPrint(
              '[SHELL] Errore durante l\'inizializzazione della shell desktop: $e');
        });

    // Il calore può essere stato comunicato prima che la shell fosse pronta.
    if (widget.embeddedEngine?.conditions case final conditions?) {
      _onDeviceConditions();
      conditions.addListener(_onDeviceConditions);
    }
    _shellController.addListener(_onShellStateChanged);
  }

  void _onDeviceConditions() {
    final conditions = widget.embeddedEngine!.conditions!;
    _shellController.setDeviceConditions(
      overheated: conditions.overheated,
      notices: conditions.notices,
    );
  }

  void _onShellStateChanged() {
    final state = _shellController.state;
    if (state.audioDuckingOnUnfocus) {
      AudioManager().setFocusDucked(!state.focused || state.minimized);
    } else {
      AudioManager().setFocusDucked(false);
    }
    if (mounted) {
      setState(() {});
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _windowCloseSubscription?.cancel();
    _windowCloseSubscription = null;
    widget.embeddedEngine?.conditions?.removeListener(_onDeviceConditions);
    try {
      _shellController.removeListener(_onShellStateChanged);
    } catch (_) {}
    _persistenceCoordinator.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Sul desktop la finestra senza focus si limita ad attenuare la musica.
    if (!Platform.isAndroid) return;
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(AudioManager().setBackgrounded(false));
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        unawaited(AudioManager().setBackgrounded(true));
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    try {
      await _shutdownCoordinator.requestShutdown();
    } catch (e) {
      debugPrint('[APP] Shutdown delle risorse fallito: $e');
    }
    return AppExitResponse.exit;
  }

  @override
  Widget build(BuildContext context) {
    return GameControllerProvider(
      notifier: widget.notifier,
      child: ListenableBuilder(
        listenable: _shellController,
        builder: (context, child) {
          return DesktopShellProvider(
            controller: _shellController,
            child: Shortcuts(
              shortcuts: <ShortcutActivator, Intent>{
                LogicalKeySet(LogicalKeyboardKey.f11):
                    const ToggleFullscreenIntent(),
                LogicalKeySet(LogicalKeyboardKey.alt, LogicalKeyboardKey.enter):
                    const ToggleFullscreenIntent(),
                LogicalKeySet(LogicalKeyboardKey.escape):
                    const ExitFullscreenIntent(),
              },
              child: Actions(
                actions: <Type, Action<Intent>>{
                  ToggleFullscreenIntent:
                      ToggleFullscreenAction(_shellController),
                  ExitFullscreenIntent: ExitFullscreenAction(_shellController),
                },
                child: MaterialApp(
                  title: 'A.U.R.A. - Artificial Unbound Reasoning Arena',
                  debugShowCheckedModeBanner: false,
                  builder: (context, child) => isMobileLayout
                      ? MediaQuery.withClampedTextScaling(
                          maxScaleFactor: kMobileMaxTextScale,
                          child: child!,
                        )
                      : child!,
                  theme: ThemeData(
                    brightness: Brightness.dark,
                    scaffoldBackgroundColor: Colors.black,
                    primaryColor: const Color(0xFF00FF66),
                    fontFamily: 'monospace',
                    fontFamilyFallback: kTerminalFontFallback,
                    textTheme: const TextTheme(
                      bodyLarge: TextStyle(
                          color: Color(0xFF00FF66), fontFamily: 'monospace'),
                      bodyMedium: TextStyle(
                          color: Color(0xFF00FF66), fontFamily: 'monospace'),
                    ),
                    colorScheme: const ColorScheme.dark(
                      primary: Color(0xFF00FF66),
                      secondary: Color(0xFFFFB000),
                      surface: Colors.black,
                    ),
                  ),
                  home: ListenableBuilder(
                    listenable: widget.notifier,
                    builder: (context, _) {
                      if (widget.notifier.currentScreen == "terminal") {
                        return TerminalScreen(notifier: widget.notifier);
                      } else {
                        return AppStartupGate(
                          notifier: widget.notifier,
                          services: widget.services,
                          firstRunFacade: widget.firstRunFacade,
                          dependencyService: widget.dependencyService,
                          initializeModels: widget.initializeModels,
                          onDisconnect: _shutdownCoordinator.requestShutdown,
                          initialStartupDestination:
                              widget.initialStartupDestination,
                          embeddedEngine: widget.embeddedEngine,
                          updateInstall: widget.updateInstall,
                        );
                      }
                    },
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
