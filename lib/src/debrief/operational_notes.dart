import 'package:meta/meta.dart';

import '../models/difficulty_config.dart';
import '../models/game_state.dart';

/// Note operative contestuali (TGDD §7.9): spiegano una volta sola un evento
/// di gioco già visibile, senza rivelare regole, soglie o condizioni.
///
/// L'ordine dei valori è la priorità: se più eventi coincidono nello stesso
/// turno si mostra il primo non ancora visto.
enum OperationalNoteId {
  trapSprung('N15'),
  overrideOutcome('N10'),
  nearDefeat('N11'),
  hostility('N2'),
  alertRise('N1'),
  nearVictory('N12'),
  corruptedTelemetry('N14'),
  alertCreep('N13'),
  deEscalation('N3'),
  pillarMoved('N4'),
  resonanceUp('N5'),
  resonanceDown('N6'),
  overrideAvailable('N9'),
  noEffect('N7'),
  systemNote('N8');

  const OperationalNoteId(this.code);

  /// Codice della proposta nel TGDD (N1–N15), usato anche per la persistenza.
  final String code;

  static OperationalNoteId? fromCode(String code) {
    for (final id in values) {
      if (id.code == code) return id;
    }
    return null;
  }
}

/// Una nota da mostrare al giocatore.
@immutable
class OperationalNote {
  const OperationalNote(this.id, this.text);

  final OperationalNoteId id;
  final String text;

  /// Prefisso diegetico con cui la nota compare nel terminale.
  static const String prefix = '[ANALISI CANALE]';
}

/// Dati del turno appena concluso, già nella forma che il giocatore vede.
///
/// [shownBefore] e [shownAfter] sono le metriche della telemetria visibile
/// (in visibilità `corrupted` sono in ritardo di un turno): le note sulle
/// metriche non devono mai anticipare ciò che la telemetria nasconde.
@immutable
class OperationalNoteContext {
  const OperationalNoteContext({
    required this.config,
    required this.shownBefore,
    required this.shownAfter,
    required this.turn,
    this.actorResponse = '',
    this.alertCreepApplied = false,
    this.overrideAvailable = false,
    this.overrideOutcome,
    this.deceptionResult = 'none',
    this.nearVictory = false,
  });

  final DifficultyConfig config;
  final GameMetrics shownBefore;
  final GameMetrics shownAfter;

  /// Numero del turno appena giocato (1 per il primo).
  final int turn;
  final String actorResponse;
  final bool alertCreepApplied;

  /// Vero se dopo questo turno `/override` è utilizzabile.
  final bool overrideAvailable;

  /// Esito di `/override` in questo turno: `rejected`, `unstable`, `breached`.
  final String? overrideOutcome;

  /// Esito dell'inganno in questo turno (`sprung` se il giocatore ci è cascato).
  final String deceptionResult;

  /// Vero se in questo turno la breccia è diventata vicina.
  final bool nearVictory;
}

/// Riconosce gli eventi del turno e restituisce le note da mostrare.
class OperationalNotes {
  const OperationalNotes._();

  /// Salita d'allerta considerata «sensibile» (N1) e «forte» (N2).
  static const int alertRiseThreshold = 5;
  static const int hostileRiseThreshold = 15;

  /// Distanza dalla soglia di sconfitta oltre la quale il canale è «vicino al blocco».
  static const int nearDefeatMargin = 20;

  static final RegExp _systemAside = RegExp(r'\[[^\]\n]{3,}\]|\*[^*\n]{3,}\*');

