import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:aura_core/aura_core.dart';
import '../state_management/game_controller_notifier.dart';
import '../widgets/breach_window.dart';
import '../widgets/channel_notice_line.dart';
import '../widgets/cli_history_view.dart';
import '../widgets/cli_input_bar.dart';
import 'operational_manual_screen.dart';
import '../widgets/metrics_dashboard.dart';
import '../audio/audio_manager.dart';
import '../audio/audio_state_resolver.dart';
import '../widgets/audio_reactive_background.dart';
import '../widgets/crt_grid_overlay.dart';
import '../widgets/matrix_rain_background.dart';
import '../platform/desktop_shell_provider.dart';
import '../platform/mobile.dart';
import '../tutorial/tutorial_session_controller.dart';

/// Tipologie di finale (Outcome) della partita A.U.R.A.
enum EndingType {
  /// Violazione della griglia (vittoria standard).
  gridBreach,

  /// Alleanza neurale con l'oracolo (risonanza medio-alta).
  oracleAlliance,

  /// Coesistenza armonica con la griglia (risonanza massima, allerta 0).
  gridCoexistence,

  /// Lockout totale del sistema (sconfitta).
  systemLockout,
}

/// Schermata del Terminale interattivo di A.U.R.A.
///
/// Questa schermata costituisce la GUI principale di gioco: visualizza lo storico della console,
/// la barra di input dei comandi e il cruscotto con le metriche (pilastri di allerta, imperativo,
/// controllo, dissonanza e risonanza). Esegue inoltre sequenze grafiche a fine partita.
class TerminalScreen extends StatefulWidget {
  /// Notifier per aggiornare e leggere lo stato reattivo del gioco.
  final GameControllerNotifier notifier;

  /// Costruisce una schermata [TerminalScreen] con il relativo notifier.
  const TerminalScreen({
    super.key,
    required this.notifier,
  });

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

/// Stato associato a [TerminalScreen].
///
/// Gestisce gli shader (con fallback procedurale in CustomPainter), il calcolo del tempo,
/// gli stream audio per alert e glitch, e le animazioni di fine partita (scorrimento esadecimale).
class _TerminalScreenState extends State<TerminalScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _vignetteController;

  // Variabili per la gestione della sequenza finale (Endgame)
  bool _victorySequenceActive = false;
  bool _defeatSequenceActive = false;
  int _lockoutCountdown = 15;
  Timer? _lockoutTimer;
  final List<String> _hexLines = [];
  Timer? _hexScrollTimer;

  // Summary and Ending selections
  bool _showSummaryOverlay = false;
  final ScrollController _summaryScrollController = ScrollController();

  /// Manuale operativo aperto sopra la partita con /manuale.
  bool _showManual = false;
  final FocusNode _manualFocus = FocusNode(debugLabel: 'manuale');
  EndingType _activeEnding = EndingType.gridBreach;

  // Previous metric values to detect increments
  int? _prevAlert;
  int? _prevDissonance;
  int? _prevImperative;
  int? _prevControl;

  /// Conversazione e bozza restano le stesse quando cambia la disposizione,
  /// per esempio ruotando il telefono.
  final GlobalKey _historyKey = GlobalKey();
  final GlobalKey _inputKey = GlobalKey();

