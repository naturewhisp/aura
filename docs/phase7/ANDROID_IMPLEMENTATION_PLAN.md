# Fase 7 - Android: piano di lavoro

| | |
|---|---|
| Stato | Approvato dall'utente il 2026-12-15; A1, A2, A3 e A4 completate; voce (A4-bis) da approvare in partita |
| Data | 2026-12-15 |
| Ramo | `fase7` |
| Basato su | [Prove tecniche P1-P6](ANDROID_SPIKE_PLAN.md): da lì vengono tutti i numeri |

> **Per chi lo esegue:** la tappa A1 è pronta da svolgere, con `superpowers:executing-plans`. Le altre si dettagliano quando
> comincia ciascuna, con quello che si è imparato prima.

**Obiettivo:** un APK di A.U.R.A. che si installa sul telefono, scarica da solo il modello e si gioca dall'inizio alla fine.

**Come:** stessa app Flutter e stesse regole di gioco. Cambiano il motore (Gemini Nano valuta, Gemma 4 E4B recita), l'avvio e la
disposizione dello schermo.

## 1. Scelte proposte

| Tema | Scelta | Perché |
|---|---|---|
| Telefoni | Android 14 o successivo, arm64, GPU adatta | Il download che riprende da metà richiede Android 14; solo CPU è escluso |
| RAM | Consigliati 16 GB; con meno, avviso ma nessun blocco | Provato solo su 16 GB |
| Valutatore | Gemini Nano; se manca, E4B fa entrambi i ruoli | Circa 10 s a turno con Nano, circa 15 senza |
| Modalità veloce | A scelta del giocatore, Nano per entrambi i ruoli: nessun download, risposte meno curate. Mai attivata di nascosto | Circa 3,5 s a turno; decisa dall'utente il 2026-12-15 |
| Distribuzione | APK da installare a mano, niente Play Store | Progetto sperimentale e non commerciale |
| Orientamento | Verticale e orizzontale (dal 2027-01-01) | Nella 0.7.1 solo verticale: in orizzontale la tastiera lascia poco spazio. Ora c'è una disposizione dedicata |
| Voce | Fuori da questo piano | Serve una prova tecnica a parte su memoria e velocità |
| Testo mentre viene scritto | Rinviato | L'app controlla la risposta intera prima di mostrarla (lingua, ripetizioni, tag): mostrarla prima farebbe vedere testi poi scartati |

## 2. Vincoli comuni

- Windows non cambia comportamento: CI verde a ogni tappa. Il codice comune passa da piccole PR verso `main`.
- Nessuna modifica a `GameController`, prompt e soglie.
- Codice Android in `app/android/` e `app/lib/src/platform/android/`. Non serve un pacchetto separato: il ponte è piccolo.
- Dalle prove si copiano le soluzioni, non i file: `spike/` resta fuori da Git.
- Le regole di `AGENTS.md` §8 valgono per intero, tranne il provisioning desktop: catalogo firmato, registro delle installazioni e
  aggiornamenti affiancati non si usano su Android, perché il modello è uno solo e con impronta fissata nel codice.
- Nessun dato inventato nei replay: motore e modello registrati sono quelli usati davvero. Build di sviluppo e partite degli agenti
  non risultano mai playtest umani.
- Download solo dopo un sì esplicito, con nome del file, fonte e dimensione. SHA-256 sempre controllata.

**Versioni:** LiteRT-LM 0.20.1, ML Kit GenAI Prompt 1.0.0, `minSdk` 34. AGP 8.13.0 fino alla 0.7.1; dal 2027-01-01 AGP 9.1.1,
Gradle 9.3.1 e SDK 37 (Android 17), vedi [ARCHITECTURE.md](../../ARCHITECTURE.md).

**Modello** (verificato su Hugging Face il 2026-12-15, accesso libero, Apache 2.0):

| | |
|---|---|
| Repository | `litert-community/gemma-4-E4B-it-litert-lm` |
| Commit | `80a37bb066c198b9464c839124b8541c33d5463f` |
| File | `gemma-4-E4B-it.litertlm`, 3.486.040.064 byte |
| SHA-256 | `5fe10535721076d52470ace26f54952b1648fbbaf5e56f707e5432a74dc5bd1d` |

## 3. Tappe