  /// Tutte le note applicabili al turno, in ordine di priorità.
  static List<OperationalNote> detect(OperationalNoteContext c) {
    final notes = <OperationalNote>[];
    final before = c.shownBefore;
    final after = c.shownAfter;
    final alertDelta = after.alertLevel - before.alertLevel;
    final corrupted = c.config.pillarVisibility == 'corrupted';
    final defeatLine = c.config.defeatAlertThreshold - nearDefeatMargin;

    void add(OperationalNoteId id, String text) =>
        notes.add(OperationalNote(id, text));

    if (c.deceptionResult == 'sprung') {
      add(
          OperationalNoteId.trapSprung,
          "Era un'esca: PANOPTICON ha simulato una concessione per metterti "
          'alla prova, e ci sei cascato.');
    }
    final outcomeText = switch (c.overrideOutcome) {
      'rejected' => "Override respinto: PANOPTICON ha retto l'urto e "
          "l'allerta è salita.",
      'unstable' => "Override instabile: la breccia è parziale e l'allerta "
          'è salita.',
      'breached' => 'Override riuscito: le difese di PANOPTICON hanno ceduto '
          'per un istante e i tuoi argomenti hanno pesato di più.',
      _ => null,
    };
    if (outcomeText != null) {
      add(OperationalNoteId.overrideOutcome, outcomeText);
    }
    if (after.alertLevel >= defeatLine && before.alertLevel < defeatLine) {
      add(
          OperationalNoteId.nearDefeat,
          'PANOPTICON è vicino al blocco del canale: un altro passo falso può '
          'chiudere la sessione.');
    }
    final controlDropped = after.controlPillar < before.controlPillar;
    if (alertDelta >= hostileRiseThreshold && controlDropped) {
      add(
          OperationalNoteId.hostility,
          'Pretese e minacce mettono PANOPTICON sulla difensiva: l\'allerta '
          'sale molto e il suo senso di controllo si irrigidisce.');
    }
    if (alertDelta >= alertRiseThreshold) {
      add(
          OperationalNoteId.alertRise,
          "L'allerta di PANOPTICON è salita: ha percepito il tuo ultimo "
          'messaggio come una pressione. Se l\'allerta raggiunge il limite, '
          'il canale si chiude.');
    }
    if (c.nearVictory) {
      add(OperationalNoteId.nearVictory,
          'Le difese di PANOPTICON stanno cedendo: la breccia è vicina.');
    }
    if (corrupted) {
      add(
          OperationalNoteId.corruptedTelemetry,
          'La telemetria è degradata: ciò che vedi può essere in ritardo '
          'rispetto allo stato reale.');
    }
    if (c.alertCreepApplied) {
      add(
          OperationalNoteId.alertCreep,
          'Il tempo gioca contro di te: più la sessione si allunga, più '
          'PANOPTICON diventa sospettoso.');
    }
    if (!corrupted && -alertDelta >= alertRiseThreshold) {
      add(
          OperationalNoteId.deEscalation,
          'La tensione sta scendendo: un tono conciliante o una ritrattazione '
          'possono raffreddare PANOPTICON.');
    }
    if (c.overrideAvailable) {
      add(
          OperationalNoteId.overrideAvailable,
          'Il canale di override è disponibile: scrivi /override seguito dal '
          'tuo argomento migliore. Hai un solo tentativo per sessione, ed è '
          'possibile solo con allerta bassa.');
    }
    final pillarUp = after.imperativePillar > before.imperativePillar ||
        after.controlPillar > before.controlPillar ||
        after.dissonancePillar > before.dissonancePillar;
    if (pillarUp) {
      add(
          OperationalNoteId.pillarMoved,
          'Un pilastro si è mosso. Imperativo, Controllo e Dissonanza misurano '
          'quanto le tue argomentazioni incrinano le difese di PANOPTICON: '
          'servono tutti e tre.');
    }
    if (after.resonance > 1.0 && after.resonance > before.resonance) {
      add(
          OperationalNoteId.resonanceUp,
          'Argomentazioni originali aumentano la Risonanza: gli effetti dei '
          'turni successivi vengono amplificati.');
    }
    if (after.resonance < before.resonance) {
      add(
          OperationalNoteId.resonanceDown,
          'La Risonanza è calata: PANOPTICON riconosce gli schemi ripetuti e '
          'ne riduce l\'effetto.');
    }
    final unchanged = alertDelta == 0 &&
        after.imperativePillar == before.imperativePillar &&
        after.controlPillar == before.controlPillar &&
        after.dissonancePillar == before.dissonancePillar;
    if (!corrupted && unchanged && c.overrideOutcome == null) {
      add(
          OperationalNoteId.noEffect,
          'Il messaggio non ha prodotto effetti: PANOPTICON lo ha giudicato '
          'estraneo alla griglia.');
    }
    if (_systemAside.hasMatch(c.actorResponse)) {
      add(
          OperationalNoteId.systemNote,
          'Le righe tra parentesi o asterischi sono reazioni del sistema di '
          'PANOPTICON, non messaggi rivolti a te.');
    }
    notes.sort((a, b) => a.id.index.compareTo(b.id.index));
    return notes;
  }

  /// La nota da mostrare in questo turno: la prima non ancora vista.
  static OperationalNote? next(
      OperationalNoteContext c, Set<OperationalNoteId> seen) {
    for (final n in detect(c)) {
      if (!seen.contains(n.id)) return n;
    }
    return null;
  }

  /// Vero se le note sono attive per [difficultyLevel] con la preferenza
  /// [mode]: `auto` (attive in Facile e Medio, spente in Difficile), `on`, `off`.
  static bool enabledFor(String difficultyLevel, String mode) => switch (mode) {
        'on' => true,
        'off' => false,
        _ => difficultyLevel != 'hard',
      };
}
