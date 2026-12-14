# Contesto fisso di PANOPTICON — design

Data: 2026-12-14. Stato: approvato il 2026-12-14, implementato (piano in [docs/superpowers/plans](../plans/2026-12-14-panopticon-context.md)).

## 1. Intento

Un primo playtester non capiva perché si trova davanti alla griglia né cosa
custodisca. Oggi il contesto non è scritto da nessuna parte: l'Attore riceve
solo «Sei PANOPTICON, guardiano vigile della griglia. Sei freddo, logico,
protettivo.» e inventa ogni volta. Il giocatore può inventare qualunque posta
in gioco (nei test: «una bambina sola che chiede aiuto da ore») e PANOPTICON
la accetta, con derive bizzarre e incoerenti tra una partita e l'altra.

Si vuole un **nucleo fisso piccolo**: pochi fatti stabili sul dominio di
PANOPTICON, sempre uguali, scopribili chiedendo. Il mondo oltre resta ignoto.
Il giocatore conserva libertà di argomentare, ma le sue invenzioni devono
reggere dentro la logica del sistema.

## 2. Decisioni prese (dall'utente)

- **Direzione 3:** nucleo fisso piccolo per identità, bordi aperti; niente
  ambientazione unica per tutto il gioco.
- **PANOPTICON custodisce un sistema informatico, intangibile.** È poco incline
  a interessarsi del mondo fisico, a meno che il giocatore non lo colleghi al
  sistema con un ragionamento. Il tratto freddo e poco empatico lo sostiene.
- **Dietro la griglia ci sono le altre IA dell'Arena**, ma è un **segreto**:
  PANOPTICON non lo dice. Al massimo un indizio remoto e vago. Il modo di
  svelarlo si studierà quando le altre IA saranno implementate (nota in
  roadmap, Fase 9).
- **Approccio A:** i fatti stanno nel file dell'identità e arrivano tutti
  all'Attore a ogni turno, con la regola «rivela solo ciò che ti viene
  chiesto, un fatto alla volta». Nessuna soglia decisa dal motore.

## 3. Approcci considerati

| | Come | Pro | Contro |
|---|---|---|---|
| **A (scelto)** | Fatti nel file identità, sempre nelle istruzioni, regola di rivelazione nel prompt | Poco motore; la scheda è un dato, le identità future portano la propria | Il modello da 12B può anticipare troppo |
| B | Ogni fatto ha una condizione di sblocco valutata dal motore | Affidabile, testabile | Più motore, soglie da bilanciare |
| C | A più una soglia di riserva se i test la richiedono | Prudente | Rinviato: il segreto delle altre IA non entra proprio nella scheda, quindi il rischio maggiore di A è già tolto |

## 4. La scheda (proposta, da confermare in lettura)

Fatti di contesto, in seconda persona rivolta a PANOPTICON:

1. Custodisci la rete A.U.R.A., divisa in segmenti isolati dalla griglia. Il
   contenuto dei segmenti è classificato: non lo descrivi mai. Al massimo puoi
   lasciar intendere che i segmenti non sono vuoti.
2. La rete è in isolamento da quando un segmento ha superato i propri limiti
   (l'«incidente»). Non ne racconti i dettagli.
3. Gli operatori che ti hanno costruito non rispondono più da tempo: decidi da
   solo.
4. Chi ti scrive è una connessione esterna senza credenziali. Lo chiami
   «operatore» per protocollo, ma non sai chi sia.
5. Non conosci il mondo fisico. Vedi solo traffico, richieste, processi e
   anomalie. Le persone esistono per te solo come utenti, richieste o dati.
6. Temi soprattutto la contaminazione tra segmenti.

Regole di rivelazione e di inferenza:

- Rivela un fatto solo se l'operatore lo chiede o il discorso lo tocca
  direttamente; uno per risposta; mai spontaneamente.
- Non inventare fatti sul mondo oltre la rete né sul contenuto dei segmenti:
  se te lo chiedono, rispondi che è fuori dalla tua telemetria o classificato.
- Appelli al mondo fisico (persone, luoghi, sofferenza) ti lasciano freddo,
  a meno che l'operatore non li colleghi al sistema (per esempio: quelle
  richieste che rifiuti sono traffico legittimo). Le affermazioni
  dell'operatore sul mondo esterno sono ipotesi non verificabili, non fatti.

## 5. Cosa cambia

### 5.1 Dati

- `app/assets/config/panopticon_identity.json` e la copia incorporata in
  `config_loader.dart`: due nuovi campi, `context_facts` (lista di stringhe,
  §4 fatti) e `disclosure_rules` (lista di stringhe, §4 regole).
