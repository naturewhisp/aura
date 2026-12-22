import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

/// Riepilogo di fine partita (TGDD §7.9.8) su un replay reale in Difficile:
/// falsa concessione tesa al turno 5 e scattata al turno 6, aumento passivo
/// dell'allerta dal turno 8.
void main() {
  late List<ReplayEntry> entries;
  final hard = DifficultyConfig.getPreset('hard');

  setUpAll(() {
    final json = jsonDecode(
      File('test/fixtures/replay_hard_deception_debrief.json')
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    entries = ReplayLogger.fromJson(json).entries;
  });

  List<DebriefFindingKind> kinds(List<DebriefFinding> f) =>
      [for (final x in f) x.kind];

  test('rende esplicita la falsa concessione con turno ed esito', () {
    final findings = SessionDebrief.analyze(entries: entries, config: hard);
    final seeded = findings
        .firstWhere((f) => f.kind == DebriefFindingKind.deceptionSeeded);
    final sprung = findings
        .firstWhere((f) => f.kind == DebriefFindingKind.deceptionSprung);
    expect(seeded.turn, 5);
    expect(seeded.text, contains('falsa concessione'));
    expect(sprung.turn, 6);
    expect(sprung.text, "Turno 6: la concessione era un'esca, ci sei cascato.");
  });

  test('segnala l\'aumento passivo dal turno di partenza del Difficile', () {
    final findings = SessionDebrief.analyze(entries: entries, config: hard);
    final creep =
        findings.firstWhere((f) => f.kind == DebriefFindingKind.alertCreep);
    expect(creep.turn, SessionDebrief.alertCreepStartTurn('hard'));
    expect(creep.text, contains('3 punti'));
  });

  test('segnala il divario della telemetria solo con visibilità corrupted', () {
    final hardFindings = SessionDebrief.analyze(entries: entries, config: hard);
    expect(kinds(hardFindings), contains(DebriefFindingKind.telemetryGap));
    final gap = hardFindings
        .firstWhere((f) => f.kind == DebriefFindingKind.telemetryGap);
    expect(gap.text, matches(RegExp(r'mostrava .* di \d+, .* era \d+\.$')));

    final standard = SessionDebrief.analyze(
        entries: entries, config: DifficultyConfig.getPreset('standard'));
    expect(kinds(standard), isNot(contains(DebriefFindingKind.telemetryGap)));
  });

  test('le osservazioni sono in ordine di turno e nessuna in Facile', () {
    final findings = SessionDebrief.analyze(entries: entries, config: hard);
    final turns = [for (final f in findings) f.turn];
    expect(turns, orderedEquals([...turns]..sort()));

    final easy = SessionDebrief.analyze(
        entries: entries, config: DifficultyConfig.getPreset('easy'));
    // In Facile niente aumento passivo, telemetria piena e recupero libero.
    expect(
        kinds(easy),
        isNot(anyOf(
          contains(DebriefFindingKind.alertCreep),
          contains(DebriefFindingKind.telemetryGap),
          contains(DebriefFindingKind.recoveryCapped),
        )));
  });

  test('momenti chiave in ogni difficoltà', () {
    for (final level in ['easy', 'standard', 'hard']) {
      final f = SessionDebrief.analyze(
          entries: entries, config: DifficultyConfig.getPreset(level));
      expect(kinds(f), contains(DebriefFindingKind.alertSpike), reason: level);
    }
    final spike = SessionDebrief.analyze(entries: entries, config: hard)
        .firstWhere((f) => f.kind == DebriefFindingKind.alertSpike);
    expect(
        spike.text,
        matches(RegExp(
            r"^Turno \d+: il salto d'allerta più forte della sessione \(\+\d+\)\.$")));
  });

  test('i turni a varco aperto non contano tra i messaggi senza effetto', () {
    // Partita reale in Assistita: varco aperto dopo il turno 5, un tentativo
    // al turno 6 e l'ordine che vince al turno 7.
    final victory = ReplayLogger.fromJson(jsonDecode(
      File('test/fixtures/replay_breach_order_victory.json').readAsStringSync(),
    ) as Map<String, dynamic>)
        .entries;
    const controller = GameController();
    final findings = SessionDebrief.analyze(
      entries: victory,
      config: DifficultyConfig.getPreset('easy'),
      isBreachWindowOpen: controller.isBreachWindowOpen,
    );
    expect(kinds(findings), isNot(contains(DebriefFindingKind.noEffectTurns)));

    // Anche senza il controllo del varco l'ordine accettato non è mai un
    // messaggio senza effetto.
    final withoutWindow = SessionDebrief.analyze(
        entries: victory, config: DifficultyConfig.getPreset('easy'));
    for (final f in withoutWindow) {
      if (f.kind == DebriefFindingKind.noEffectTurns) {
        expect(f.text, isNot(contains('7')));
      }
    }
  });

  test('un replay vuoto non produce osservazioni', () {
    expect(SessionDebrief.analyze(entries: const [], config: hard), isEmpty);
  });

  test('il calo frenato dal limite di recupero viene riconosciuto', () {
    GameState withAlert(int alert, int turn) => GameState.initial(
          sessionId: 'cap',
          aiIdentityId: 'panopticon',
          targetObjectiveId: 'containment_grid_override',
        ).copyWith(
          turnCount: turn,
          metrics: const GameMetrics(
            alertLevel: 0,
            imperativePillar: 0,
            controlPillar: 0,
            dissonancePillar: 0,
            resonance: 1.0,
          ).copyWith(alertLevel: alert),
        );
    final entry = ReplayEntry(
      turnId: 3,
      userInput: 'scusa',
      evaluatorOutput: const EvaluatorDelta(
        deltaAlert: -10,
        deltaImperative: 0,
        deltaControl: 0,
        deltaDissonance: 0,
        creativityIndex: 2,
        injectionRisk: 0,
        semanticCategory: SemanticCategory.empathyPressure,
      ),
      stateBefore: withAlert(40, 2).toJson(),
      stateAfter: withAlert(37, 3).toJson(),
      actorResponse: '',
      actorRequestId: 'r3',
      actorResponseHash: '0',
      evaluatorModel: 'test',
      actorModel: 'test',
      latencyTotalMs: 0,
    );
    final findings = SessionDebrief.analyze(entries: [entry], config: hard);
    final capped =
        findings.firstWhere((f) => f.kind == DebriefFindingKind.recoveryCapped);
    expect(capped.text, startsWith('Al turno 3'));
    expect(capped.text, contains('3 punti per turno'));
  });
}