| Tappa | Cosa ottieni | Dipende da |
|---|---|---|
| **A1 - Motore** | L'app vera gioca turni sul Pixel, con il modello copiato via cavo | - |
| **A2 - Modello** | Primo avvio da telefono: scarica o importa il modello da sola | A1 |
| **A3 - Schermo** | Tutte le schermate comode da usare con le dita | A1 |
| **A4 - Robustezza** | Regge interruzioni, poca memoria, calore e telefoni non adatti | A1, A2 |
| **A4-bis - Voce** | PANOPTICON parla anche sul telefono, se lo vuoi | A2, A4 |
| **A5 - Collaudo e APK** | APK firmato, provato in partite intere | tutte |

A2 e A3 toccano in parte le stesse schermate, quindi si fanno una dopo l'altra. Alla fine di ogni tappa la provi sul telefono.

### A2 - Modello

- Schermata di primo avvio per telefono: controlla Android, GPU, Nano e spazio libero, poi propone il download.
- Download nella memoria interna con un trasferimento avviato dall'utente: ripresa da metà, notifica, pausa, avviso sui dati mobili.
  Per riprendere si riparte sempre dall'indirizzo originale, perché quello finale scade dopo circa un'ora.
- In alternativa, importazione di un file già sul telefono: copia, controllo dell'impronta, proposta di eliminare l'originale.
- Nelle impostazioni: spazio occupato, verifica ed eliminazione del modello. Cambiando modello si cancella la cache del vecchio.
- Se Nano è disponibile ma non ancora scaricato, si chiede ad Android di scaricarlo; intanto E4B fa entrambi i ruoli.

**Fatta quando:** da app appena installata si arriva a una partita senza PC. Superate queste prove: rete persa e ritrovata, passaggio
Wi-Fi/dati, app chiusa a metà, spazio insufficiente (meno di 6 GB), file alterato, file completo da 3,5 GB su rete vera.

### A3 - Schermo

- Tastiera: si apre solo toccando il campo, si chiude all'invio; pulsante di invio; campo fino a 4 righe. Su PC resta tutto com'è.
- Tasto indietro: torna alla schermata precedente; in partita chiede conferma; non ripete mai l'avvio.
- Impostazioni: via finestra, schermo intero, runtime e ESC; una colonna sola.
- Menu: tutte le voci in una schermata; `[CHECKPOINT]` sotto il testo. Niente «premi INVIO» o «cliccando».
- Aree di tocco di almeno 48 dp; testo di sistema ingrandito fino al 130% senza tagli.
- Da sistemare e verificare: avvio, errori, menu, briefing, partita, finale, replay, manuale, tutorial, impostazioni.

**Fatta quando:** nessuna schermata esce dai bordi a 360 x 640 e 411 x 914 dp (test automatici) e ogni schermata è stata vista sul Pixel.

### A4 - Robustezza

- App in secondo piano a metà turno: Nano rifiuta (codice 30), quindi si aspetta il ritorno e si ripete. Il turno non si perde.
- Annullamento di una risposta in corso, uscita dall'app compresa. Non è ancora stato provato.
- Memoria scarsa: si scarica il modello in secondo piano e si ricarica al ritorno (4-5 s). Se Android chiude l'app, la partita riparte
  dall'ultimo turno.
- Calore: dal secondo livello segnalato da Android, avviso e meno effetti grafici.
- GPU non adatta: messaggio chiaro prima del download se riconoscibile, altrimenti al primo caricamento.
- Quota di Nano esaurita: si passa a E4B come Valutatore e il replay lo registra.

**Fatta quando:** 30 turni di fila senza chiusure, anche senza carica, con rallentamento sotto il 30%; superate a mano chiamata in
arrivo, schermo spento, app pesante aperta e chiusura forzata a metà turno.

### A4-bis - Voce

- Stessa voce di Windows (Kokoro, `im_nicola`), facoltativa e spenta all'inizio. Il modello (326 MB) si scarica dalle impostazioni.
- Uscendo dall'app la voce tace e libera la sua memoria.

**Fatta quando:** scarichi la voce dall'app, giochi una partita con la voce accesa e la approvi.

### A5 - Collaudo e APK