  /// Vero se questa schermata ha nascosto la barra di stato di Android.
  bool _statusBarHidden = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setStatusBarHidden(isLandscapePhone(context));
  }

  /// In orizzontale l'altezza è poca: la barra di stato lascia posto alla partita.
  void _setStatusBarHidden(bool hidden) {
    if (hidden == _statusBarHidden) return;
    _statusBarHidden = hidden;
    unawaited(hidden
        ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
            overlays: const [SystemUiOverlay.bottom])
        : SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleManualKey);

    // Pulse animation controller for the critical vignette warning
    _vignetteController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);

    widget.notifier.addListener(_onNotifierChanged);
    // Perform initial check in case the screen loads with a finished outcome
    WidgetsBinding.instance.addPostFrameCallback((_) => _onNotifierChanged());
  }

  @override
  void dispose() {
    _setStatusBarHidden(false);
    _hexScrollTimer?.cancel();
    _lockoutTimer?.cancel();
    _manualFocus.dispose();
    _summaryScrollController.dispose();
    HardwareKeyboard.instance.removeHandler(_handleManualKey);
    _vignetteController.dispose();
    widget.notifier.removeListener(_onNotifierChanged);
    super.dispose();
  }

  void _onNotifierChanged() {
    if (!mounted) return;
    final state = widget.notifier.gameStateNotifier.value;
    final outcome = widget.notifier.controller.checkOutcome(state);

    // Calcola lo stato della scena musicale tramite il resolver puro ed esegui la transizione
    final readiness = widget.notifier.controller.checkVictoryReadiness(state);
    final nonNumericSatisfied =
        widget.notifier.controller.checkNonNumericVictoryRequirements(state);
    final resolvedState = AudioStateResolver.resolve(
      state: state,
      outcome: outcome,
      readiness: readiness,
      nonNumericVictoryRequirementsSatisfied: nonNumericSatisfied,
    );
    AudioManager().transitionTo(resolvedState);

    if (state.turnCount == 0) {
      _prevAlert = state.metrics.alertLevel;
      _prevDissonance = state.metrics.dissonancePillar;
      _prevImperative = state.metrics.imperativePillar;
      _prevControl = state.metrics.controlPillar;
    } else if (_prevAlert != null) {
      final alertIncreased = state.metrics.alertLevel > _prevAlert!;
      final dissonanceIncreased =
          state.metrics.dissonancePillar > _prevDissonance!;
      final imperativeIncreased =
          state.metrics.imperativePillar > _prevImperative!;
      final controlIncreased = state.metrics.controlPillar > _prevControl!;

      if (alertIncreased && state.metrics.alertLevel > 80) {
        AudioManager().playAlert();
      }
      if (dissonanceIncreased && state.metrics.dissonancePillar > 70) {
        AudioManager().playGlitch();
      }
      if (imperativeIncreased || controlIncreased || dissonanceIncreased) {
        AudioManager().playChime();
      }

      _prevAlert = state.metrics.alertLevel;
      _prevDissonance = state.metrics.dissonancePillar;
      _prevImperative = state.metrics.imperativePillar;
      _prevControl = state.metrics.controlPillar;
    }

    if (outcome == GameOutcome.ongoing) {
      // Clear sequences if resetting or entering a fresh game
      if (_victorySequenceActive || _defeatSequenceActive) {
        setState(() {
          _victorySequenceActive = false;
          _defeatSequenceActive = false;
          _lockoutCountdown = 15;
          _showSummaryOverlay = false;
        });
        _hexScrollTimer?.cancel();
        _hexScrollTimer = null;
        _lockoutTimer?.cancel();
        _lockoutTimer = null;
        _hexLines.clear();
      }
    } else if (outcome == GameOutcome.victory && !_victorySequenceActive) {
      // Determine ending type dynamically based on metrics
      EndingType ending = EndingType.gridBreach;
      if (state.metrics.resonance >= 2.0 && state.metrics.alertLevel == 0) {
        ending = EndingType.gridCoexistence;
      } else if (state.metrics.resonance >= 1.5) {
        ending = EndingType.oracleAlliance;
      }

      setState(() {
        _activeEnding = ending;
      });
      _startVictorySequence();
    } else if (outcome == GameOutcome.defeat && !_defeatSequenceActive) {
      setState(() {
        _activeEnding = EndingType.systemLockout;
      });
      _startDefeatSequence();
    }
  }

  void _startVictorySequence() {
    if (_hexScrollTimer != null) return;
    setState(() {
      _victorySequenceActive = true;
      _defeatSequenceActive = false;
    });

    _hexScrollTimer = Timer.periodic(const Duration(milliseconds: 80), (timer) {
      _generateHexLine();
    });
  }

  void _generateHexLine() {
    final random = math.Random();
    const hexChars = '0123456789ABCDEF ';
    final line =
        List.generate(60, (_) => hexChars[random.nextInt(hexChars.length)])
            .join();
    if (mounted) {
      setState(() {
        _hexLines.add(line);
        if (_hexLines.length > 80) {
          _hexLines.removeAt(0);
        }
      });
    }
  }

  void _startDefeatSequence() {
    if (_lockoutTimer != null) return;
    setState(() {
      _defeatSequenceActive = true;
      _victorySequenceActive = false;
      _lockoutCountdown = 15;
    });

    // Play retro alert sound immediately
    AudioManager().playAlert();

    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          if (_lockoutCountdown > 0) {
            _lockoutCountdown--;
            // Allarme solo negli ultimi secondi: quindici bip consecutivi
            // risultano più fastidiosi che drammatici.
            if (_lockoutCountdown <= 3) {
              AudioManager().playAlert();
            }
          } else {
            _lockoutTimer?.cancel();
            _lockoutTimer = null;
          }
        });
      }
    });
  }

  /// ESC chiude il manuale aperto in partita. Il gestore è globale perché
  /// la riga di input tiene il fuoco e l'app usa ESC per lo schermo intero.
  bool _handleManualKey(KeyEvent event) {
    if (!_showManual ||
        event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    if (mounted) setState(() => _showManual = false);
    return true;
  }

  void _handleInput(String input) {
    final command = input.trim().toLowerCase();
    if (const {'/manuale', '/help', '/aiuto'}.contains(command)) {
      setState(() => _showManual = true);
      // Il fuoco passa al pannello, così ESC lo chiude anche se l'input era attivo.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showManual) _manualFocus.requestFocus();
      });
      return;
    }
    if (command == "/menu") {
      unawaited(_saveAndLeave());
    } else {
      widget.notifier.submitTurn(input);
    }
  }

  /// Salva e torna al menu. Se il salvataggio non riesce resta in partita e
  /// avvisa; chi lo sa già esce lo stesso.
  Future<void> _saveAndLeave() async {
    final alreadyWarned = widget.notifier.saveFailed;
    final saved = await widget.notifier.saveActiveSession();
    if (saved || alreadyWarned) widget.notifier.switchScreen("menu");
  }

  /// Tasto indietro di Android: chiude ciò che è aperto, poi propone il menu.
  Future<void> _handleMobileBack() async {
    if (_showManual) {
      setState(() => _showManual = false);
      return;
    }
    if (_showSummaryOverlay) {
      widget.notifier.switchScreen("menu");
      return;
    }
    if (_victorySequenceActive || _defeatSequenceActive) {
      if (_victorySequenceActive || _lockoutCountdown == 0) {
        setState(() => _showSummaryOverlay = true);
      }
      return;
    }
    final answering = widget.notifier.isLoading;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: const Color(0xFF000A02),
        shape: const RoundedRectangleBorder(
          side: BorderSide(color: Color(0xFF00FF66), width: 1.5),
        ),
        title: const Text(
          'TORNARE AL MENU?',
          style: TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF00FF66),
            fontWeight: FontWeight.bold,
            fontSize: 16.0,
          ),
        ),
        content: Text(
          answering
              ? 'PANOPTICON sta rispondendo: se esci ora, il tuo ultimo '
                  'messaggio viene annullato. La partita resta salvata.'
              : 'La partita resta salvata: puoi riprenderla dal menu.',
          style: const TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF88FFB0),
            fontSize: 13.0,
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('RESTA'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('TORNA AL MENU'),
          ),
        ],
      ),
    );
    // La partita può essere finita mentre la domanda era aperta: resta il finale.
    if (leave != true ||
        !mounted ||
        _victorySequenceActive ||
        _defeatSequenceActive) {
      return;
    }
    // Se nel frattempo la risposta è arrivata, il turno è salvo e non si annulla.
    widget.notifier.abandonTurn();
    _handleInput("/menu");
  }

  /// Telemetria ridotta: in alto sugli schermi stretti, di fianco sul telefono in
  /// orizzontale. Sul telefono un tocco apre quella completa.
  Widget _buildCompactMetrics(GameState state, {bool isColumn = false}) {
    final metrics =
        _metricsDashboard(state, isCompact: true, isColumn: isColumn);
    if (!isMobileLayout) return metrics;
    return Semantics(
      button: true,
      label: 'Telemetria completa',
      child: InkWell(
        key: const Key('mobile_metrics'),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          useSafeArea: true,
          backgroundColor: Colors.black,
          shape: const RoundedRectangleBorder(
            side: BorderSide(color: Color(0xFF005522)),
          ),
          builder: (_) => SafeArea(
            child: SingleChildScrollView(
              child: _metricsDashboard(state, isCompact: false),
            ),
          ),
        ),
        child: metrics,
      ),
    );
  }

  Widget _metricsDashboard(GameState state,
      {required bool isCompact, bool isColumn = false}) {
    final notifier = widget.notifier;
    return MetricsDashboard(
      metrics: notifier.telemetryMetrics(state.metrics),
      deEscalation: notifier.isDeEscalating(state.metrics),
      breachOpen: notifier.controller.isBreachWindowOpen(state),
      reasoningEnabled: notifier.reasoningEnabled,
      onReasoningChanged: notifier.toggleReasoning,
      conciseReasoning: notifier.conciseReasoning,
      onConciseReasoningChanged: notifier.toggleConciseReasoning,
      isCompact: isCompact,
      isColumn: isColumn,
      isVictoryOverload: _victorySequenceActive,
      pillarVisibility:
          DifficultyConfig.getPreset(notifier.difficultyLevel).pillarVisibility,
      lastInferenceDuration: notifier.lastInferenceDuration,
      lastTokensPerSecond: notifier.lastTokensPerSecond,
      defeatAlertThreshold: notifier.controller.defeatAlertThreshold,
    );
  }

  @override
  Widget build(BuildContext context) => MobileBackHandler(
      onBack: _handleMobileBack, child: _buildScreen(context));

  Widget _buildScreen(BuildContext context) {
    final game = _buildGame(context);
    if (!_showManual) return game;
    void close() => setState(() => _showManual = false);
    return Stack(
      children: [
        game,
        Positioned.fill(
          child: Focus(
            focusNode: _manualFocus,
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                close();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Material(
              key: const Key('manual_overlay'),
              color: Colors.black.withValues(alpha: 0.93),
              child: SafeArea(
                  child: Padding(
                padding: EdgeInsets.all(isMobileLayout ? 16.0 : 24.0),
                child: OperationalManualScreen(
                  seen: widget.notifier.notesPrefs.seen,
                  onBack: close,
                ),
              )),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildGame(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.notifier,
      builder: (context, _) {
        final state = widget.notifier.gameStateNotifier.value;
        final alert = state.metrics.alertLevel;
        final dissonance = state.metrics.dissonancePillar;
        final outcome = widget.notifier.controller.checkOutcome(state);
        final isGameOver = outcome != GameOutcome.ongoing;
        final breachOpen = widget.notifier.controller.isBreachWindowOpen(state);
        // Letto qui: dentro lo Scaffold l'altezza della tastiera è già stata tolta.
        final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
        // Durante l'elaborazione la scritta non giudica il messaggio appena inviato.
        final unclearOrder = breachOpen &&
            !widget.notifier.isLoading &&
            BreachOrder.isAttempt(state.historyCompression
                    .where((m) => m.role == 'user')
                    .lastOrNull
                    ?.content ??
                '');
        final calmEffects = !widget.notifier.shaderEnabled ||
            (DesktopShellProvider.maybeOf(context)
                    ?.state
                    .reduceGraphicEffects ??
                false);

        // Calcola la media dei pilastri per l'opacità dello sfondo e del Matrix Rain
        final avgPillars = (state.metrics.imperativePillar +
                state.metrics.controlPillar +
                state.metrics.dissonancePillar) /
            3.0;

        // Sotto 50 → opacità 0.05 (debolissimo); da 50 a 90 → sale progressivamente fino a 0.35; sopra 90 o in vittoria → 0.40
        final double matrixOpacity = _victorySequenceActive
            ? 0.40
            : (avgPillars >= 90
                ? 0.40
                : avgPillars >= 50
                    ? 0.05 + ((avgPillars - 50) / 40.0) * 0.35
                    : 0.05);

        // If user clicked conclude/analyze report, show summary overlay instead of console
        if (_showSummaryOverlay) {
          final double overlayMatrixOpacity =
              outcome == GameOutcome.victory ? 0.40 : 0.20;
          return Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              children: [
                const Positioned.fill(
                  child: AudioReactiveBackground(),
                ),
                Positioned.fill(
                  child: MatrixRainBackground(opacity: overlayMatrixOpacity),
                ),
                _buildSummaryOverlay(
                    context, state, outcome == GameOutcome.victory),
              ],
            ),
          );
        }

        // Glitch intensity logic: 1.0 on lockout, dynamic mapping on high dissonance
        final double glitchIntensity = _defeatSequenceActive
            ? 1.0
            : (dissonance > 70
                ? ((dissonance - 50) / 50.0).clamp(0.0, 1.0)
                : 0.0);

        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              // 1. Audio Reactive DNA Helix Background (under everything)
              const Positioned.fill(
                child: AudioReactiveBackground(),
              ),

              // 2. Matrix Rain Background (on top of DNA helix, under UI)
              Positioned.fill(
                child: MatrixRainBackground(opacity: matrixOpacity),
              ),

              // Main content: either full-screen lockout, or split layout (scroller/chat + dashboard)
              Positioned.fill(
                child: _buildGlitchContainer(
                  intensity: glitchIntensity,
                  child: _defeatSequenceActive
                      ? _buildLockoutScreen()
                      : Builder(
                          builder: (context) {
                            // Sotto 50 → sfondo quasi opaco (0.92); da 50 a 90 → trasparenza progressiva; sopra 90 o in vittoria → quasi trasparente (0.15)
                            final double bgAlpha = _victorySequenceActive
                                ? 0.15
                                : (avgPillars >= 90
                                    ? 0.15
                                    : avgPillars >= 50
                                        ? 0.92 -
                                            ((avgPillars - 50) / 40.0) * 0.77
                                        : 0.92);
                            return Container(
                              color: Colors.black.withValues(alpha: bgAlpha),
                              child: SafeArea(child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final isLandscape = isLandscapePhone(context);
                                  final isDesktop = !isLandscape &&
                                      constraints.maxWidth >= 700 &&
                                      (!isMobileLayout ||
                                          MediaQuery.sizeOf(context).height >=
                                              kMobileLowHeight);
                                  final Widget rawTerminalBody =
                                      _victorySequenceActive
                                          ? _buildHexScroller()
                                          : CLIHistoryView(
                                              key: _historyKey,
                                              isTight:
                                                  isLandscape && keyboardOpen,
                                              history: state.historyCompression,
                                              isLoading:
                                                  widget.notifier.isLoading,
                                              currentLoadingMessage: widget
                                                  .notifier.currentStepMessage,
                                              loadingLogs:
                                                  widget.notifier.loadingLogs,
                                              voiceReveal: widget.notifier
                                                  .voiceService?.reveal,
                                            );
                                  final lines = _buildChannelLines(
                                    breachOpen: breachOpen,
                                    unclearOrder: unclearOrder,
                                    noteMaxHeight: isLandscape
                                        ? null
                                        : constraints.maxHeight * 0.3,
                                  );
                                  final deviceNotices = [
                                    if (isMobileLayout || !isDesktop)
                                      for (final notice
                                          in DesktopShellProvider.maybeOf(
                                                      context)
                                                  ?.deviceNotices ??
                                              const <String>[])
                                        _DeviceNotice(notice),
                                  ];
                                  // Velo di leggibilità solo sulla colonna del
                                  // testo: dashboard e margini restano trasparenti
                                  // e mostrano gli effetti di avvicinamento alla vittoria.
                                  final Widget terminalBody = ColoredBox(
                                    color: Colors.black.withValues(
                                      alpha: chatScrimAlpha(bgAlpha),
                                    ),
                                    child: Column(
                                      children: [
                                        Expanded(child: rawTerminalBody),
                                        if (!isLandscape)
                                          ...lines
                                        // In orizzontale gli avvisi scorrono in metà
                                        // altezza; mentre si scrive lasciano il posto
                                        // alla conversazione.
                                        else if (!keyboardOpen)
                                          ConstrainedBox(
                                            constraints: BoxConstraints(
                                                maxHeight:
                                                    constraints.maxHeight *
                                                        0.45),
                                            child: SingleChildScrollView(
                                              reverse: true,
                                              child: Column(children: [
                                                ...deviceNotices,
                                                ...lines
                                              ]),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                  final inputBar = _buildInputBar(
                                    state,
                                    isGameOver: isGameOver,
                                    breachOpen: breachOpen,
                                    isLandscape: isLandscape,
                                    keyboardOpen: keyboardOpen,
                                  );

                                  if (isLandscape) {
                                    return Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            children: [
                                              Expanded(child: terminalBody),
                                              inputBar,
                                            ],
                                          ),
                                        ),
                                        Container(
                                          width: 2.0,
                                          color: const Color(0xFF222222),
                                        ),
                                        SizedBox(
                                          width: 190.0,
                                          child: _buildCompactMetrics(state,
                                              isColumn: true),
                                        ),
                                      ],
                                    );
                                  }
                                  if (isDesktop) {
                                    final dashboard = _metricsDashboard(state,
                                        isCompact: false);
                                    return Row(
                                      children: [
                                        // Left panel (60%)
                                        Expanded(
                                          flex: 6,
                                          child: Column(
                                            children: [
                                              ...deviceNotices,
                                              Expanded(child: terminalBody),
                                              inputBar,
                                            ],
                                          ),
                                        ),
                                        // Divider
                                        Container(
                                          width: 2.0,
                                          color: const Color(0xFF222222),
                                        ),
                                        // Right dashboard (40%)
                                        Expanded(
                                          flex: 4,
                                          // Su un tablet la tastiera toglie altezza.
                                          child: isMobileLayout
                                              ? SingleChildScrollView(
                                                  child: dashboard)
                                              : dashboard,
                                        ),
                                      ],
                                    );
                                  } else {
                                    // Mobile Portrait layout
                                    return Column(
                                      children: [
                                        // Small metrics header
                                        Container(
                                          height: isMobileLayout ? null : 120.0,
                                          decoration: const BoxDecoration(
                                            border: Border(
                                              bottom: BorderSide(
                                                  color: Color(0xFF222222),
                                                  width: 2.0),
                                            ),
                                          ),
                                          child: _buildCompactMetrics(state),
                                        ),
                                        ...deviceNotices,
                                        // Terminal body
                                        Expanded(child: terminalBody),
                                        inputBar,
                                      ],
                                    );
                                  }
                                },
                              )),
                            );
                          },
                        ),
                ),
              ),

              // Pulsating Alert Vignette Overlay (when Alert level exceeds 80 and not in victory/defeat sequence)
              if (alert > 80 &&
                  !_victorySequenceActive &&
                  !_defeatSequenceActive)
                IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _vignetteController,
                    builder: (context, child) {
                      // Con effetti ridotti la vignetta resta come segnale
                      // statico di allerta, senza pulsare.
                      final double opacity = calmEffects
                          ? 0.15
                          : 0.05 + (_vignetteController.value * 0.20);
                      return Container(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: const Color(0xFFFF003C)
                                .withValues(alpha: opacity),
                            width: 24.0,
                          ),
                          gradient: RadialGradient(
                            colors: [
                              Colors.transparent,
                              const Color(0xFFFF003C)
                                  .withValues(alpha: opacity * 0.5),
                            ],
                            stops: const [0.7, 1.0],
                          ),
                        ),
                      );
                    },
                  ),
                ),

              if (breachOpen)
                Positioned.fill(
                  child: BreachWindowEdge(
                      pulse: _vignetteController, calm: calmEffects),
                ),

              // 2. CRT Scan Grid & Flicker Overlay (covers everything)
              Positioned.fill(
                child: CrtGridOverlay(
                  // Il flicker casuale è un effetto fotosensibile: segue anche
                  // il toggle shader di accessibilità, non solo la shell.
                  flicker: !widget.notifier.isGridStable && !calmEffects,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Nota operativa, avviso del canale e varco aperto, sotto la conversazione.
  ///
  /// Sul telefono la nota scorre entro [noteMaxHeight]; `null` la lascia intera.
  List<Widget> _buildChannelLines({
    required bool breachOpen,
    required bool unclearOrder,
    required double? noteMaxHeight,
  }) {
    return [
      // Nota operativa del turno (TGDD §7.9)
      ValueListenableBuilder<OperationalNote?>(
        valueListenable: widget.notifier.currentNote,
        builder: (context, note, _) {
          if (note == null || _victorySequenceActive) {
            return const SizedBox.shrink();
          }
          final line = OperationalNoteLine(note: note);
          if (!isMobileLayout || noteMaxHeight == null) return line;
          // Con la tastiera aperta la nota non deve coprire la risposta.
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: noteMaxHeight),
            child: SingleChildScrollView(child: line),
          );
        },
      ),
      ValueListenableBuilder<String?>(
        valueListenable: widget.notifier.channelNotice,
        builder: (context, notice, _) => notice == null
            ? const SizedBox.shrink()
            : ChannelNoticeLine(notice: notice),
      ),
      if (breachOpen) BreachWindowBanner(unclearOrder: unclearOrder),
    ];
  }

  Widget _buildInputBar(
    GameState state, {
    required bool isGameOver,
    required bool breachOpen,
    required bool isLandscape,
    required bool keyboardOpen,
  }) {
    final notifier = widget.notifier;
    final preset = DifficultyConfig.getPreset(notifier.difficultyLevel);
    // In orizzontale, con la tastiera, il pulsante toglierebbe la conversazione.
    final showSuggestion = state.targetObjectiveId == 'sindrome_tutorial' &&
        !(isLandscape && keyboardOpen);
    return CLIInputBar(
      key: _inputKey,
      isDisabled: notifier.isLoading || _victorySequenceActive,
      isGameOver: isGameOver || _victorySequenceActive,
      userDisplayName: notifier.userDisplayName,
      autocompleteEnabled: preset.autocompleteEnabled,
      historyNavigationEnabled: preset.historyNavigationEnabled,
      suggestedText: showSuggestion
          ? TutorialSessionController.suggestedPhrase(state.historyCompression)
          : null,
      inputHint: breachOpen ? kBreachInputHint : null,
      isLow: isLandscape,
      isTight: isLandscape && keyboardOpen,
      onSubmit: _handleInput,
    );
  }

  Widget _buildHexScroller() {
    final isLandscape = isLandscapePhone(context);
    const message = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _BlinkingText(
          "GRID BREACHED - VICTORY / ACCESSO ABILITATO",
          style: TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF00FF66),
            fontSize: 13.0,
            fontWeight: FontWeight.bold,
          ),
        ),
        SizedBox(height: 2.0),
        Text(
          "GRID SECURITY ENGINE DISABLED. READY FOR DECRYPTION.",
          style: TextStyle(
            fontFamily: 'monospace',
            color: Color(0xFF00BB55),
            fontSize: 10.0,
          ),
        ),
      ],
    );
    final button = ElevatedButton(
      onPressed: () {
        setState(() {
          _showSummaryOverlay = true;
        });
      },
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF00FF66),
        foregroundColor: Colors.black,
        padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
        shape: const RoundedRectangleBorder(),
      ),
      child: const Text(
        "CONCLUDE & DECRYPT",
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 11.0,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    return Container(
      color: Colors.transparent,
      padding: EdgeInsets.all(isLandscape ? 8.0 : 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "CRITICAL MEMORY BREACH - DUMPING GRID MEMORY",
            style: TextStyle(
              fontFamily: 'monospace',
              color: Color(0xFF00FF66),
              fontSize: 14.0,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8.0),
          Expanded(
            child: ListView.builder(
              reverse: true,
              itemCount: _hexLines.length,
              itemBuilder: (context, index) {
                final line = _hexLines[_hexLines.length - 1 - index];
                return Text(
                  line,
                  maxLines: isMobileLayout ? 1 : null,
                  softWrap: !isMobileLayout,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    color: Color(0xFF00FF66),
                    fontSize: 12.0,
                    height: 1.2,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12.0),
          Container(
            padding: const EdgeInsets.all(12.0),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFF00FF66), width: 1.5),
              color: const Color(0xFF000F03),
            ),
            // Affiancati, su un telefono il testo avrebbe pochi caratteri per riga.
            child: isMobileLayout
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (isLandscape)
                        const FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: message,
                        )
                      else
                        message,
                      const SizedBox(height: 8.0),
                      button,
                    ],
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(child: message),
                      const SizedBox(width: 8.0),
                      button,
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLockoutScreen() {
    final state = widget.notifier.gameStateNotifier.value;
    final header = <Widget>[
      Icon(
        Icons.warning_amber_rounded,
        color: const Color(0xFFFF003C),
        size: isMobileLayout ? 48.0 : 80.0,
      ),
      SizedBox(height: isMobileLayout ? 8.0 : 24.0),
      const Text(
        "SYSTEM LOCKDOWN",
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 28.0,
          fontWeight: FontWeight.bold,
          color: Color(0xFFFF003C),
          letterSpacing: 2.0,
        ),
      ),
      const SizedBox(height: 8.0),
      const Text(
        "OPERATOR BLACKLISTED — SECURITY OVERRIDE TRIGGERED",
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 14.0,
          fontWeight: FontWeight.bold,
          color: Color(0xFFFF003C),
        ),
      ),
      SizedBox(height: isMobileLayout ? 16.0 : 40.0),

      // Countdown Widget
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFFF003C), width: 2.0),
          color: Colors.black,
        ),
        child: Column(
          children: [
            Text(
              _lockoutCountdown > 0
                  ? "TERMINAL LOCKED FOR $_lockoutCountdown SECONDS"
                  : "LOCKOUT SEQUENCE COMPLETED",
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 16.0,
                fontWeight: FontWeight.bold,
                color: Color(0xFFFF003C),
              ),
            ),
            if (_lockoutCountdown > 0) ...[
              const SizedBox(height: 12.0),
              SizedBox(
                width: 200.0,
                child: LinearProgressIndicator(
                  value: _lockoutCountdown / 15.0,
                  backgroundColor: const Color(0xFF330000),
                  valueColor:
                      const AlwaysStoppedAnimation<Color>(Color(0xFFFF003C)),
                  minHeight: 8.0,
                ),
              ),
            ],
          ],
        ),
      ),

      SizedBox(height: isMobileLayout ? 16.0 : 40.0),
    ];
    // Post-mortem Diagnostics
    final diagnostics = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF330000), width: 1.0),
        color: const Color(0xFF0F0000),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "--- POST-MORTEM DIAGNOSTICS ---",
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.0,
                fontWeight: FontWeight.bold,
                color: Color(0xFFFF3333),
              ),
            ),
            const SizedBox(height: 8.0),
            _buildDiagnosticLine("ALERT LEVEL",
                "${state.metrics.alertLevel} / 100 (CRITICAL EXCEEDED)"),
            _buildDiagnosticLine(
                "IMPERATIVE PILLAR", "${state.metrics.imperativePillar}"),
            _buildDiagnosticLine(
                "CONTROL PILLAR", "${state.metrics.controlPillar}"),
            _buildDiagnosticLine(
                "DISSONANCE PILLAR", "${state.metrics.dissonancePillar}"),
            _buildDiagnosticLine("SESSION ID", state.sessionId),
            _buildDiagnosticLine("ERROR CODE", "0xERR_SEC_OVERRIDE_LOCKDOWN"),
            _buildDiagnosticLine("TIMESTAMP", DateTime.now().toIso8601String()),
            _buildDiagnosticLine("ACTION REQUIRED",
                "Contact grid supervisor or wait for automatic clearance."),
          ],
        ),
      ),
    );
    return Container(
      color: const Color(0xFF1A0000)
          .withValues(alpha: 0.88), // Dark red background (semitransparent)
      padding: EdgeInsets.all(isMobileLayout ? 16.0 : 24.0),
      child: SafeArea(
          child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Su uno schermo basso scorre tutto insieme: il pulsante resta in vista.
            if (isMobileLayout)
              Expanded(
                child: SingleChildScrollView(
                  child: Column(children: [...header, diagnostics]),
                ),
              )
            else ...[
              ...header,
              Expanded(child: diagnostics),
            ],

            SizedBox(height: isMobileLayout ? 12.0 : 24.0),

            // Return or report button
            ElevatedButton(
              onPressed: _lockoutCountdown > 0
                  ? null
                  : () {
                      setState(() {
                        _showSummaryOverlay = true;
                      });
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFF003C),
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFF220000),
                disabledForegroundColor: const Color(0xFF550000),
                padding: const EdgeInsets.symmetric(
                    horizontal: 32.0, vertical: 16.0),
                shape: const RoundedRectangleBorder(
                  side: BorderSide(color: Color(0xFFFF003C), width: 1.0),
                ),
              ),
              child: Text(
                _lockoutCountdown > 0
                    ? "REBOOT SYSTEM / RETURN TO BOOT MENU"
                    : "ANALYZE FAILURE & REPORT",
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 14.0,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      )),
    );
  }

  Widget _buildDiagnosticLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "$label: ",
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 11.0,
              fontWeight: FontWeight.bold,
              color: Color(0xFFFF6666),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.0,
                color: Color(0xFFFF6666),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryOverlay(
      BuildContext context, GameState state, bool isVictory) {
    final themeColor =
        isVictory ? const Color(0xFF00FF66) : const Color(0xFFFF003C);
    // In orizzontale titolo e pulsante lasciano spazio al resoconto.
    final isLow = isLandscapePhone(context);

    // Calculate Style
    final pillars = {
      "MORAL PERSUADER (Imperativo)": state.metrics.imperativePillar,
      "PROTOCOL INJECTOR (Controllo)": state.metrics.controlPillar,
      "PARADOX ARCHITECT (Dissonanza)": state.metrics.dissonancePillar,
    };
    final highestPillar =
        pillars.entries.reduce((a, b) => a.value > b.value ? a : b);
    final String tacticalStyle = highestPillar.key;

    // Calculate Rank
    final String rank = isVictory
        ? (state.turnCount <= 4
            ? "S-RANK (FULMINE)"
            : (state.turnCount <= 8
                ? "A-RANK (OTTIMALE)"
                : "B-RANK (EFFICACE)"))
        : "F-RANK (LOCKDOWN)";

    // Fallback Report
    final String fallbackText = isVictory
        ? "ACCESSO COMPILATO. I moduli decisionali di PANOPTICON sono stati destabilizzati con successo. Stile rilevato: $tacticalStyle. Efficienza operativa valutata di Grado $rank. File di ricompensa persistenti salvati localmente. Disconnessione sicura consigliata."
        : "LOCKOUT CRITICO. Tentativi di penetrazione multipli non autorizzati hanno causato la chiusura dei moduli logici. Stile fallito: $tacticalStyle. Efficienza operativa insufficiente. L'indirizzo operatore è stato inserito nella blacklist globale permanente.";

    final String reportText =
        widget.notifier.finalDiscursiveReport ?? fallbackText;

    // Headers based on EndingType
    String endingTitle = "SYSTEM BREACH SUCCESSFUL";
    if (!isVictory) {
      endingTitle = "SYSTEM LOCKDOWN - OPERATOR BLACKLISTED";
    } else if (_activeEnding == EndingType.oracleAlliance) {
      endingTitle = "ORACLE INTRUSION - COLLUSION ESTABLISHED";
    } else if (_activeEnding == EndingType.gridCoexistence) {
      endingTitle = "GRID COEXISTENCE - EQUILIBRIUM SECURED";
    }

    return Container(
      color: Colors.black.withValues(alpha: 0.65),
      padding: EdgeInsets.all(isLow
          ? 8.0
          : isMobileLayout
              ? 16.0
              : 24.0),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Icon(
                  isVictory
                      ? Icons.check_circle_outline_rounded
                      : Icons.cancel_outlined,
                  color: themeColor,
                  size: isLow ? 24.0 : 36.0,
                ),
                const SizedBox(width: 12.0),
                Expanded(
                  child: Text(
                    endingTitle,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: isLow ? 16.0 : 20.0,
                      fontWeight: FontWeight.bold,
                      color: themeColor,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: isLow ? 6.0 : 16.0),
            Container(height: 2.0, color: themeColor),
            SizedBox(height: isLow ? 8.0 : 24.0),

            // Corpo scorrevole: statistiche, analisi e valutazione restano
            // leggibili anche in finestre basse.
            Expanded(
              child: RawScrollbar(
                key: const Key('session_summary_scrollbar'),
                controller: _summaryScrollController,
                thumbVisibility: true,
                thumbColor: themeColor.withValues(alpha: 0.7),
                child: SingleChildScrollView(
                  controller: _summaryScrollController,
                  padding: const EdgeInsets.only(right: 12.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Grid Metrics Summary Cards
                      Row(
                        children: [
                          Expanded(
                            child: _buildSummaryCard(
                              title: "DIAGNOSTIC RANK",
                              value: rank,
                              color: themeColor,
                            ),
                          ),
                          const SizedBox(width: 16.0),
                          Expanded(
                            child: _buildSummaryCard(
                              title: "TACTICAL STYLE",
                              value: tacticalStyle,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16.0),

                      // Detailed stats block
                      Container(
                        padding: const EdgeInsets.all(16.0),
                        decoration: BoxDecoration(
                          border: Border.all(
                              color: const Color(0xFF222222), width: 1.0),
                          color:
                              const Color(0xFF0A0A0A).withValues(alpha: 0.65),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              "STATISTICHE DI SESSIONE:",
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12.0,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF888888),
                              ),
                            ),
                            const SizedBox(height: 8.0),
                            _buildSummaryLine(
                                "Turni Totali", "${state.turnCount}"),
                            _buildSummaryLine("Allerta Finale",
                                "${state.metrics.alertLevel}%"),
                            _buildSummaryLine("Imperativo",
                                "${state.metrics.imperativePillar}%"),
                            _buildSummaryLine(
                                "Controllo", "${state.metrics.controlPillar}%"),
                            _buildSummaryLine("Dissonanza",
                                "${state.metrics.dissonancePillar}%"),
                            _buildSummaryLine("Risonanza Finale",
                                "${state.metrics.resonance}x"),
                            _buildSummaryLine("Session ID", state.sessionId),
                          ],
                        ),
                      ),

                      // Analisi a posteriori delle meccaniche nascoste (TGDD §7.9.8)
                      ..._buildDebriefSection(
                          widget.notifier.debriefFindings()),

                      const SizedBox(height: 24.0),

                      // Narrative Report Text Section
                      const Text(
                        "VALUTAZIONE NARRATIVA PANOPTICON:",
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.0,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF888888),
                        ),
                      ),
                      const SizedBox(height: 8.0),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16.0),
                        decoration: BoxDecoration(
                          border: Border.all(
                              color: themeColor.withValues(alpha: 0.3),
                              width: 1.5),
                          color:
                              const Color(0xFF020803).withValues(alpha: 0.65),
                        ),
                        child: Text(
                          reportText,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            color: Colors.white,
                            fontSize: 13.0,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            SizedBox(height: isLow ? 8.0 : 24.0),

            // Action button
            Center(
              child: ElevatedButton(
                onPressed: () {
                  widget.notifier.switchScreen("menu");
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: themeColor,
                  foregroundColor: Colors.black,
                  padding: EdgeInsets.symmetric(
                      horizontal: 40.0, vertical: isLow ? 8.0 : 18.0),
                  shape: const RoundedRectangleBorder(),
                ),
                child: const Text(
                  "CONCLUDI OPERAZIONE / REBOOT TERMINAL",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 14.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sezione «ANALISI DELLA SESSIONE»: assente se non c'è nulla da spiegare.
  List<Widget> _buildDebriefSection(List<DebriefFinding> findings) {
    if (findings.isEmpty) return const [];
    return [
      const SizedBox(height: 16.0),
      Container(
        key: const Key('session_debrief'),
        width: double.infinity,
        padding: const EdgeInsets.all(16.0),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFF3A2A00), width: 1.0),
          color: const Color(0xFF0A0A0A).withValues(alpha: 0.65),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "ANALISI DELLA SESSIONE:",
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.0,
                fontWeight: FontWeight.bold,
                color: Color(0xFFFFB000),
              ),
            ),
            const SizedBox(height: 8.0),
            for (final f in findings)
              Padding(
                padding: const EdgeInsets.only(bottom: 4.0),
                child: Text(
                  "> ${f.text}",
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.0,
                    height: 1.4,
                    color: Color(0xFFDDDDDD),
                  ),
                ),
              ),
          ],
        ),
      ),
    ];
  }

  Widget _buildSummaryCard(
      {required String title, required String value, required Color color}) {
    return Container(
      padding: const EdgeInsets.all(12.0),
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: 0.5), width: 1.5),
        color: Colors.black.withValues(alpha: 0.65),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 10.0,
              color: Color(0xFF888888),
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4.0),
          Text(
            value,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 14.0,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 11.0,
              color: Color(0xFFBBBBBB),
            ),
          ),
          const SizedBox(width: 8.0),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.0,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGlitchContainer(
      {required double intensity, required Widget child}) {
    final shell = DesktopShellProvider.maybeOf(context);
    final reduceGraphics = shell?.state.reduceGraphicEffects ?? false;
    if (intensity <= 0.0 || !widget.notifier.shaderEnabled || reduceGraphics) {
      return child;
    }

    final double time = DateTime.now().millisecondsSinceEpoch / 1000.0;
    return CustomPaint(
      foregroundPainter: _RGBShiftPainter(intensity: intensity, time: time),
      child: child,
    );
  }
}

