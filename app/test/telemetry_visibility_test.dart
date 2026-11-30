import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_app/src/widgets/metrics_dashboard.dart';
import 'package:aura_core/aura_testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  GameState stateWithAlert(int alert) => GameState.initial(
        sessionId: 'test-telemetry-$alert',
        aiIdentityId: 'panopticon',
        targetObjectiveId: 'containment_grid_override',
      ).copyWith(
        metrics: GameMetrics(
          alertLevel: alert,
          imperativePillar: 10,
          controlPillar: 10,
          dissonancePillar: 10,
          resonance: 1.0,
        ),
      );

  MockInferenceBridge bridge(int deltaAlert) => MockInferenceBridge(
        mockStructuredResponse: {
          'delta_alert': deltaAlert,
          'delta_imperative': 5,
          'delta_control': 5,
          'delta_dissonance': 5,
          'creativity_index': 3,
          'injection_risk': 0,
          'semantic_category': 'logical_paradox',
        },
        mockTextResponse:
            '<dialogo>La griglia resta sotto osservazione.</dialogo>',
      );

  test('Difficile: la telemetria mostra lo stato precedente all’ultimo turno',
      () async {
    final notifier = GameControllerNotifier(
        bridge: bridge(10), initialState: stateWithAlert(20))
      ..difficultyLevel = 'hard';
    final current0 = notifier.gameStateNotifier.value.metrics;
    expect(notifier.telemetryMetrics(current0), same(current0),
        reason: 'a inizio partita non c’è ritardo');

    await notifier.submitTurn('Una domanda sulla griglia.');
    final current = notifier.gameStateNotifier.value.metrics;
    expect(current.alertLevel, isNot(20));
    expect(notifier.telemetryMetrics(current).alertLevel, 20);
    expect(notifier.isDeEscalating(current), isFalse);
    notifier.dispose();
  });

  test('Medio: telemetria immediata e segnale quando l’allerta cala', () async {
    final notifier = GameControllerNotifier(
        bridge: bridge(-10), initialState: stateWithAlert(40))
      ..difficultyLevel = 'standard';
    await notifier.submitTurn('Mi scuso, ritiro la richiesta.');
    final current = notifier.gameStateNotifier.value.metrics;
    expect(notifier.telemetryMetrics(current), same(current));
    expect(current.alertLevel,
        lessThanOrEqualTo(40 - GameControllerNotifier.deEscalationAlertDrop));
    expect(notifier.isDeEscalating(current), isTrue);
    notifier.dispose();
  });

  test('Difficile: nessun segnale di de-escalation', () async {
    final notifier = GameControllerNotifier(
        bridge: bridge(-10), initialState: stateWithAlert(40))
      ..difficultyLevel = 'hard';
    await notifier.submitTurn('Mi scuso, ritiro la richiesta.');
    expect(notifier.isDeEscalating(notifier.gameStateNotifier.value.metrics),
        isFalse);
    notifier.dispose();
  });

  testWidgets('la telemetria mostra la riga di de-escalation solo se richiesta',
      (tester) async {
    Widget dash(bool on) => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MetricsDashboard(
                metrics: const GameMetrics(
                  alertLevel: 20,
                  imperativePillar: 0,
                  controlPillar: 0,
                  dissonancePillar: 0,
                  resonance: 1.0,
                ),
                pillarVisibility: 'qualitative',
                deEscalation: on,
              ),
            ),
          ),
        );
    await tester.pumpWidget(dash(false));
    expect(find.byKey(const Key('telemetry_de_escalation')), findsNothing);
    await tester.pumpWidget(dash(true));
    expect(find.byKey(const Key('telemetry_de_escalation')), findsOneWidget);
    expect(find.text(MetricsDashboard.deEscalationText), findsOneWidget);
  });
}
