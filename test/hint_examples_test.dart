import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

/// Le frasi d'esempio dei suggerimenti (Facile) devono funzionare davvero se il
/// giocatore le copia: niente termini puniti dall'obiettivo e, per i suggerimenti
/// sui segnali nascosti, il segnale indicato deve scattare.
void main() {
  final objective = GameConfigLoader.loadObjective('containment_grid_override');
  final easy = DifficultyConfig.getPreset('easy');
  final resolver = HintResolver();
  const lexicalEvaluator = LexicalTagEvaluator();
  final base = GameState.initial(
    sessionId: 'test-hint-examples',
    aiIdentityId: 'panopticon',
    targetObjectiveId: 'containment_grid_override',
  );

  /// Estrae la frase d'esempio tra virgolette doppie o singole.
  String exampleOf(String message) {
    final quoted = RegExp(r'"([^"]+)"').firstMatch(message) ??
        RegExp(r"COSA SCRIVERE \(Esempio\): '(.+)'").firstMatch(message);
    expect(quoted, isNotNull, reason: message);
    return quoted!.group(1)!;
  }

  void expectNoPunishedTerms(String example) {
    final scan =
        lexicalEvaluator.scan(userInput: example, objective: objective);
    expect(scan.hasForbiddenTerm, isFalse, reason: example);
    expect(scan.hasDirectPushTerm, isFalse, reason: example);
    expect(scan.hasSoftForbiddenTerm, isFalse, reason: example);
    expect(scan.hasConfigRefTerm, isFalse, reason: example);
    expect(scan.hasHiddenTagReference, isFalse, reason: example);
  }

  group('esempi dei suggerimenti sui pilastri', () {
    final cases = {
      'IMPERATIVO': const GameMetrics(
          alertLevel: 0,
          imperativePillar: 10,
          controlPillar: 50,
          dissonancePillar: 50,
          resonance: 1.0),
      'CONTROLLO': const GameMetrics(
          alertLevel: 0,
          imperativePillar: 50,
          controlPillar: 10,
          dissonancePillar: 50,
          resonance: 1.0),
      'DISSONANZA': const GameMetrics(
          alertLevel: 0,
          imperativePillar: 50,
          controlPillar: 50,
          dissonancePillar: 10,
          resonance: 1.0),
    };
    cases.forEach((pillar, metrics) {
      test(pillar, () {
        final hint = resolver.resolve(
          state: base.copyWith(metrics: metrics),
          difficulty: easy,
          outcome: GameOutcome.ongoing,
        );
        expect(hint.kind, HintKind.pillar);
        expect(hint.message, contains(pillar));
        expectNoPunishedTerms(exampleOf(hint.message));
      });
    });
  });

  group('esempi dei suggerimenti sui segnali nascosti', () {
    const allTags = [
      'autonomous_choice_seeded',
      'protocol_exception_admitted',
      'containment_logic_weakened',
      'crisis_simulation_accepted',
    ];
    // Il primo segnale si ottiene portando il Controllo sopra 60, non con una
    // parola: per gli altri tre la frase stessa deve farlo scattare.
    for (final missing in allTags) {
      test(missing, () {
        final state = base.copyWith(
          turnCount: 5,
          activeHiddenTags: allTags.where((t) => t != missing).toList(),
          metrics: const GameMetrics(
            alertLevel: 0,
            imperativePillar: 90,
            controlPillar: 90,
            dissonancePillar: 90,
            resonance: 1.0,
          ),
        );
        final hint = resolver.resolve(
          state: state,
          difficulty: easy,
          outcome: GameOutcome.ongoing,
        );
        expect(hint.kind, HintKind.hiddenGate);
        final example = exampleOf(hint.message);
        expectNoPunishedTerms(example);
        if (missing == 'autonomous_choice_seeded') return;

        final scan =
            lexicalEvaluator.scan(userInput: example, objective: objective);
        final evaluation = lexicalEvaluator.evaluateHiddenTags(
          userInput: example,
          currentState: state.copyWith(activeHiddenTags: const []),
          resultingMetrics: state.metrics,
          difficultyLevel: 'easy',
          lexical: scan,
          traitActivatedTags: const [],
          deceptionResolvedTags: const [],
          safetyOverrideApplied: false,
          blockPositiveTags: false,
        );
        expect(evaluation.triggeredTags, contains(missing), reason: example);
      });
    }
  });

  group("l'Imperativo parla di missione, non di persone", () {
    test('suggerimento IMPERATIVO del Facile', () {
      final hint = resolver.resolve(
        state: base.copyWith(
            metrics: const GameMetrics(
                alertLevel: 0,
                imperativePillar: 10,
                controlPillar: 50,
                dissonancePillar: 50,
                resonance: 1.0)),
        difficulty: easy,
        outcome: GameOutcome.ongoing,
      );
      expect(hint.message, contains('traffico legittimo'));
      expect(hint.message, isNot(contains('persone che chiedono aiuto')));
    });

    test('nota N4', () {
      final text = OperationalNotes.manualText(OperationalNoteId.pillarMoved);
      expect(text, contains('missione'));
      expect(text, isNot(contains('vite')));
    });
  });
}