- [x] La build di rilascio rinomina le classi e senza `proguard-rules.pro` Gemma chiude l'app. Con la regola Gemma e Nano rispondono, in
  entrambe le modalità (Pixel 10 Pro, 2026-12-16).
- [x] Licenze nell'APK, leggibili da «Privacy e licenze»: ONNX Runtime, Kokoro e il timbro `im_nicola`, LiteRT-LM, ML Kit.
- [x] Firma e APK nella [procedura di rilascio](../RELEASE_PROCESS.md#12-apk-android), bozza compresa; versioni `0.7.x`. Provate sul PC
  con una chiave usa e getta, non ancora su GitHub.
- [x] Chiave di rilascio creata da te il 2026-12-16 e custodita fuori dal repository; nel repository c'è solo l'impronta pubblica.
- [ ] Registrazione di nome e chiave presso Google: non risulta annullabile, si fa per ultima e solo con il tuo sì.
- [x] Clausola dei 18 anni di Gemini Nano: conferma al primo avvio, per tua decisione del 2026-12-16.
- Partite intere sulla build di rilascio: le gioca l'agente, per tua decisione del 2026-12-16 (prima erano 3 partite tue). Restano
  prove di sviluppo, mai playtest umani.
- [x] Tenuta, Pixel 10 Pro in Standard, 2026-12-16: 36 turni di fila con la voce, nessun errore né riavvio. Tempi stabili (1,4-1,6 s per
  valutare, 8-10 s per rispondere), memoria intorno a 5,5 GB, batteria da 30,6 a 41,4 °C sotto carica, stato termico 1.
- [x] Finale a ordine esplicito ([scheda](../superpowers/specs/2026-12-16-final-order-design.md)): sul Pixel varco, ordine poco
  chiaro, ordine netto e vittoria. Vale anche su Windows, provato solo con i test.
- Documenti aggiornati: guida all'installazione, `ARCHITECTURE.md`, TGDD e specifiche della Fase 6 superate.

**Fatta quando:** l'APK firmato si installa da zero, una partita arriva al finale e tu lo approvi. Poi `fase7` si unisce a `main`.

## 4. Tappa A1 in dettaglio

Nomi e firme qui sotto sono vincolanti; il resto lo sceglie chi scrive. Ogni passo: test che fallisce, codice, test verde, analisi e
formattazione pulite, commit.

### A1.1 - Il progetto Android compila

**File:** crea `app/android/`; modifica `app/.gitignore` se serve e `.github/workflows/ci.yml`.

- [x] Generare la piattaforma con `flutter create --platforms=android` dentro `app/`, conservando i file esistenti.
- [x] `applicationId` e `namespace` `io.github.naturewhisp.aura`, `minSdk` 34, solo `arm64-v8a`, AGP 8.13.0, icona A.U.R.A., verticale.
- [x] Dipendenze `com.google.ai.edge.litertlm:litertlm-android:0.20.1` e `com.google.mlkit:genai-prompt:1.0.0`; nel manifesto
  `uses-native-library` non obbligatorie per `libOpenCL.so` e `libvndksupport.so`.
- [x] Backup di Android disattivato per modello e cache.
- [x] CI: nuovo job Linux `android-build` con `flutter build apk --debug --target-platform android-arm64`.

**Verifica:** APK creato sul PC e nella CI; build e test Windows invariati.

### A1.2 - Ponte verso i modelli

**File:** crea `app/lib/src/platform/android/android_inference_bridge.dart` e
`app/test/platform/android_inference_bridge_test.dart`.

**Produce:**

```dart
final class AndroidEngineStatus {
  final bool evaluatorReady; // Gemini Nano
  final bool actorReady; // E4B su GPU
}

final class AndroidInferenceBridge implements InferenceBridge {
  static const String nanoModelId = 'gemini-nano';
  static const String e4bModelId = 'gemma-4-e4b-it';
  AndroidInferenceBridge({MethodChannel channel = const MethodChannel('aura/llm')});
  Future<AndroidEngineStatus> load({required String modelPath});
  Future<void> unload();
}
```

**Messaggi del canale `aura/llm`:** `dataDir`, `load {modelPath}`, `generate {modelId, messages, temperature, maxTokens}`, `unload`.
Gli errori arrivano come `PlatformException` con codice `background`, `quota`, `gpu`, `modelMissing` o `engine`.

Test:

- [x] `discoverModels` dà `[nano, e4b]` con entrambi pronti, `[e4b]` senza Nano, `[]` prima di `load`.
- [x] `generateStructured` legge il JSON anche tra ```` ``` ```` o con testo intorno; senza JSON lancia un'eccezione tipizzata.
- [x] `generateText` inoltra messaggi, temperatura e limite di token senza modificarli.
- [x] Un errore nativo diventa `RuntimeException` con messaggio pulito e causa conservata, senza percorsi locali.

### A1.3 - Motore Kotlin

**File:** crea in `app/android/app/src/main/kotlin/io/github/naturewhisp/aura/`: `MainActivity.kt` (solo canale), `InferenceEngine.kt`
(coda unica fuori dal thread principale), `NanoEvaluator.kt`, `E4bActor.kt`, `HistoryTrimmer.kt`. Test JVM per l'ultimo.

- [x] E4B: GPU, decodifica accelerata, ragionamento spento, contesto 4.096. `HistoryTrimmer` toglie gli scambi più vecchi oltre 3.000
  caratteri di conversazione (istruzioni escluse), sempre a coppie, e non tocca mai istruzioni di sistema e ultimo messaggio.
- [x] Controllo sul contesto: su 687 turni dei replay le sole istruzioni arrivano a 5.322 caratteri (circa 3,7 per token). Con la
  conversazione, 2.048 token non bastano con margine: si usa 4.096 (circa 0,3 GB in più).
- [x] Nano: temperatura 0, ragionamento spento, richiesta di JSON su una riga; riprova solo sui codici temporanei, al massimo 4 volte.
- [x] Nano non disponibile: `evaluatorReady = false` e le richieste del Valutatore vanno a E4B.

**Verifica:** test di `HistoryTrimmer` verdi (cronologia vuota, corta, lunga, ultimo messaggio già oltre il limite).

### A1.4 - Avvio Android

**File:** crea `app/lib/src/platform/android/android_app.dart`; modifica `app/lib/main.dart`,
`app/lib/src/screens/app_startup_gate.dart`, `boot_menu_screen.dart`, `game_controller_notifier.dart`. Test in `app/test/`.

**Produce:** `Future<AuraApp> createAndroidApp()`, chiamata da `main()` solo con `Platform.isAndroid`.

- [x] Percorso dati: `customStoragePath` del notifier, già esistente, con il valore di `dataDir`.
- [x] `initialStartupDestination` e `initializeModels` diventano punti di ingresso ufficiali, non più solo per i test: con
  `initializeModels` presente l'app non cerca `llama-server` e non apre la configurazione desktop.
- [x] La schermata di avvio riceve l'etichetta del motore, al posto del rilevamento finto usato nella prova.
- [x] Modello mancante o non caricato: messaggio comprensibile e «Riprova». Mai il motore a regole di nascosto.
- [x] Tornando dalla partita al menu, i modelli già caricati non si ricaricano.

Test: avvio con ponte finto fino al menu; modello mancante; ritorno dal terminale; avvio desktop invariato.

### A1.5 - Replay veritieri

**File:** modifica `model_catalog.dart`, `session_provenance_metadata.dart` e `game_controller_notifier.dart`, con i rispettivi test.

- [x] Registrare nel catalogo `gemini-nano` (Valutatore) e `gemma-4-e4b-it` (Attore e Valutatore), senza cambiare le scelte su Windows.
- [x] `runtimeBackend` vale `android_litert_lm`. Per E4B si registrano file, commit e SHA-256 verificati; per Nano la versione resta
  `unknown`, perché Google la aggiorna da sé e non permette di fissarla. Di conseguenza
  le partite su Android con Nano non possono, per ora, finire nei dati di addestramento della Fase 8.

Test: replay Android leggibile e onesto sui dati mancanti; replay Windows identici a prima.

### A1.6 - Prova sul telefono

- [x] Copiare il modello nella cartella dell'app via cavo, solo per le build di sviluppo.
- [x] 10 turni, compresi un attacco, delle scuse e un'uscita con ripresa.

**A1 è fatta quando:** nessun errore in 10 turni, mediana sotto i 15 s, replay corretti e CI verde su Windows e Android.

### Risultati di A1 (2026-12-15, Pixel 10 Pro)

| | |
|---|---|
| Turni | 10 su 10 riusciti, nessun ripiego sul motore a regole |
| Tempo a turno | mediana 12,4 s, massimo 14,3 s |
| Primo caricamento / successivi | 31 s (con controllo dell'impronta) / 6 s |
| Uscita di 10 s a metà turno | turno completato |
| Chiusura forzata e ripresa | partita ripresa dal turno 7 |
| Replay | `android_litert_lm`, `developer_evaluation`, impronta di E4B presente, quella di Nano vuota |

Aggiunte rispetto al piano: `AndroidEngineStatus.contextTokens`, `AuraApp.engineLabel`, `GameControllerNotifier.attachEmbeddedRuntime`.

Difetti trovati e corretti provando:

- **Musica:** ogni effetto sonoro chiedeva l'audio in esclusiva e fermava la musica. Ora l'app non lo chiede più; la musica si ferma in
  secondo piano e riparte al rientro.
- **Errore di avvio:** toccando lo schermo si entrava nel menu senza motore, anche su Windows. Ora il tocco riprova.

Rimandato ad A3: scritta «ROUTER PROFILO» fuori dal bordo, intestazione della partita sotto la barra di stato, clic dei tasti che si
perdono scrivendo in fretta.

## 5. Tappa A2 in dettaglio

### A2.1 - Scelta del motore

- [x] `AndroidEngineMode { standard, nanoOnly }`, salvata in un file nella cartella dell'app. Nessuna scelta salvata: si apre la
  configurazione.
- [x] `nanoOnly` non carica E4B e lo toglie dalla memoria se era attivo. Nano riceve la temperatura richiesta (0 come Valutatore).
- [x] Replay: `runtimeBackend` `android_aicore`, nessuna impronta, accelerazione e contesto non dichiarati. Mai adatti ai dataset.
- [x] Nell'app comune, un solo punto di aggancio: `EmbeddedEngine` (etichetta, avvio, configurazione). Su Windows resta assente.

### A2.2 - Il modello sul telefono

- [x] Download con lavoro avviato dall'utente: `Range` dall'indirizzo originale, parte conservata, notifica, pausa. Senza consenso ai
  dati mobili aspetta il Wi-Fi.
- [x] Niente `If-Range`: un rifiuto farebbe ripartire da zero. La versione è fissata dal commit e la SHA-256 finale decide.
- [x] Servono 6 GB liberi, meno la parte già scaricata. Errori distinti: spazio, file alterato, server.
- [x] Importazione: copia e controllo insieme, poi proposta di eliminare l'originale. Eliminazione: modello, parte e cache della GPU.

Test JVM con un server locale: ripresa da metà, connessione caduta, server che ignora `Range`, file alterato, arresto, errore 404.

### A2.3 - Configurazione guidata

- [x] Una schermata sola che scorre: telefono, scelta del motore, modello, avvio. La stessa si apre dalle impostazioni.
- [x] Prima del download: nome del file, fonte, dimensione e, se serve, avviso sui dati mobili.
- [x] Modello mancante, alterato o GPU non adatta: dall'errore di avvio si torna qui.

### A2.4 - Prova sul telefono

Pixel 10 Pro, 2026-12-15, copia separata dell'app e server locale via cavo con il file vero da 3,5 GB.

- [x] Server spento e riacceso, pausa, app chiusa di forza: ogni ripresa riparte dal byte giusto.
- [x] Ultimo byte alterato: file scartato, non installato.
- [x] File completo con app in secondo piano e schermo spento; verifica in 5 s.
- [x] Partita con solo Nano: 8 turni su 8 senza ripieghi, mediana 4,5 s.
- [x] Primo caricamento di E4B 58 s, poi 5,4 s. Durante il caricamento lo sfondo animato si ferma e la barra avanza.
- [x] Importazione dalla cartella Download: pochi secondi, impronta corretta; eliminati solo l'originale e poi il modello.
- [x] Download intero da Hugging Face su Wi-Fi: circa 7 minuti, impronta corretta, poi un turno con Nano + E4B (13,6 s).
- [x] Wi-Fi spento al 25% con i dati mobili attivi: download fermo, nessun byte sui dati; riacceso, riparte dallo stesso byte.
- [ ] Non provati sul telefono: spazio insufficiente (coperto dai test) e download sui dati mobili con «USA I DATI MOBILI».

Riprendendo una partita con un motore diverso, l'intestazione del replay resta quella iniziale (regola già in uso su Windows);
il motore effettivo è registrato turno per turno.

## 6. Tappa A3 in dettaglio

Le differenze da telefono dipendono da `isMobileLayout` (`app/lib/src/platform/mobile.dart`), non dalla larghezza: una finestra stretta
su Windows resta com'era.

- [x] Partita: la tastiera si apre solo toccando il campo e si chiude all'invio; pulsante di invio; campo fino a 4 righe. Telemetria
  sotto la barra di stato con etichette intere: un tocco apre quella completa.
- [x] Tasto indietro: chiude la schermata aperta; in partita chiede conferma; da avvio e menu l'app va in secondo piano, senza chiudersi.
- [x] Menu, replay, manuale, briefing e impostazioni: freccia in alto, una colonna, niente testi da tastiera né voci da PC (finestra,
  schermo intero, voce). Le descrizioni del menu compaiono solo se c'è spazio per tutte le voci.
- [x] Logo, barra di avvio e finali adattati alla larghezza. Testo di sistema seguito fino al 130%.
- [x] Note «Analisi canale» riducibili a una riga con un tocco, anche su Windows; ogni nota nuova compare intera.
- [x] Freccia sui pilastri; nel tutorial un pulsante mette nel campo la frase suggerita, senza inviarla.
- [x] Orientamento fissato in verticale: in orizzontale la tastiera coprirebbe quasi tutta la conversazione. Superato il 2027-01-01 dalla [disposizione in orizzontale](../../ARCHITECTURE.md#1116-stato-di-avanzamento-e-transizione-verso-la-fase-7).
- [x] Clic dei tasti con il lettore a bassa latenza di Android. Provato dall'utente.
- [x] Test: `app/test/mobile_layout_test.dart`, 360 x 640 e 411 x 914 dp con testo al 100% e al 130%.
- [x] Pixel 10 Pro, 2026-12-15, copia separata con solo Nano e testo di sistema al 115%: viste tutte le schermate. La vittoria è stata
  aperta da un salvataggio preparato. L'errore di avvio e il testo al 130% sono coperti solo dai test.

## 7. Tappa A4 in dettaglio

- [x] Secondo piano: se Nano rifiuta (codice 30) il ponte aspetta il rientro e ripete la richiesta. Il limite di 120 s a risposta vale
  solo con l'app in primo piano; quelli degli agenti sono disattivati, altrimenti una telefonata farebbe valutare il turno alle regole.
- [x] Annullamento: col tasto indietro si può uscire a metà risposta, dopo un avviso; la partita torna all'ultimo turno concluso.
  Anche una partita nuova e la chiusura dell'app fermano i modelli.
- [x] Memoria: quando Android mette l'app tra quelle chiudibili, E4B viene scaricato se è libero meno di un quarto della memoria, e
  ricaricato al rientro. Sul Pixel, con E4B caricato, la memoria libera è già sotto quella soglia.
- [x] Calore: dal secondo livello (`THERMAL_STATUS_MODERATE`) avviso in partita ed effetti ridotti, senza toccare la preferenza salvata.
- [x] GPU: senza OpenCL la scelta di E4B è già bloccata prima del download (A2); se fallisce il caricamento, l'avvio lo dice e offre
  la configurazione.
- [x] Quota di Nano: valuta E4B, con avviso; nel replay `evaluator_model` resta quello richiesto e `actual_evaluator` è chi ha risposto.
  In modalità veloce non c'è un sostituto: l'avviso dice che le risposte sono di riserva.

### Risultati di A4 (2026-12-15, Pixel 10 Pro, 16 GB)

| Prova | Esito |
|---|---|
| 30 turni di fila, in carica, Nano + E4B | nessun errore né chiusura; modelli: mediana 9,4 s, massimo 10,5 s |
| Rallentamento (media dei primi 10 e degli ultimi 10) | 6% |
| Calore | batteria da 38 a 42 gradi; secondo livello al turno 29, avviso comparso |
| 30 turni di fila senza carica | nessun errore né chiusura; mediana 8,3 s, massimo 10,4 s; nessun rallentamento; batteria da 71% a 67%, da 39 a 43 gradi |
| Uscita prima della seconda risposta di Nano (modalità veloce) | rifiutata, ripetuta al rientro, turno completato |
| Annullamento di E4B | 0,7 s mentre scrive, circa 3 s mentre legge la richiesta; il menu torna subito |
| App pesante a metà turno (428 MB liberi) | turno completato, memoria liberata in 0,8 s, app non chiusa |
| Ricaricamento al rientro | 5,4 s; 12,6 s con l'app pesante ancora aperta |
| Chiusura forzata a metà turno | ripresa dall'ultimo turno concluso |

- [x] Provati dall'utente: schermo spento 26 s e chiamata risposta e chiusa. Turni completi, app mai chiusa; la
  musica si ferma e riparte a chiamata finita. La chiamata è stata aperta circa 6 s dopo la fine della risposta, non durante.
- [ ] Coperti solo dai test: quota di Nano esaurita, limite di tempo.

## 7-bis. Voce in dettaglio

- [x] Motore: lo stesso di Windows, con la libreria `onnxruntime-android` 1.32.0. Solo su Android i thread in attesa dormono.
- [x] File: il modello si scarica con lo stesso meccanismo di E4B (consenso, Wi-Fi, ripresa, SHA-256); il timbro (0,5 MB) è nell'APK.
  Un solo download alla volta: quello della voce non prende il posto di quello di E4B.
- [x] Memoria: il modello si carica mentre PANOPTICON pensa e si libera quando l'app non è più visibile.
- [x] Audio: la voce segue la regola comune e non chiede l'esclusiva; senza, fermerebbe la musica di altre app.
- [x] Attesa: testo e voce partono insieme, come su Windows; nel frattempo compare «Sintesi vocale...». Scelta dell'utente dopo aver
  provato il testo anticipato, che restava fermo finché la voce non lo raggiungeva.
- [x] Fluidità: lo sfondo sfocava ogni carattere a ogni battuta della musica e l'app scendeva a 10-15 fotogrammi al secondo, anche nel
  menu. Su Android l'alone sfocato non c'è più: 115-120 nella build ottimizzata, 80-97 in quella di sviluppo.
- Scartato: dividere la prima frase tra le parole per partire prima. All'ascolto il taglio suona come un punto.

### Risultati (2026-12-15, Pixel 10 Pro, build di sviluppo, in carica, Nano + E4B)

| Prova | Esito |
|---|---|
| Primo suono dopo la risposta, 7 turni | da 2,3 a 4,5 s; 7,0 s con una prima frase di 132 caratteri senza virgole |
| Silenzio tra due frasi | in due casi 0,8 e 1,4 s: la frase seguente non era ancora pronta |
| Uscita dall'app mentre parla | voce ferma, circa 600 MB liberati; al rientro riparte dal turno dopo |
| Memoria libera con E4B e voce | 3,3 GB |
| Temperatura della batteria | 40 gradi dopo pochi turni |

- [ ] Da provare: download vero dall'app, partita intera, 30 turni, senza carica, chiamata mentre parla, altri telefoni.

## 8. Rischi

| Rischio | Cosa facciamo |
|---|---|
| Google cambia Nano senza preavviso | 80 messaggi di controllo, da ripetere a ogni rilascio e quando i giudizi sembrano cambiati |
| Solo il Pixel 10 Pro è provato | Lo dichiariamo; altri telefoni quando qualcuno li mette a disposizione |
| La licenza d'uso di Nano limita qualcosa | Termini letti il 2026-12-16: nessun divieto di distribuire fuori dal Play Store. Vanno dichiarati i dati tecnici inviati a Google (fatto). Sono esclusi i servizi rivolti ai minori di 18 anni o che probabilmente useranno: l'app chiede conferma al primo avvio. Vietati molestie e insulti ad altri: PANOPTICON è ostile nella finzione, zona grigia |
| Il gioco risulta più facile o difficile che su PC | Si vede giocando dopo il rilascio; le soglie non si toccano prima |
| Testo E4B peggiore su Windows con llama.cpp | Non riguarda Android: con LiteRT-LM nelle prove il difetto non c'è |

## 9. Dopo questo piano

Testo mostrato mentre viene scritto, schermo orizzontale e tablet.
