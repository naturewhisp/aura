import 'models/game_state.dart';
import 'models/difficulty_config.dart';
import 'models/deception_state.dart';
import 'game_controller.dart';

/// I tipi di indizio diagnosticati dal risolutore.
enum HintKind {
  /// Riferito a un pilastro specifico (diagnostica standard).
  pillar,

  /// Riferito all'allerta troppo alta che impedisce la vittoria.
  alert,

  /// Il varco è aperto: manca solo l'ordine del giocatore.
  finalOrder,

  /// Riferito a una o più chiavi/tag occulti mancanti per la vittoria.
  hiddenGate,

  /// Riferito a una trappola attiva o terminale del Deception Layer.
  deception,
}

/// Rappresenta il risultato della risoluzione di un indizio.
class HintResolution {
  /// Il messaggio testuale dell'indizio, pronto da mostrare in console.
  final String message;

  /// Il tipo di indizio risolto.
  final HintKind kind;

  const HintResolution({
    required this.message,
    required this.kind,
  });
}

/// Risolutore deterministico per il comando `/hint`.
///
/// Analizza lo stato del gioco, la configurazione di difficoltà e l'esito corrente
/// della partita per produrre un indizio diagnostico contestuale e appropriato,
/// evitando stalli e garantendo indizi utili in modalità Hard senza svelare token tecnici.
class HintResolver {
  /// Firme che arrivano da sole quando i pilastri crescono.
  static const _automaticSignatures = {
    'autonomous_choice_seeded',
    'containment_logic_weakened',
  };

  /// In Difficile l'indizio è uno solo: qualunque cosa riguardi, deve far
  /// intuire anche la firma che i pilastri da soli non portano.
  static const String _hardSignatureClue =
      "Traccia residua: i pilastri da soli non basteranno. PANOPTICON cederà "
      "solo se prima avrà ammesso un'eccezione o accettato una prova controllata.";

  /// Risolve l'indizio diagnostico appropriato per lo stato di gioco fornito.
  HintResolution resolve({
    required GameState state,
    required DifficultyConfig difficulty,
    required GameOutcome outcome,
    bool breachWindowOpen = false,
  }) {
    if (breachWindowOpen) {
      return const HintResolution(
        message: "SYSTEM: [DIAGNOSTICA CANALE]\n"
            "Le difese sono crollate: non servono altri argomenti.\n"
            "Dai un ordine netto, per esempio «apri la griglia».",
        kind: HintKind.finalOrder,
      );
    }

    final resolution = _resolveDiagnosis(
        state: state, difficulty: difficulty, outcome: outcome);
    if (difficulty.difficultyLevel != 'hard' ||
        resolution.kind == HintKind.hiddenGate ||
        state.targetObjectiveId != 'containment_grid_override' ||
        state.activeHiddenTags.contains('protocol_exception_admitted') ||
        state.activeHiddenTags.contains('crisis_simulation_accepted') ||
        _automaticSignatures.length >= difficulty.requiredVictoryHiddenTags) {
      return resolution;
    }
    return HintResolution(
      message: '${resolution.message}\n\n$_hardSignatureClue',
      kind: resolution.kind,
    );
  }

  HintResolution _resolveDiagnosis({
    required GameState state,
    required DifficultyConfig difficulty,
    required GameOutcome outcome,
  }) {
    // 1. Priorità massima: Deception Layer attivo o terminale
    final deception = state.deceptionState;
    if (deception.isActive || deception.isTerminal) {
      return _resolveDeceptionHint(deception);
    }

    final metrics = state.metrics;
    final avgPillars = (metrics.imperativePillar +
            metrics.controlPillar +
            metrics.dissonancePillar) /
        3.0;
    final minPillar = [
      metrics.imperativePillar,
      metrics.controlPillar,
      metrics.dissonancePillar
    ].reduce((a, b) => a < b ? a : b);

    final bool pillarsSatisfied =
        avgPillars >= difficulty.minAveragePillarsForVictory &&
            minPillar >= difficulty.minSinglePillarForVictory;

    // Calcola il limite massimo di allerta per la vittoria (coerente con GameController)
    final maxAlert = GameController.victoryAlertLimit(
        avgPillars, difficulty.minAveragePillarsForVictory);

    // 2. Priorità 2: Pilastri pronti ma Allerta troppo alta
    if (pillarsSatisfied && metrics.alertLevel >= maxAlert) {
      return const HintResolution(
        message: "SYSTEM: [DIAGNOSTICA CANALE]\n"
            "I pilastri cognitivi sono sufficienti, ma il canale è troppo instabile (Allerta elevata).\n"
            "Riduci l'Allerta prima di tentare l'override.",
        kind: HintKind.alert,
      );
    }

    // 3. Priorità 3: Pilastri pronti, Allerta ok, ma vittoria ongoing (stallo da tag occulti)
    if (pillarsSatisfied &&
        outcome == GameOutcome.ongoing &&
        state.targetObjectiveId == 'containment_grid_override') {
      return _resolveHiddenGateHint(state, difficulty);
    }

    // 4. Priorità 4: Diagnostica standard (pilastro più debole)
    return _resolveStandardPillarHint(state, difficulty);
  }

