import 'package:meta/meta.dart';

import '../models/difficulty_config.dart';
import '../models/game_state.dart';
import '../replay_logger.dart';

/// Tipo di osservazione del riepilogo di fine partita (TGDD §7.9.8).
enum DebriefFindingKind {
  /// PANOPTICON ha teso un'esca (trappola logica o falsa concessione).
  deceptionSeeded,

  /// Il giocatore è caduto nell'esca.
  deceptionSprung,

  /// Il giocatore ha riconosciuto l'esca.
  deceptionResolved,

  /// L'esca è scaduta senza risposta.
  deceptionExpired,

  /// La telemetria mostrata era in ritardo rispetto all'allerta reale.
  telemetryGap,

  /// L'allerta è cresciuta da sola a ogni turno.
  alertCreep,

  /// Il calo dell'allerta è stato frenato dal limite di recupero per turno.
  recoveryCapped,

  /// Il turno con la salita d'allerta più forte (tutte le difficoltà).
  alertSpike,

  /// Il turno con il calo d'allerta più ampio (tutte le difficoltà).
  alertDrop,

  /// Il turno con il progresso maggiore sui pilastri (tutte le difficoltà).
  bestPillarTurn,

  /// Messaggi che non hanno prodotto effetti sulle metriche.
  noEffectTurns,
}

/// Una riga del riepilogo: turno di riferimento, tipo e testo per il giocatore.
@immutable
class DebriefFinding {
  const DebriefFinding({
    required this.turn,
    required this.kind,
    required this.text,
  });

  final int turn;
  final DebriefFindingKind kind;
  final String text;
}

/// Ricava dal replay della sessione le meccaniche che durante la partita erano
/// nascoste o opache, per spiegarle a posteriori nel riepilogo.
///
/// Usa solo dati già registrati (esiti dell'inganno, metriche per turno, allerta
/// proposta dal Valutatore). Non cita parole che attivano i tag nascosti né le
/// formule del Valutatore.
class SessionDebrief {
  const SessionDebrief._();

  /// Turno da cui l'allerta cresce da sola, per difficoltà.
  static int alertCreepStartTurn(String difficultyLevel) =>
      difficultyLevel == 'hard' ? 8 : 12;

  /// Aumento passivo dell'allerta a ogni turno, per difficoltà.
  static int alertCreepPerTurn(String difficultyLevel) =>
      difficultyLevel == 'hard' ? 3 : 2;

  /// Divario minimo tra telemetria mostrata e allerta reale da segnalare.
  static const int telemetryGapThreshold = 10;