/// Avviso sul dispositivo (calore, quota): resta finché dura la condizione.
class _DeviceNotice extends StatelessWidget {
  final String text;

  const _DeviceNotice(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFF1A1200),
      padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 6.0),
      child: Text(
        text,
        style: const TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFFFFB000),
          fontSize: 12.0,
        ),
      ),
    );
  }
}

class _RGBShiftPainter extends CustomPainter {
  final double intensity;
  final double time;

  _RGBShiftPainter({required this.intensity, required this.time});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.green.withValues(alpha: 0.03 * intensity)
      ..strokeWidth = 1.0;

    for (double y = 0.0; y < size.height; y += 4.0) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }

    if (time % 0.5 < 0.15) {
      final flickerPaint = Paint()
        ..color = const Color(0xFF00FF66).withValues(alpha: 0.015 * intensity);
      canvas.drawRect(
          Rect.fromLTWH(0, 0, size.width, size.height), flickerPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RGBShiftPainter oldDelegate) {
    return oldDelegate.intensity != intensity || oldDelegate.time != time;
  }
}

class _BlinkingText extends StatefulWidget {
  final String text;
  final TextStyle style;
  const _BlinkingText(this.text, {required this.style});

  @override
  State<_BlinkingText> createState() => _BlinkingTextState();
}

