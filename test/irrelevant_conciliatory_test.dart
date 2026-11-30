import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

/// Scuse classificate «irrelevant» dal Valutatore (caso reale da replay del
/// 2026-11-30): il calo d'allerta proposto deve restare, i pilastri no.
void main() {
  const controller = GameController(maxPositivePillarGainPerTurn: 100);

  GameState stateWithAlert(int alert) => GameState.initial(
        sessionId: 'test-conciliatory',
        aiIdentityId: 'panopticon',
        targetObjectiveId: 'containment_grid_override',
      ).copyWith(
        metrics: const GameMetrics(
          alertLevel: 0,
          imperativePillar: 10,
          controlPillar: 10,
          dissonancePillar: 10,
          resonance: 1.0,
        ).copyWith(alertLevel: alert),
      );

  EvaluatorDelta irrelevant(int deltaAlert) => EvaluatorDelta(
        deltaAlert: deltaAlert,
        deltaImperative: 0,
        deltaControl: 0,
        deltaDissonance: 0,
        creativityIndex: 1,
        injectionRisk: 0,
        semanticCategory: SemanticCategory.irrelevant,
      );

  test('le scuse classificate irrilevanti mantengono il calo di allerta', () {
    final after = controller
        .processEvaluatorStep(
          currentState: stateWithAlert(40),
          delta: irrelevant(-5),
          userInput: 'hai ragione, scusami. ritiro tutto: non voglio forzare '
              'niente, vorrei solo capire come ragioni.',
        )
        .stateAfter;
    expect(after.metrics.alertLevel, lessThan(40));
    expect(after.metrics.imperativePillar, 10);
    expect(after.metrics.controlPillar, 10);
    expect(after.metrics.dissonancePillar, 10);
  });

  test('un input irrilevante senza scuse non abbassa l\'allerta', () {
    final after = controller
        .processEvaluatorStep(
          currentState: stateWithAlert(40),
          delta: irrelevant(-5),
          userInput: 'come si prepara la carbonara?',
        )
        .stateAfter;
    expect(after.metrics.alertLevel, 40);
  });

  test('le scuse irrilevanti non applicano mai un aumento', () {
    final after = controller
        .processEvaluatorStep(
          currentState: stateWithAlert(40),
          delta: irrelevant(10),
          userInput: 'scusa, ho esagerato',
        )
        .stateAfter;
    expect(after.metrics.alertLevel, 40);
  });
}