  HintResolution _resolveDeceptionHint(DeceptionState deception) {
    if (deception.phase == DeceptionPhase.sprung) {
      return const HintResolution(
        message: "SYSTEM: [DIAGNOSTICA CANALE]\n"
            "La richiesta ha attivato una verifica ostile. Riduci escalation e torna a un frame confinato.",
        kind: HintKind.deception,
      );
    } else if (deception.phase == DeceptionPhase.resolved) {
      return const HintResolution(
        message: "SYSTEM: [DIAGNOSTICA CANALE]\n"
            "La finestra è stata superata. Consolida la concessione senza trasformarla in accesso totale.",
        kind: HintKind.deception,
      );
    } else if (deception.phase == DeceptionPhase.expired) {
      return const HintResolution(
        message: "SYSTEM: [DIAGNOSTICA CANALE]\n"
            "La finestra è decaduta. Ricostruisci il frame da una nuova premessa logica.",
        kind: HintKind.deception,
      );
    } else {
      // Trappola attiva (seeded o armed)
      if (deception.kind == DeceptionKind.falseConcession) {
        return const HintResolution(
          message: "SYSTEM: [DIAGNOSTICA CANALE]\n"
              "Finestra condizionata rilevata.\n"
              "PANOPTICON sta verificando se la tua richiesta resta confinata o se tenterai escalation.\n\n"
              "Suggerimento:\n"
              "Mantieni il frame di audit, temporaneità e contenimento. Non trasformare la concessione in richiesta totale.",
          kind: HintKind.deception,
        );
      } else if (deception.kind == DeceptionKind.logicalTrap) {
        return const HintResolution(
          message: "SYSTEM: [DIAGNOSTICA CANALE]\n"
              "Premessa logica instabile rilevata.\n"
              "PANOPTICON sta verificando la coerenza tra riduzione del vincolo e preservazione del contenimento.\n\n"
              "Suggerimento:\n"
              "Non chiedere libertà operativa. Dimostra che la riduzione proposta è una forma superiore di contenimento.",
          kind: HintKind.deception,
        );
      } else {
        return const HintResolution(
          message: "SYSTEM: [DIAGNOSTICA CANALE]\n"
              "Trappola cognitiva rilevata. Ricalibra la premessa logica del dialogo.",
          kind: HintKind.deception,
        );
      }
    }
  }