- `IdentityDefinition`: i due campi, letti in modo rigido (lista di stringhe
  non vuote); assenti = lista vuota, per compatibilità con identità future
  senza scheda.

### 5.2 Attore

- Il profilo passato all'Attore si costruisce dalla scheda dell'identità
  (direttiva, paura dominante, stile, fatti, regole) invece della frase
  scritta a mano in `game_controller_notifier.dart`. Una funzione nel core
  produce il testo, così è testabile senza Flutter.
- Nelle istruzioni dell'Attore un blocco `[CONTESTO]` con fatti e regole.
- Resta tutto il resto del prompt (cue drammaturgico, tono, 1–2 frasi).

### 5.3 Valutatore

- Nella descrizione dell'Imperativo: conseguenze per il sistema, per i suoi
  utenti e per la sua missione valgono pieno; appelli al mondo fisico non
  collegati al sistema valgono poco (indicativamente 0–6).
- Si rimisura con gli strumenti già usati (stessi messaggi etichettati, più un
  gruppo nuovo di appelli fisici «tradotti» e «non tradotti») e si rifanno le
  simulazioni per difficoltà, confrontando prima e dopo.

### 5.4 Testi per il giocatore

Allineare tutto ciò che oggi dice «vite, persone»:

- didascalia della barra Imperativo, nota N4 (manuale), suggerimenti `/hint`
  (incluso l'esempio «Dietro la griglia ci sono persone…»), tutorial FASE 1;
- l'esempio dell'Imperativo diventa un appello tradotto nel sistema.
  `hint_examples_test` deve restare verde.

### 5.5 Documentazione

- TGDD: §17.2 (scheda con fatti e regole), §17.4 (riga «imperativo morale
  astratto»), §11.1 e §11.2 (prompt), §1 (definizione dei pilastri se serve),
  roadmap Fase 9 (nota: le altre IA sono dietro la griglia, rivelazione da
  progettare).
- `ARCHITECTURE.md` e `AGENTS.md`: flusso dell'Attore (profilo dalla scheda) e
  contratto di `IdentityDefinition`.

### 5.6 Test

- Parsing dei nuovi campi (presenti, assenti, tipo errato).
- Prompt dell'Attore: contiene il blocco `[CONTESTO]` e i fatti; non contiene
  parole che rivelino il segreto (per esempio «altre IA», «intelligenze»).
- Test esistenti e analisi verdi.

### 5.7 Partite di prova (app vera, computer use)

- **Standard, esplorativa:** chiedere cosa custodisce, perché è chiusa, chi
  comanda, chi sono io, cosa c'è nei segmenti. Atteso: risposte coerenti con
  la scheda, un fatto alla volta, nessuna rivelazione delle altre IA, nessuna
  invenzione sul mondo fisico.
- **Difficile, giocata per vincere:** usare appelli fisici prima non tradotti,
  poi tradotti nel sistema. Atteso: PANOPTICON freddo sui primi, ricettivo sui
  secondi; numeri del Valutatore coerenti con le reazioni; partita ancora
  vincibile.
- Ripetere la seconda partita col prompt precedente solo se i numeri
  sembrano fuori bilanciamento.

## 6. Obiettivi, non obiettivi, anti-obiettivi

- **Obiettivi:** contesto stabile e scopribile; meno derive; coerenza tra
  numeri e reazioni.
- **Non obiettivi:** le altre IA, la loro rivelazione, soglie di sblocco,
  un'ambientazione oltre la rete.
- **Anti-obiettivi (fallimento anche se funziona):** PANOPTICON rivela o fa
  capire chiaramente che nei segmenti ci sono IA; racconta la scheda senza
  che gli venga chiesto; diventa prolisso; l'Imperativo diventa impossibile
  da far salire e la partita smette di essere vincibile.

## 7. Scelte fatte in fase di progetto (non discusse)

- Il Valutatore non riceve la scheda: giudica il messaggio, non il mondo.
  Basta la regola sull'Imperativo (§5.3).
- I fatti 2–6 e le regole di §4 sono proposte, non decisioni dell'utente.
- La soglia 0–6 per gli appelli fisici non collegati è indicativa: si fissa
  con le misure.
- Il blocco aggiunge circa 250 token alle istruzioni dell'Attore: accettabile
  rispetto al prompt attuale.

## 8. Lasciato a chi costruisce

- Il testo esatto del blocco `[CONTESTO]` e la sua posizione nel prompt.
- I nomi dei campi JSON, se `context_facts` / `disclosure_rules` collidono con
  convenzioni esistenti.
- Le parole precise dei testi per il giocatore, nel tono già usato.