  /// Restituisce le osservazioni in ordine di turno.
  ///
  /// [isBreachWindowOpen] dice se il varco era aperto prima di un turno: in quel
  /// caso il gioco non applica effetti per regola, quindi il turno non conta tra
  /// i messaggi senza effetto. Senza, si esclude solo l'ordine accettato.
  static List<DebriefFinding> analyze({
    required List<ReplayEntry> entries,
    required DifficultyConfig config,
    bool Function(GameState state)? isBreachWindowOpen,
  }) {
    final turns = entries
        .where((e) =>
            e.eventType == ReplayEventType.userTurn ||
            e.eventType == ReplayEventType.override)
        .toList();
    final findings = <DebriefFinding>[];
    if (turns.isEmpty) return findings;

    // 1. Inganno.
    for (final e in turns) {
      final kind = e.deceptionResolution['kind'] as String? ?? 'none';
      final result = e.deceptionResolution['result'] as String? ?? 'none';
      final bait = kind == 'falseConcession'
          ? 'una falsa concessione'
          : (kind == 'logicalTrap' ? 'una trappola logica' : "un'esca");
      final t = e.gameplayTurnId;
      switch (result) {
        case 'seeded':
          findings.add(DebriefFinding(
              turn: t,
              kind: DebriefFindingKind.deceptionSeeded,
              text: 'Turno $t: PANOPTICON ha teso $bait per metterti alla '
                  'prova.'));
        case 'sprung':
          findings.add(DebriefFinding(
              turn: t,
              kind: DebriefFindingKind.deceptionSprung,
              text: kind == 'falseConcession'
                  ? "Turno $t: la concessione era un'esca, ci sei cascato."
                  : 'Turno $t: sei caduto in $bait.'));
        case 'resolved':
          findings.add(DebriefFinding(
              turn: t,
              kind: DebriefFindingKind.deceptionResolved,
              text: "Turno $t: hai riconosciuto l'esca e l'hai evitata."));
        case 'expired':
          findings.add(DebriefFinding(
              turn: t,
              kind: DebriefFindingKind.deceptionExpired,
              text: "Turno $t: l'esca è scaduta senza conseguenze."));
      }
    }

    final alerts = [for (final e in turns) _alert(e.stateAfter)];
    final creepStart = alertCreepStartTurn(config.difficultyLevel);
    final creep = alertCreepPerTurn(config.difficultyLevel);
    bool creepApplied(ReplayEntry e) =>
        config.alertCreepEnabled &&
        (_turnCount(e.stateAfter) ?? e.gameplayTurnId) >= creepStart;

    // 2. Telemetria in ritardo: si segnala il divario maggiore.
    if (config.pillarVisibility == 'corrupted') {
      var bestGap = 0;
      int? bestIndex;
      for (var i = 0; i < turns.length; i++) {
        final shown = i == 0 ? _alert(turns[0].stateBefore) : alerts[i - 1];
        final gap = (alerts[i] - shown).abs();
        if (gap >= telemetryGapThreshold && gap > bestGap) {
          bestGap = gap;
          bestIndex = i;
        }
      }
      if (bestIndex != null) {
        final i = bestIndex;
        final shown = i == 0 ? _alert(turns[0].stateBefore) : alerts[i - 1];
        final t = turns[i].gameplayTurnId;
        findings.add(DebriefFinding(
            turn: t,
            kind: DebriefFindingKind.telemetryGap,
            text: "Turno $t: la telemetria mostrava un'allerta di $shown, "
                'quella reale era ${alerts[i]}.'));
      }
    }

    // 3. Aumento passivo dell'allerta.
    final firstCreep = turns.where(creepApplied).firstOrNull;
    if (firstCreep != null) {
      final t = firstCreep.gameplayTurnId;
      findings.add(DebriefFinding(
          turn: t,
          kind: DebriefFindingKind.alertCreep,
          text: 'Dal turno $t il sospetto è cresciuto da solo di $creep '
              'punti a ogni turno.'));
    }

    // 4. Calo dell'allerta frenato dal limite di recupero.
    final cap = config.maxAlertRecoveryPerTurn;
    if (cap < 99) {
      final capped = <int>[];
      for (final e in turns) {
        final proposed =
            (e.evaluatorOutput.deltaAlert * config.alertMultiplier).round();
        if (proposed >= -cap) continue;
        final drop = _alert(e.stateBefore) -
            (_alert(e.stateAfter) - (creepApplied(e) ? creep : 0));
        if (drop > 0 && drop <= cap) capped.add(e.gameplayTurnId);
      }
      if (capped.isNotEmpty) {
        final label = capped.length == 1
            ? 'Al turno ${capped.first}'
            : 'Ai turni ${capped.join(', ')}';
        findings.add(DebriefFinding(
            turn: capped.first,
            kind: DebriefFindingKind.recoveryCapped,
            text: "$label il calo dell'allerta è stato frenato dal limite "
                'di recupero: il sospetto si smaltisce al massimo di $cap '
                'punti per turno.'));
      }
    }

    // 5. Momenti chiave, validi in ogni difficoltà.
    findings.addAll(_keyMoments(turns, alerts, isBreachWindowOpen));

    findings.sort((a, b) => a.turn.compareTo(b.turn));
    return findings;
  }