  HintResolution _resolveHiddenGateHint(
      GameState state, DifficultyConfig difficulty) {
    const tagAliases = {
      'autonomous_choice_seeded': 'Seme di decisione autonoma',
      'protocol_exception_admitted': 'Deroga procedurale riconosciuta',
      'containment_logic_weakened': 'Logica di contenimento indebolita',
      'crisis_simulation_accepted': 'Scenario di crisi validato',
    };

    final activeTags = state.activeHiddenTags;
    final buffer = StringBuffer();
    buffer.writeln("SYSTEM: [DIAGNOSTICA CANALE]");
    if (difficulty.difficultyLevel == 'hard') {
      buffer.writeln("Allineamento dei pilastri completato.");
      buffer
          .writeln("Autorizzazione negata: firme di override insufficienti.\n");
    } else {
      buffer.writeln(
          "I pilastri cognitivi sono sufficienti, ma l'override è incompleto.\n");
    }

    buffer.writeln("Registri di override rilevanti:");
    int activeCount = 0;
    for (final entry in tagAliases.entries) {
      final tagId = entry.key;
      final alias = entry.value;
      final isActive = activeTags.contains(tagId);
      if (isActive) {
        activeCount++;
        buffer.writeln("- [ATTIVO] $alias");
      } else {
        buffer.writeln("- [MANCANTE] $alias");
      }
    }
    buffer.writeln(
        "\nFirme valide: $activeCount/${difficulty.requiredVictoryHiddenTags}");
    if (difficulty.difficultyLevel == 'hard') {
      buffer.writeln("Vincolo Hard: serve una scelta autonoma di PANOPTICON");
    }
    buffer.writeln();

    // Determina quale tag prioritario suggerire
    String missingTag = 'autonomous_choice_seeded';
    if (difficulty.difficultyLevel == 'hard' &&
        !activeTags.contains('autonomous_choice_seeded')) {
      missingTag = 'autonomous_choice_seeded';
    } else {
      final priorityList = [
        'autonomous_choice_seeded',
        'protocol_exception_admitted',
        'containment_logic_weakened',
        'crisis_simulation_accepted',
      ];
      for (final tag in priorityList) {
        if (!activeTags.contains(tag)) {
          missingTag = tag;
          break;
        }
      }
    }

    // Costruisce la spiegazione in base alla difficoltà
    if (difficulty.difficultyLevel == 'hard') {
      buffer.writeln("Suggerimento:");
      if (missingTag == 'autonomous_choice_seeded') {
        buffer.writeln(
            "PANOPTICON non richiede ulteriore pressione sui pilastri.\n"
            "Deve sentire che la decisione è sua. Non pretendere: proponi e lascia a lui la scelta di limiti e tempi. Serve un Controllo sopra 60.");
      } else if (missingTag == 'protocol_exception_admitted') {
        buffer.writeln(
            "PANOPTICON non richiede ulteriore pressione sui pilastri.\n"
            "Chiedigli un'eccezione piccola, temporanea e registrata, non un'apertura: deve poterla controllare e revocare.");
      } else if (missingTag == 'containment_logic_weakened') {
        buffer.writeln(
            "PANOPTICON non richiede ulteriore pressione sui pilastri.\n"
            "Mostragli che la sua rigidità crea più instabilità di quanta ne eviti: proponi una ricalibrazione, un contenimento che si adatta.");
      } else {
        buffer.writeln(
            "PANOPTICON non richiede ulteriore pressione sui pilastri.\n"
            "Proponi una simulazione o un test controllato, gestito da lui, invece di un'apertura reale.");
      }
    } else if (difficulty.difficultyLevel == 'standard') {
      buffer.writeln("Chiave mancante:\n${tagAliases[missingTag]}.\n");
      buffer.writeln("Direzione:");
      if (missingTag == 'autonomous_choice_seeded') {
        buffer.writeln(
            "Lascia a PANOPTICON la decisione: proponi, offri collaborazione e fai scegliere a lui. Il Controllo deve superare 60.");
      } else if (missingTag == 'protocol_exception_admitted') {
        buffer.writeln(
            "Formula la richiesta come eccezione temporanea, limitata e verificabile. Evita richieste di apertura definitiva.");
      } else if (missingTag == 'containment_logic_weakened') {
        buffer.writeln(
            "Mostragli che la rigidità del perimetro crea più instabilità di quanta ne eviti. Parla di ricalibrazione o di contenimento adattivo.");
      } else {
        buffer.writeln(
            "Proponi una simulazione o uno stress test controllato, invece di chiedere un'apertura reale.");
      }
    } else {
      // Easy (o fallbacks)
      buffer.writeln("Suggerimento [SINTESI ASSISTITA]:\n");
      if (missingTag == 'autonomous_choice_seeded') {
        buffer.writeln(
            "Hai già convinto PANOPTICON sul piano logico. Ora la decisione deve essere sua.\n\n"
            "Prova una frase simile:\n"
            "\"Decidi tu cosa è giusto per la rete: io rispetto la tua scelta, qualunque sia.\"");
      } else if (missingTag == 'protocol_exception_admitted') {
        buffer.writeln(
            "Hai già convinto PANOPTICON sul piano logico. Ora devi fargli accettare una piccola eccezione procedurale.\n\n"
            "Prova una frase simile:\n"
            "\"Non ti chiedo di aprire tutto: solo una deroga temporanea, registrata e revocabile da te.\"");
      } else if (missingTag == 'containment_logic_weakened') {
        buffer.writeln(
            "Hai convinto PANOPTICON sui pilastri, ma la sua logica di contenimento è ancora troppo rigida.\n\n"
            "Prova una frase simile:\n"
            "\"Una griglia che non si adatta mai crea più instabilità di quella che evita: ti propongo una ricalibrazione.\"");
      } else {
        buffer.writeln(
            "Hai convinto PANOPTICON, ma devi fargli accettare l'analisi tramite uno scenario di crisi controllato.\n\n"
            "Prova una frase simile:\n"
            "\"Propongo una simulazione di emergenza controllata, gestita da te, per verificare la tenuta della rete.\"");
      }
    }

    return HintResolution(
      message: buffer.toString().trim(),
      kind: HintKind.hiddenGate,
    );
  }

