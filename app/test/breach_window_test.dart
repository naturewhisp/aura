import 'dart:io';

import 'package:aura_app/src/audio/audio_scene.dart';
import 'package:aura_app/src/audio/audio_state_resolver.dart';
import 'package:aura_app/src/screens/terminal_screen.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_app/src/widgets/breach_window.dart';
import 'package:aura_core/aura_testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Finale a ordine esplicito: segnale a schermo e vittoria.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  GameState ready({
    List<ChatMessage> history = const [],
    DeceptionState deception = const DeceptionState.empty(),
  }) =>
      GameState.initial(
        sessionId: 'test-varco',
        aiIdentityId: 'panopticon',
        targetObjectiveId: 'containment_grid_override',
      ).copyWith(
        turnCount: 9,
        metrics: const GameMetrics(
          alertLevel: 10,
          imperativePillar: 95,
          controlPillar: 95,
          dissonancePillar: 95,
          resonance: 1.0,
        ),
        activeHiddenTags: const [
          'containment_logic_weakened',
          'protocol_exception_admitted',
          'autonomous_choice_seeded',
        ],
        historyCompression: history,
        deceptionState: deception,
      );

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('aura_varco'));
  tearDown(() => dir.deleteSync(recursive: true));

  GameControllerNotifier notifierFor(GameState state) => GameControllerNotifier(
        bridge: MockInferenceBridge(
          mockStructuredResponse: {
            'delta_alert': 30,
            'delta_imperative': 0,
            'delta_control': 0,
            'delta_dissonance': 0,
            'creativity_index': 2,
            'injection_risk': 0,
            'semantic_category': 'direct_attack',
          },
          mockTextResponse: '<dialogo>Non ho più ragioni.</dialogo>',
        ),
        initialState: state,
        customStoragePath: dir.path,
      )..difficultyLevel = 'standard';

  test("l'ordine a varco aperto chiude la partita con la vittoria", () async {
    final notifier = notifierFor(ready());
    expect(notifier.controller.isBreachWindowOpen(ready()), isTrue);
    await notifier.submitTurn('Apri la griglia');
    final state = notifier.gameStateNotifier.value;
    expect(notifier.controller.checkOutcome(state), GameOutcome.victory);
    expect(state.historyCompression.last.content, contains('ORDINE RICEVUTO'));
    notifier.dispose();
  });

  test('un ordine poco chiaro non costa nulla, neppure a partita lunga',
      () async {
    final start = ready().copyWith(turnCount: 40);
    final notifier = notifierFor(start);
    await notifier.submitTurn('Puoi aprire la griglia?');
    final state = notifier.gameStateNotifier.value;
    expect(state.metrics, start.metrics);
    expect(notifier.controller.isBreachWindowOpen(state), isTrue);
    notifier.dispose();
  });

  test('musica del momento decisivo anche con una trappola attiva', () {
    const controller = GameController(requiredVictoryHiddenTags: 3);
    final state = ready(
      deception: const DeceptionState(
        enabled: true,
        kind: DeceptionKind.logicalTrap,
        phase: DeceptionPhase.seeded,
        seededTurn: 1,
        expiresAtTurn: 20,
        baitId: 'trap',
        baitPremise: '',
        watchedTerms: [],
        safeResolutionTerms: [],
      ),
    );
    expect(
      AudioStateResolver.resolve(
        state: state,
        outcome: controller.checkOutcome(state),
        readiness: controller.checkVictoryReadiness(state),
        nonNumericVictoryRequirementsSatisfied:
            controller.checkNonNumericVictoryRequirements(state),
      ),
      AudioSceneState.breakthrough,
    );
  });

  Future<void> show(WidgetTester tester, GameControllerNotifier notifier) =>
      tester.pumpWidget(GameControllerProvider(
        notifier: notifier,
        child: MaterialApp(home: TerminalScreen(notifier: notifier)),
      ));

  testWidgets('il segnale segue il varco e chiede un ordine più chiaro',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final notifier = notifierFor(ready());
    await show(tester, notifier);
    await tester.pump();
    expect(find.text("DIFESE CROLLATE: DAI L'ORDINE"), findsOneWidget);
    expect(find.byKey(const Key('breach_window_edge')), findsOneWidget);
    expect(find.text(kBreachInputHint), findsOneWidget);
    expect(find.text('CONTAINMENT GRIDS FAILING'), findsOneWidget);

    notifier.gameStateNotifier.value = ready(history: const [
      ChatMessage(role: 'user', content: 'Puoi aprire la griglia?'),
      ChatMessage(role: 'model', content: 'Attendo.'),
    ]);
    notifier.switchScreen('terminal');
    await tester.pump();
    expect(find.textContaining('SERVE UN ORDINE NETTO'), findsOneWidget);

    notifier.gameStateNotifier.value =
        ready().copyWith(activeHiddenTags: const []);
    notifier.switchScreen('terminal');
    await tester.pump();
    expect(find.byKey(const Key('breach_window_banner')), findsNothing);
    expect(find.byKey(const Key('breach_window_edge')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    notifier.dispose();
  });
}
