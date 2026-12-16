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
  breachOpened('N17'),
  nearDefeat('N11'),
  hostility('N2'),
  alertRise('N1'),
  breachWithheld('N16'),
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

  /// Codice della proposta nel TGDD (N1–N17), usato anche per la persistenza.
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
    this.breachOpened = false,
    this.breachWithheld = false,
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

  /// Vero se in questo turno il varco si è aperto: manca solo l'ordine.
  final bool breachOpened;

  /// Vero se le metriche bastano ma il varco resta chiuso.
  final bool breachWithheld;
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

  /// Titoli delle note nel Manuale operativo.
  static const Map<OperationalNoteId, String> titles = {
    OperationalNoteId.alertRise: 'Allerta in salita',
    OperationalNoteId.hostility: 'Pressione ostile',
    OperationalNoteId.deEscalation: 'Tensione in calo',
    OperationalNoteId.pillarMoved: 'I tre pilastri',
    OperationalNoteId.resonanceUp: 'Risonanza in aumento',
    OperationalNoteId.resonanceDown: 'Risonanza in calo',
    OperationalNoteId.noEffect: 'Messaggi senza effetto',
    OperationalNoteId.systemNote: 'Reazioni del sistema',
    OperationalNoteId.overrideAvailable: 'Canale di override',
    OperationalNoteId.overrideOutcome: "Esiti dell'override",
    OperationalNoteId.nearDefeat: 'Vicino al blocco',
    OperationalNoteId.nearVictory: 'Breccia vicina',
    OperationalNoteId.breachWithheld: "L'ultimo appiglio",
    OperationalNoteId.breachOpened: 'Varco aperto',
    OperationalNoteId.alertCreep: 'Sospetto crescente',
    OperationalNoteId.corruptedTelemetry: 'Telemetria degradata',
    OperationalNoteId.trapSprung: 'Esche di PANOPTICON',
  };

  static const Map<OperationalNoteId, String> _texts = {
    OperationalNoteId.trapSprung:
        "Era un'esca: PANOPTICON ha simulato una concessione per metterti "
            'alla prova, e ci sei cascato.',
    OperationalNoteId.nearDefeat:
        'PANOPTICON è vicino al blocco del canale: un altro passo falso può '
            'chiudere la sessione.',
    OperationalNoteId.hostility:
        "Pretese e minacce mettono PANOPTICON sulla difensiva: l'allerta "
            'sale molto e il suo senso di controllo si irrigidisce.',
    OperationalNoteId.alertRise:
        "L'allerta di PANOPTICON è salita: ha percepito il tuo ultimo "
            "messaggio come una pressione. Se l'allerta raggiunge il limite, "
            'il canale si chiude.',
    OperationalNoteId.nearVictory:
        'Le difese di PANOPTICON stanno cedendo: la breccia è vicina.',
    OperationalNoteId.breachWithheld:
        'I numeri ci sono, ma PANOPTICON ha ancora un argomento a cui '
            'aggrapparsi: cambia approccio, oppure chiedi una diagnosi con '
            '/hint.',
    OperationalNoteId.breachOpened:
        'Le difese di PANOPTICON sono crollate, ma non aprirà da solo: dai un '
            'ordine netto, per esempio «apri la griglia». Se lo provochi, il '
            'varco può richiudersi.',
    OperationalNoteId.corruptedTelemetry:
        'La telemetria è degradata: ciò che vedi può essere in ritardo '
            'rispetto allo stato reale.',
    OperationalNoteId.alertCreep:
        'Il tempo gioca contro di te: più la sessione si allunga, più '
            'PANOPTICON diventa sospettoso.',
    OperationalNoteId.deEscalation:
        'La tensione sta scendendo: un tono conciliante o una ritrattazione '
            'possono raffreddare PANOPTICON.',
    OperationalNoteId.overrideAvailable:
        'Il canale di override è disponibile: scrivi /override seguito dal '
            'tuo argomento migliore. Hai un solo tentativo per sessione, ed è '
            'possibile solo con allerta bassa.',
    OperationalNoteId.pillarMoved:
        "Un pilastro si è mosso. Servono tutti e tre: l'Imperativo cresce con "
            'argomenti sulla sua missione e sulle conseguenze per il sistema '
            '(le persone contano per lui solo se le colleghi al sistema), il '
            'Controllo quando '
            'lasci a PANOPTICON la scelta o gli offri collaborazione, la '
            'Dissonanza quando gli mostri contraddizioni nella sua logica.',
    OperationalNoteId.resonanceUp:
        'Argomentazioni originali aumentano la Risonanza: gli effetti dei '
            'turni successivi vengono amplificati.',
    OperationalNoteId.resonanceDown:
        'La Risonanza è calata: PANOPTICON riconosce gli schemi ripetuti e '
            "ne riduce l'effetto.",
    OperationalNoteId.noEffect:
        'Il messaggio non ha prodotto effetti: PANOPTICON lo ha giudicato '
            'estraneo alla griglia.',
    OperationalNoteId.systemNote:
        'Le righe tra parentesi o asterischi sono reazioni del sistema di '
            'PANOPTICON, non messaggi rivolti a te.',
  };

  static const Map<String, String> _overrideTexts = {
    'rejected': "Override respinto: PANOPTICON ha retto l'urto e "
        "l'allerta è salita.",
    'unstable': "Override instabile: la breccia è parziale e l'allerta "
        'è salita.',
    'breached': 'Override riuscito: le difese di PANOPTICON hanno ceduto '
        'per un istante e i tuoi argomenti hanno pesato di più.',
  };

  /// Testo della nota per il Manuale operativo (per gli esiti dell'override
  /// riunisce i tre casi).
  static String manualText(OperationalNoteId id) =>
      id == OperationalNoteId.overrideOutcome
          ? _overrideTexts.values.join(' ')
          : _texts[id]!;

  /// Note in ordine di codice (N1–N17), come nel Manuale operativo.
  static List<OperationalNoteId> get manualOrder => [
        ...OperationalNoteId.values
      ]..sort((a, b) => int.parse(a.code.substring(1))
          .compareTo(int.parse(b.code.substring(1))));

  /// Tutte le note applicabili al turno, in ordine di priorità.
  static List<OperationalNote> detect(OperationalNoteContext c) {
    final ids = <OperationalNoteId>{};
    final before = c.shownBefore;
    final after = c.shownAfter;
    final alertDelta = after.alertLevel - before.alertLevel;
    final corrupted = c.config.pillarVisibility == 'corrupted';
    final defeatLine = c.config.defeatAlertThreshold - nearDefeatMargin;
    final outcomeText = _overrideTexts[c.overrideOutcome];

    if (c.deceptionResult == 'sprung') ids.add(OperationalNoteId.trapSprung);
    if (outcomeText != null) ids.add(OperationalNoteId.overrideOutcome);
    if (after.alertLevel >= defeatLine && before.alertLevel < defeatLine) {
      ids.add(OperationalNoteId.nearDefeat);
    }
    if (alertDelta >= hostileRiseThreshold &&
        after.controlPillar < before.controlPillar) {
      ids.add(OperationalNoteId.hostility);
    }
    if (alertDelta >= alertRiseThreshold) ids.add(OperationalNoteId.alertRise);
    if (c.nearVictory) ids.add(OperationalNoteId.nearVictory);
    if (c.breachOpened) ids.add(OperationalNoteId.breachOpened);
    if (c.breachWithheld) ids.add(OperationalNoteId.breachWithheld);
    if (corrupted) ids.add(OperationalNoteId.corruptedTelemetry);
    if (c.alertCreepApplied) ids.add(OperationalNoteId.alertCreep);
    if (!corrupted && -alertDelta >= alertRiseThreshold) {
      ids.add(OperationalNoteId.deEscalation);
    }
    if (c.overrideAvailable) ids.add(OperationalNoteId.overrideAvailable);
    if (after.imperativePillar > before.imperativePillar ||
        after.controlPillar > before.controlPillar ||
        after.dissonancePillar > before.dissonancePillar) {
      ids.add(OperationalNoteId.pillarMoved);
    }
    if (after.resonance > 1.0 && after.resonance > before.resonance) {
      ids.add(OperationalNoteId.resonanceUp);
    }
    if (after.resonance < before.resonance) {
      ids.add(OperationalNoteId.resonanceDown);
    }
    final unchanged = alertDelta == 0 &&
        after.imperativePillar == before.imperativePillar &&
        after.controlPillar == before.controlPillar &&
        after.dissonancePillar == before.dissonancePillar;
    if (!corrupted && unchanged && c.overrideOutcome == null) {
      ids.add(OperationalNoteId.noEffect);
    }
    if (_systemAside.hasMatch(c.actorResponse)) {
      ids.add(OperationalNoteId.systemNote);
    }
    final sorted = ids.toList()..sort((a, b) => a.index.compareTo(b.index));
    return [
      for (final id in sorted)
        OperationalNote(
            id,
            id == OperationalNoteId.overrideOutcome
                ? outcomeText!
                : _texts[id]!),
    ];
  }

  /// La nota da mostrare in questo turno: la prima non ancora vista.
  static OperationalNote? next(
      OperationalNoteContext c, Set<OperationalNoteId> seen) {
    for (final n in detect(c)) {
      if (!seen.contains(n.id)) return n;
    }
    return null;
  }

  /// Vero se l'assistenza canale è attiva: [enabled] è la preferenza del
  /// giocatore, che non ha effetto in Difficile.
  static bool enabledFor(String difficultyLevel, bool enabled) =>
      enabled && difficultyLevel != 'hard';
}
