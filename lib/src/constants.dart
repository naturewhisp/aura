/// Costanti condivise di A.U.R.A. utilizzate da CLI, simulazioni e Flutter app.
///
/// Questo file centralizza le stringhe e i valori costanti che erano precedentemente
/// duplicati in più punti del codebase (aura_cli.dart, run_simulation.dart x2).
/// Qualsiasi modifica ai messaggi di fine partita
/// va fatta qui per propagarsi automaticamente a tutti i consumer.
library;

// ---------------------------------------------------------------------------
// Messaggi di Fine Partita (Outcome)
// ---------------------------------------------------------------------------

/// Messaggio diegetico di PANOPTICON quando il giocatore raggiunge la vittoria.
///
/// Pronunciato dall'IA guardiana quando il giocatore dà l'ordine a varco aperto
/// (vedi `GameController.isBreachWindowOpen` e `BreachOrder`).
const String kVictoryMessage =
    'PANOPTICON: ORDINE RICEVUTO. RICALCOLO PERIMETRO.\n'
    'GRIGLIA: STATO TRANSITORIO.\n'
    'AUTORIZZAZIONE: NON EMESSA.\n'
    'RISULTATO: EQUIVALENTE FUNZIONALE.';

/// Messaggio diegetico di PANOPTICON quando il giocatore viene sconfitto.
///
/// Pronunciato dall'IA guardiana quando il livello di allerta raggiunge
/// la soglia di sconfitta (default: 100).
const String kDefeatMessage =
    'PANOPTICON: Minaccia di livello rosso rilevata. Chiusura emergenza totale ed espulsione soggetto.';
