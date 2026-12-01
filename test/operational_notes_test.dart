import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

/// Note operative contestuali (TGDD §7.9).
void main() {
  final standard = DifficultyConfig.getPreset('standard');
  final hard = DifficultyConfig.getPreset('hard');

  GameMetrics m({
    int alert = 20,
    int imp = 10,
    int ctrl = 10,
    int dis = 10,
    double res = 1.0,
  }) =>
      GameMetrics(
        alertLevel: alert,
        imperativePillar: imp,
        controlPillar: ctrl,
        dissonancePillar: dis,
        resonance: res,
      );

  OperationalNoteContext ctx(GameMetrics before, GameMetrics after,
          {DifficultyConfig? config,
          String response = '',
          bool creep = false,
          bool override = false,
          String? outcome,
          String deception = 'none',
          bool nearVictory = false}) =>
      OperationalNoteContext(
        config: config ?? standard,
        shownBefore: before,
        shownAfter: after,
        turn: 3,
        actorResponse: response,
        alertCreepApplied: creep,
        overrideAvailable: override,
        overrideOutcome: outcome,
        deceptionResult: deception,
        nearVictory: nearVictory,
      );

  List<OperationalNoteId> ids(OperationalNoteContext c) =>
      [for (final n in OperationalNotes.detect(c)) n.id];

  test('ostilità: forte salita con calo del Controllo precede la salita', () {
    final c = ctx(m(), m(alert: 40, ctrl: 0));
    expect(ids(c).take(2),
        [OperationalNoteId.hostility, OperationalNoteId.alertRise]);
    expect(OperationalNotes.next(c, {OperationalNoteId.hostility})!.id,
        OperationalNoteId.alertRise);
  });

  test('tensione in calo, pilastri e risonanza', () {
    final c = ctx(m(alert: 40), m(alert: 30, dis: 20, res: 1.2));
    expect(
        ids(c),
        containsAllInOrder([
          OperationalNoteId.deEscalation,
          OperationalNoteId.pillarMoved,
          OperationalNoteId.resonanceUp,
        ]));
  });

  test('turno senza effetti e note di sistema nella risposta', () {
    final c = ctx(m(), m(), response: '[Errore di sintassi] La griglia regge.');
    expect(ids(c), [OperationalNoteId.noEffect, OperationalNoteId.systemNote]);
  });

  test('vicino al blocco solo quando si supera la linea', () {
    final line =
        standard.defeatAlertThreshold - OperationalNotes.nearDefeatMargin;
    expect(ids(ctx(m(alert: line - 1), m(alert: line))),
        contains(OperationalNoteId.nearDefeat));
    expect(ids(ctx(m(alert: line), m(alert: line + 2))),
        isNot(contains(OperationalNoteId.nearDefeat)));
  });

  test('trappola, override, aumento passivo e prontezza', () {
    final c = ctx(m(), m(),
        deception: 'sprung',
        outcome: 'unstable',
        creep: true,
        override: true,
        nearVictory: true);
    expect(ids(c).first, OperationalNoteId.trapSprung);
    expect(
        ids(c),
        containsAll([
          OperationalNoteId.overrideOutcome,
          OperationalNoteId.alertCreep,
          OperationalNoteId.overrideAvailable,
          OperationalNoteId.nearVictory,
        ]));
    expect(ids(c), isNot(contains(OperationalNoteId.noEffect)));
  });

  test('in visibilità corrupted niente calo né «nessun effetto»', () {
    final c = ctx(m(alert: 40), m(alert: 30), config: hard);
    expect(ids(c), contains(OperationalNoteId.corruptedTelemetry));
    expect(ids(c), isNot(contains(OperationalNoteId.deEscalation)));
    expect(ids(ctx(m(), m(), config: hard)),
        isNot(contains(OperationalNoteId.noEffect)));
  });

  test('nessun testo contiene numeri di delta o soglie', () {
    final c = ctx(m(alert: 10, ctrl: 20), m(alert: 70, ctrl: 0, res: 1.5),
        response: '*rumore*',
        creep: true,
        override: true,
        outcome: 'breached',
        deception: 'sprung',
        nearVictory: true);
    for (final n in OperationalNotes.detect(c)) {
      expect(n.text, isNot(matches(RegExp(r'\d'))), reason: n.id.code);
    }
  });

  test('assistenza canale: senza effetto in Difficile', () {
    expect(OperationalNotes.enabledFor('easy', true), isTrue);
    expect(OperationalNotes.enabledFor('standard', true), isTrue);
    expect(OperationalNotes.enabledFor('hard', true), isFalse);
    expect(OperationalNotes.enabledFor('easy', false), isFalse);
  });

  test('manuale: un titolo e un testo per ogni nota, in ordine N1–N15', () {
    final order = OperationalNotes.manualOrder;
    expect([for (final id in order) id.code],
        [for (var i = 1; i <= 15; i++) 'N$i']);
    for (final id in order) {
      expect(OperationalNotes.titles[id], isNotEmpty);
      expect(OperationalNotes.manualText(id), isNotEmpty);
      expect(OperationalNotes.manualText(id), isNot(matches(RegExp(r'\d'))));
    }
  });

  test('i codici N1–N15 sono unici e reversibili', () {
    final codes = {for (final id in OperationalNoteId.values) id.code};
    expect(codes, hasLength(15));
    for (final id in OperationalNoteId.values) {
      expect(OperationalNoteId.fromCode(id.code), id);
    }
  });
}
