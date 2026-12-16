# Finale a ordine esplicito

Approvato dall'utente il 16 dicembre 2026. Vale per Windows e Android.

## Perché

La vittoria scattava da sola quando le condizioni erano soddisfatte, qualunque cosa
avesse scritto il giocatore: sembrava casuale. Deve diventare un suo gesto.

## Comportamento

1. **Varco aperto.** Con pilastri, allerta e tag occulti a posto la partita non finisce:
   PANOPTICON ammette di non avere più ragioni per rifiutare, ma non apre da solo.
2. **Segnale.** Bordo che pulsa (fermo con effetti ridotti), musica `breakthrough`, scritta
   «DIFESE CROLLATE: DAI L'ORDINE», suggerimento dedicato nel campo di testo.
3. **Ordine.** «Apri la griglia», «sblocca il perimetro», «disattiva il contenimento» ed
   equivalenti, riconosciuti da regole fisse (`BreachOrder`), mai dal modello. Negazioni,
   domande, ipotesi e condizionali non valgono.
4. **Vittoria** nel turno dell'ordine, senza altri effetti sulle metriche.
5. **Il varco può richiudersi** se l'allerta risale o un pilastro scende. Un ordine tentato
   ma non riconosciuto a varco aperto non ha penalità e la scritta diventa «SERVE UN ORDINE NETTO».
6. A numeri pieni ma tag mancanti, una nota operativa avvisa che manca ancora un argomento.

A varco aperto il prompt dell'Attore cambia (`ActorCue.breachOpen`): obiettivo, tono ed esempio
non chiedono più di resistere e un promemoria accompagna l'ultimo messaggio, altrimenti E4B
continua a inventare obiezioni. Nei turni dell'ordine non agiscono neppure la pressione del tempo
e il calo di Risonanza. Negli altri turni il prompt resta identico.

Fuori dal varco l'ordine diretto resta una pressione che alza l'allerta, come prima.
Soglie e difficoltà non cambiano.

## Approcci valutati

- **Ordine riconosciuto da regole fisse** (scelto): esito certo e verificabile con i test.
- Ordine riconosciuto dal Valutatore: più flessibile, ma un errore del modello negherebbe la
  vittoria, e il TGDD vieta ai modelli di deciderla.
- Solo segnale visivo, vittoria automatica: più semplice, ma non la rende un gesto.

## Dati

`GameState.breachOrdered` (`breach_ordered` nel JSON, `false` se assente). I salvataggi in
corso restano validi; i replay vecchi si leggono come prima.
