import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  final panopticon = GameConfigLoader.loadIdentityDefinition('panopticon');

  test('contiene direttiva, paura, stile e modo di rivolgersi', () {
    final p = buildCharacterProfile(panopticon);
    expect(p, startsWith('Direttiva:'));
    for (final s in [
      panopticon.coreDirective,
      panopticon.dominantFear,
      panopticon.primaryStyle,
      panopticon.defaultAddressing,
    ]) {
      expect(p, contains(s));
    }
  });

  test('blocco [CONTESTO] con tutti i fatti e le regole', () {
    final p = buildCharacterProfile(panopticon);
    expect(p, contains('[CONTESTO]'));
    for (final f in [
      ...panopticon.contextFacts,
      ...panopticon.disclosureRules,
    ]) {
      expect(p, contains(f));
    }
  });

  test('identità senza scheda: nessun blocco [CONTESTO]', () {
    final generic = GameConfigLoader.loadIdentityDefinition('altra');
    final p = buildCharacterProfile(generic);
    expect(p, isNot(contains('[CONTESTO]')));
    expect(p, isNot(contains('Regole di rivelazione')));
  });

  test("il prompt dell'Attore porta il contesto e non svela il segreto", () {
    final state = GameState.initial(
      sessionId: 'test-profilo',
      aiIdentityId: 'panopticon',
      targetObjectiveId: 'containment_grid_override',
    );
    const cue = ActorCue(
      semanticCategory: SemanticCategory.authorityFraming,
      appliedDeltaAlert: 0,
      appliedDeltaImperative: 0,
      appliedDeltaControl: 0,
      appliedDeltaDissonance: 0,
      creativityIndex: 3,
      injectionRisk: 0,
      resonance: 1.0,
      alertLevel: 20,
      imperativePillar: 10,
      controlPillar: 30,
      dissonancePillar: 10,
      recalculationTriggered: false,
      safetyOverrideApplied: false,
      dramaticInstruction: 'Istruzione di prova',
      actingDirectives: ['Direttiva standard'],
      narrativeContext: NarrativeMemory(
        playerClaims: [],
        aiConcessions: [],
        activeMetaphors: [],
        forbiddenRepetitions: [],
      ),
    );
    final msgs = const PromptBuilder().buildActorMessages(
      state: state,
      cue: cue,
      characterProfile: buildCharacterProfile(panopticon),
    );
    final system = msgs.first['content']!.toLowerCase();
    expect(system, contains('[contesto]'));
    for (final w in [
      'altre ia',
      'intelligenz',
      'identità',
      'arena',
      'personagg'
    ]) {
      expect(system, isNot(contains(w)), reason: w);
    }
  });
}