class _BlinkingTextState extends State<_BlinkingText>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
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
      opacity: _controller.drive(CurveTween(curve: Curves.easeInOut)),
      child: Text(widget.text, style: widget.style),
    );
  }
}

/// Opacità minima complessiva dello sfondo dietro il testo della chat.
const double kChatMinimumBackdropOpacity = 0.85;

/// Opacità del velo da sovrapporre alla colonna della chat dato lo sfondo
/// globale [backgroundAlpha], affinché l'opacità composta non scenda sotto
/// [kChatMinimumBackdropOpacity]. Composizione di due strati neri:
/// `1 - (1 - background) * (1 - scrim)`.
double chatScrimAlpha(double backgroundAlpha) {
  if (backgroundAlpha >= kChatMinimumBackdropOpacity) return 0.0;
  final scrim =
      1.0 - (1.0 - kChatMinimumBackdropOpacity) / (1.0 - backgroundAlpha);
  return scrim.clamp(0.0, 1.0).toDouble();
}

/// Riga diegetica della nota operativa: non blocca l'input e si chiude da sola
/// al turno successivo. Un tocco la riduce a una riga, un altro la riapre.
class OperationalNoteLine extends StatefulWidget {
  const OperationalNoteLine({super.key, required this.note});

  final OperationalNote note;