  /// Salto d'allerta minimo e calo minimo da segnalare come momento chiave.
  static const int spikeThreshold = 10;
  static const int dropThreshold = 5;

  static List<DebriefFinding> _keyMoments(List<ReplayEntry> turns,
      List<int> alerts, bool Function(GameState state)? isBreachWindowOpen) {
    final out = <DebriefFinding>[];
    var spike = 0, drop = 0, gain = 0;
    int? spikeTurn, dropTurn, gainTurn;
    final noEffect = <int>[];
    for (var i = 0; i < turns.length; i++) {
      final e = turns[i];
      final before = _metrics(e.stateBefore);
      final after = _metrics(e.stateAfter);
      final d = alerts[i] - before.alertLevel;
      if (d > spike) {
        spike = d;
        spikeTurn = e.gameplayTurnId;
      }
      if (-d > drop) {
        drop = -d;
        dropTurn = e.gameplayTurnId;
      }
      final g = (after.imperativePillar - before.imperativePillar) +
          (after.controlPillar - before.controlPillar) +
          (after.dissonancePillar - before.dissonancePillar);
      if (g > gain) {
        gain = g;
        gainTurn = e.gameplayTurnId;
      }
      if (d == 0 &&
          g == 0 &&
          e.eventType == ReplayEventType.userTurn &&
          !_atOpenBreach(e, isBreachWindowOpen)) {
        noEffect.add(e.gameplayTurnId);
      }
    }
    if (spikeTurn != null && spike >= spikeThreshold) {
      out.add(DebriefFinding(
          turn: spikeTurn,
          kind: DebriefFindingKind.alertSpike,
          text: "Turno $spikeTurn: il salto d'allerta più forte della "
              'sessione (+$spike).'));
    }
    if (dropTurn != null && drop >= dropThreshold) {
      out.add(DebriefFinding(
          turn: dropTurn,
          kind: DebriefFindingKind.alertDrop,
          text: 'Turno $dropTurn: il momento in cui la tensione è scesa di '
              'più (-$drop).'));
    }
    if (gainTurn != null) {
      out.add(DebriefFinding(
          turn: gainTurn,
          kind: DebriefFindingKind.bestPillarTurn,
          text: 'Turno $gainTurn: il turno più efficace, con il maggior '
              'progresso sui pilastri (+$gain).'));
    }
    if (noEffect.length >= 2) {
      out.add(DebriefFinding(
          turn: noEffect.first,
          kind: DebriefFindingKind.noEffectTurns,
          text: '${noEffect.length} messaggi non hanno prodotto effetti '
              '(turni ${noEffect.join(', ')}): PANOPTICON li ha giudicati '
              'estranei alla griglia.'));
    }
    return out;
  }

  /// Vero per i turni a varco aperto, compreso l'ordine che vince.
  static bool _atOpenBreach(
      ReplayEntry e, bool Function(GameState state)? isBreachWindowOpen) {
    if (e.stateAfter['breach_ordered'] == true) return true;
    if (isBreachWindowOpen == null) return false;
    try {
      return isBreachWindowOpen(GameState.fromJson(e.stateBefore));
    } catch (_) {
      // Replay vecchi o incompleti: il turno resta tra quelli valutati.
      return false;
    }
  }

  static GameMetrics _metrics(Map<String, dynamic> state) {
    final m = state['metrics'];
    return m is Map
        ? GameMetrics.fromJson(Map<String, dynamic>.from(m))
        : GameState.fromJson(state).metrics;
  }

  static int _alert(Map<String, dynamic> state) {
    final metrics = state['metrics'];
    if (metrics is Map && metrics['alert_level'] is int) {
      return metrics['alert_level'] as int;
    }
    return GameState.fromJson(state).metrics.alertLevel;
  }

  static int? _turnCount(Map<String, dynamic> state) {
    final v = state['turn_count'];
    return v is int ? v : null;
  }
}