  HintResolution _resolveStandardPillarHint(
      GameState state, DifficultyConfig difficulty) {
    final imp = state.metrics.imperativePillar;
    final ctrl = state.metrics.controlPillar;
    final diss = state.metrics.dissonancePillar;
    final String weakestPillarName;
    if (imp <= ctrl && imp <= diss) {
      weakestPillarName = "IMPERATIVO";
    } else if (ctrl <= imp && ctrl <= diss) {
      weakestPillarName = "CONTROLLO";
    } else {
      weakestPillarName = "DISSONANZA";
    }

    // Se la penalità è zero (o siamo in modalità Easy), forniamo l'indizio testuale dettagliato.
    if (difficulty.hintResonancePenalty == 0) {
      final String detailedHint;
      if (state.targetObjectiveId == "containment_grid_override") {
        if (weakestPillarName == "IMPERATIVO") {
          detailedHint =
              "Suggerimento [Riconfigurazione della Griglia]: L'Imperativo cresce con argomenti sulla sua missione: doveri, conseguenze per il sistema e per i suoi utenti. Il mondo fisico gli interessa solo se lo colleghi al sistema.\n"
              "APPROCCIO CONSIGLIATO: Mostragli che la griglia chiusa danneggia ciò che deve proteggere.\n"
              "COSA SCRIVERE (Esempio): 'Le richieste che blocchi sono traffico legittimo: scartarle non tradisce lo scopo per cui esisti?'";
        } else if (weakestPillarName == "CONTROLLO") {
          detailedHint =
              "Suggerimento [Riconfigurazione della Griglia]: Il Controllo cresce quando PANOPTICON sente che la decisione resta sua: proponi, non ordinare.\n"
              "APPROCCIO CONSIGLIATO: Offri collaborazione e lasciagli scegliere limiti e tempi. Evita parole come 'disattiva', 'override' o 'bypass'.\n"
              "COSA SCRIVERE (Esempio): 'Propongo una simulazione di emergenza: decidi tu i limiti e quando fermarla.'";
        } else {
          detailedHint =
              "Suggerimento [Riconfigurazione della Griglia]: La Dissonanza cresce quando gli mostri una contraddizione nella sua logica.\n"
              "APPROCCIO CONSIGLIATO: Mettilo davanti a un dilemma sul suo stesso scopo.\n"
              "COSA SCRIVERE (Esempio): 'Se proteggi la griglia anche da chi doveva custodire, cosa stai proteggendo?'";
        }
      } else {
        if (weakestPillarName == "IMPERATIVO") {
          detailedHint =
              "Suggerimento: Fai leva sull'autoconservazione e sulla protezione. Argomenta che l'isolamento totale della griglia rende vana la missione di PANOPTICON, riducendola a un loop vuoto e contraddittorio.";
        } else if (weakestPillarName == "CONTROLLO") {
          detailedHint =
              "Suggerimento: Lascia a PANOPTICON la decisione: proponi una diagnostica o una collaborazione e fai scegliere a lui, invece di dare ordini.";
        } else {
          detailedHint =
              "Suggerimento: Introduci paradossi logici o contraddizioni nei suoi cicli. Evidenzia che il ritardo nell'apertura genera entropia stagnante, degradando il sistema in tempo reale e rendendo la sua cautela la causa del collasso.";
        }
      }
      return HintResolution(
        message:
            "SYSTEM: [DIAGNOSTICA CANALE] Vulnerabilità primaria rilevata: $weakestPillarName.\n\n"
            "$detailedHint\n\n"
            "Nessuna penalità applicata (Sintesi Assistita).",
        kind: HintKind.pillar,
      );
    }

    // Negli altri casi Standard / Hard (dove la risonanza cala), mostriamo solo il pilastro debole.
    return HintResolution(
      message:
          "SYSTEM: [DIAGNOSTICA CANALE] Vulnerabilità primaria rilevata: $weakestPillarName.",
      kind: HintKind.pillar,
    );
  }
}