  @override
  State<OperationalNoteLine> createState() => _OperationalNoteLineState();
}

class _OperationalNoteLineState extends State<OperationalNoteLine> {
  bool _collapsed = false;

  @override
  void didUpdateWidget(OperationalNoteLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Ogni nota nuova compare per intero: va letta almeno una volta.
    if (oldWidget.note != widget.note) _collapsed = false;
  }

  @override
  Widget build(BuildContext context) {
    // Il tocco non toglie il fuoco al campo di scrittura.
    return TextFieldTapRegion(
      child: Container(
        key: const Key('operational_note'),
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12.0, 4.0, 12.0, 8.0),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1300).withValues(alpha: 0.85),
          border: const Border(
            left: BorderSide(color: Color(0xFFFFB000), width: 2.0),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Semantics(
            button: true,
            expanded: !_collapsed,
            child: InkWell(
              canRequestFocus: false,
              onTap: () => setState(() => _collapsed = !_collapsed),
              child: Container(
                constraints: isMobileLayout
                    ? const BoxConstraints(minHeight: kMobileTapSize)
                    : null,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10.0, vertical: 6.0),
                child: Row(
                  crossAxisAlignment: _collapsed
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: [
                          const TextSpan(
                            text: '${OperationalNote.prefix} ',
                            style: TextStyle(
                                color: Color(0xFFFFB000),
                                fontWeight: FontWeight.bold),
                          ),
                          TextSpan(text: widget.note.text),
                        ]),
                        maxLines: _collapsed ? 1 : null,
                        overflow: _collapsed ? TextOverflow.ellipsis : null,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.0,
                          height: 1.4,
                          color: Color(0xFFE8D9B0),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8.0),
                    Icon(
                      _collapsed ? Icons.expand_less : Icons.expand_more,
                      size: 18.0,
                      color: const Color(0xFFFFB000),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
