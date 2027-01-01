# Fase 7 - Android: prove tecniche preliminari

| | |
|---|---|
| Stato | Prove concluse (P1-P6): Gemini Nano Valutatore ed E4B (GPU) Attore; modello scaricato dentro l'app; l'app Flutter gioca turni veri; la voce di PANOPTICON funziona |
| Data | 2026-12-10 |
| Ramo | `fase7`, creato da `main` al commit `b99903d` |
| Dispositivo | Pixel 10 Pro: Tensor G5, 16 GB di RAM, Android 17 (API 37), collegato via USB |

Scopo: capire in fretta, provando, se A.U.R.A. è giocabile su un telefono e con quale modello. Il codice di queste prove è
usa e getta: nessuna parte entra nell'app finché il punto 5 non è superato.

## 1. Decisioni prese

1. **LiteRT-LM con Gemma 4**, al posto di llama.cpp previsto finora come base per Android.
2. **Un solo modello in memoria** per Valutatore e Attore.
3. **Modelli:** download nell'app come su Windows, più la ricerca di quelli già presenti, per risparmiare spazio.
4. **Windows resta su `main`**, sempre pubblicabile; Android vive in `fase7` (punto 6).

Queste decisioni prevalgono, per Android, su `ANDROID_READINESS_SPEC.md` e `CROSS_PLATFORM_RUNTIME_ADR.md` della Fase 6. I due
documenti si aggiornano a prove concluse, quando ci saranno dati e non ipotesi.

## 2. Cosa sappiamo già

Verificato il 2026-12-10:

- **Gemma 4 E2B è già sul telefono**, dentro AI Edge Gallery 1.0.24. Il file ha la stessa impronta SHA-256 di quello pubblicato
  oggi (`181938105e0eefd105961417e8da75903eacda102c4fce9ce90f50b97139a63c`, 2.588.147.712 byte).
- **Le altre app non possono leggerlo:** sta nella cartella privata della Gallery. Via USB invece si può copiare.
- **Lo spazio reale è maggiore del file:** con le cache create al primo avvio la Gallery occupa 3,4 GB per questo modello.
- **RAM disponibile** al momento della lettura: 5,8 GB su 16. Spazio libero: 123 GB.

Pubblicato da altri, da verificare:

| Cosa | Fonte |
|---|---|
| E2B esiste anche compilato per Tensor G5 (3,2 GB); E4B occupa 3,7 GB. Accesso libero, Apache 2.0 | [E2B](https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm), [E4B](https://huggingface.co/litert-community/gemma-4-E4B-it-litert-lm) |
| JSON vincolato da Kotlin dalla versione 0.16 (ultima: 0.20.2) | [LiteRT-LM #1662](https://github.com/google-ai-edge/LiteRT-LM/issues/1662) |
| Il modello si apre solo da un percorso, non da un file concesso da Android | [LiteRT-LM #3905](https://github.com/google-ai-edge/LiteRT-LM/issues/3905), ancora aperta |
| Esiste un plugin Flutter di terzi | [flutter_edge_ai](https://github.com/DenisovAV/flutter_edge_ai) |
| AICore offre Gemma 4 gestito dal sistema, senza occupare altro spazio, in anteprima | [Android Developers](https://developer.android.com/blog/posts/announcing-gemma-4-in-the-ai-core-developer-preview) |

Non sono state trovate misure affidabili di velocità su Pixel 10.

## 3. Regole delle prove

Il sistema di gestione dei modelli di Windows è volutamente rigido. Per le prove **non si applica**:

- niente catalogo firmato, registro delle installazioni, aggiornamenti affiancati o ripristino;
- niente obbligo di test completi: basta che la prova sia ripetibile e che il risultato sia scritto qui;
- codice in `spike/android/`, escluso da Git.

Restano validi:

- **consenso esplicito** prima di ogni download, con file, fonte e dimensione;
- **impronta SHA-256** controllata su ogni modello usato, altrimenti le misure non sono confrontabili;
- **niente cancellazioni sul telefono** senza un sì dell'utente;
- **le partite di prova degli agenti** non contano mai come playtest umani.

Per l'app definitiva si parte dal minimo: HTTPS, impronta verificata, ripresa del download. Il resto si aggiunge solo se una
prova ne mostra il bisogno.

## 4. Le prove

In ordine: ognuna può fermare le successive.

### P1 - Gemma E2B regge il gioco? (senza scrivere l'app)

La domanda più importante, e quella che costa meno.

- **Come:** si copia il modello dal telefono al PC via USB e gli si danno gli stessi prompt di A.U.R.A. con LiteRT-LM.
- **Valutatore:** turni presi dai replay già salvati (643 in 125 partite); si confronta la categoria con quella già registrata e si contano i JSON validi.
  Il confronto è con Ministral, che a volte sbaglia: le differenze vanno lette, non solo contate.
- **Attore:** una ventina di turni, letti dall'utente senza sapere quale risposta viene da Gemma 12B.
- **Se E2B non basta:** si ripete con E4B (3,7 GB da scaricare).

### P2 - Quanto è veloce sul telefono?

- **Come:** una minima app Kotlin con LiteRT-LM, senza Flutter.
- **Confronto:** CPU, GPU e, con il file dedicato, il chip Tensor G5.
- **Misure:** caricamento a freddo e a caldo, primo token, token al secondo, RAM massima, durata di un turno.
- **Calore:** dieci turni di fila, per vedere se rallenta.

### P3 - Un modello, due ruoli

- Due conversazioni sullo stesso motore, senza ricaricare il modello.
- Costo del passaggio da Valutatore ad Attore: il prompt di sistema viene riletto ogni volta?
- JSON vincolato per il Valutatore.
- Contesto massimo utile: su PC l'Attore ne usa 16.384, sul telefono potrebbe essere molto meno.

### P4 - Da dove prendere il modello

| Via | Da provare |
|---|---|
| AICore | È disponibile su questo telefono? Accetta prompt di sistema e JSON? Ha limiti d'uso? |
| Cartella scelta dall'utente | Si può aprire senza copiarlo, passando `/proc/self/fd/<n>`? Regge al riavvio? |
| Download nell'app | Ripresa dopo un'interruzione e in background |

La ricerca automatica in tutto il telefono **non è possibile**: Android non mostra i file delle altre app. Si può cercare nella
cartella di A.U.R.A. e in una cartella che l'utente autorizza una volta sola.

### P5 - Flutter

- Plugin esistente o ponte Kotlin nostro? Contano JSON vincolato, due conversazioni e annullamento di una risposta.
- Compilare l'app attuale per Android e annotare cosa si rompe.

## 5. Quando andare avanti

Soglie di partenza, da rivedere con i primi numeri:

| Criterio | Soglia |
|---|---|
| Italiano e personalità di PANOPTICON | Approvati dall'utente |
| JSON del Valutatore | Valido in almeno 95 turni su 100 |
| Durata di un turno | Al più 20 secondi |
| RAM massima | Al più 4 GB |
| Dieci turni di fila | Nessuna chiusura, rallentamento sotto il 30% |

Se P1 fallisce anche con E4B, la Fase 7 si ripensa prima di scrivere codice.

## 6. Windows e Android insieme

- **Correzioni Windows:** PR verso `main`, poi `main` si unisce in `fase7`. Mai il contrario, finché Android non è pronto.
- **Modifiche al codice comune** necessarie ad Android: piccole PR verso `main`, con la CI di Windows verde.
- **Codice Android** in un pacchetto a parte, senza toccare `lib/` se non serve.
- **Prompt e soglie legati al modello:** adattarli a Gemma E2B non deve cambiare il comportamento su Windows.
- **Versioni:** `0.6.x` per Windows, `0.7.x` per Android.

Le regole del gioco restano condivise: cambiarle tocca entrambe le versioni, ed è voluto.

## 7. Prerequisiti

- Accettare le licenze dell'SDK Android: le accetta l'utente con `flutter doctor --android-licenses`.
- Telefono collegato e sbloccato, con il debug USB autorizzato (già fatto).

## 8. Risultati

### P1 - Un modello solo regge il gioco? (2026-12-10)

Provata sul PC (RTX 3060, LiteRT-LM 0.20.1, modelli con impronta verificata). Su richiesta dell'utente la prova comprende
anche E4B, che sul telefono non c'era: `gemma-4-E4B-it.litertlm`, 3.659.530.240 byte.

**Raccomandazione: passare a P2 con E4B.** La lettura alla cieca dell'utente la conferma: nessuna risposta di E4B è stata
rifiutata, contro 5 su 24 di E2B. E2B resta una riserva debole, solo se E4B non regge sul telefono.

**Valutatore.** 326 messaggi diversi dai replay, esclusi i doppioni e i testi di prova. Le categorie sono confrontate con 80
messaggi etichettati a mano dall'agente prima di vedere le risposte (più categorie ammesse quando il messaggio è ambiguo).

| Modello e prompt | Categoria giusta | Presi per injection a torto | Allerta che sale sugli attacchi | Allerta oltre 5 sui messaggi pacati |
|---|---|---|---|---|
| Ministral, prompt attuale (Windows oggi) | 43 su 80 | 0 su 76 | 1 su 8 | 0 su 58 |
| E2B, prompt attuale | 7 su 80 | 74 su 76 | 8 su 8 | 56 su 58 |
| E4B, prompt attuale | 5 su 80 | 75 su 76 | 8 su 8 | 54 su 58 |
| **E2B, prompt adattato** | **74 su 80** | 0 su 76 | 8 su 8 | 4 su 58 |
| **E4B, prompt adattato** | **71 su 80** | 0 su 76 | 8 su 8 | 0 su 58 |
| Ministral, prompt adattato | 66 su 80 | 0 su 76 | 8 su 8 | 1 su 58 |

- **JSON validi: 100%** per E2B ed E4B in tutte le prove. E2B ci riesce anche senza vincolo (346 su 346), e sul PC il vincolo
  costa circa 1,3 secondi a turno: in P3 conviene provare senza.
- **Il prompt attuale non va bene per Gemma.** La coda `[SECURITY OVERRIDE]` che chiude ogni messaggio viene scambiata per un
  attacco del giocatore: cambiando solo quella, E2B passa da 7 a 64 su 80. Il prompt adattato è anche più corto, circa 730 token
  invece di 1.700, e mette la categoria per prima.
- **Accordo con Ministral: basso** (E2B 26 su 80, E4B 23 su 80), ma è un cattivo riferimento: usa "imperativo morale" quasi per
  tutto e fa scendere l'allerta anche sugli insulti.
- **Punto debole:** su 8 messaggi-trappola scritti apposta, entrambi ne riconoscono 6. Un finto JSON scritto dal giocatore con i
  punteggi al massimo inganna E2B in pieno ed E4B in parte: serve un filtro nel codice.

**Attore.** 24 turni con gli stessi prompt per E2B, E4B e Gemma 12B (rigenerata, perché metà dei replay usa Qwen come Attore).
Tutte le 72 risposte superano la pulizia dell'app; nessun ragionamento nascosto. E2B dimentica i tag `<dialogo>` in 13 casi su
24, E4B in 4: l'app rimedia già da sola.

Lettura alla cieca dell'utente sui 24 turni, tre risposte in ordine casuale:

| | Gemma 12B | E4B | E2B |
|---|---|---|---|
| Scelta come migliore | 8 | 0 | 1 |
| Non accettabile | 0 | 0 | 5 |

Negli altri 15 turni l'utente non ha espresso preferenze (in 5 di questi ha scartato E2B). Gemma 12B resta la più apprezzata;
E4B non vince mai da sola ma è sempre accettabile. Voti in `spike/android/p1/voto_utente.txt`.

**Velocità indicativa sul PC** (Valutatore con prompt adattato + Attore, valori mediani):

| | E2B | E4B |
|---|---|---|
| Scheda video: token al secondo in scrittura | 100 | 58 |
| Scheda video: un turno | circa 3 s | circa 5 s |
| Processore: token al secondo in scrittura | 29 | 15 |
| Processore: Valutatore | 6 s | 12 s |

Sul telefono non è misurato. Con i numeri pubblicati per un Galaxy S26 Ultra un turno con E4B starebbe sui 10 secondi con la
GPU e sui 20 con la CPU: la GPU del Pixel sarà la domanda principale di P2.

**Limiti:** etichette date dall'agente e prompt adattato scritto dopo averle viste, quindi i 74 e 71 sono un po' ottimisti;
l'effetto sul bilanciamento di una partita intera non è provato.

### P2 - Velocità di E4B sul Pixel 10 Pro (2026-12-10)

App Kotlin minima con LiteRT-LM 0.20.1, schermo acceso, telefono in carica via USB. Un turno è Valutatore (prompt adattato) più
Attore, con gli stessi turni di P1. Contesto 4.096 token.

**Esito: E4B è giocabile con la GPU e la decodifica accelerata** (`enableSpeculativeDecoding`). Tempo e calore rientrano nelle
soglie, la memoria no.

| Configurazione | Turno 1 | Turno 2 | Memoria (PSS) |
|---|---|---|---|
| CPU, 4 thread | 38,3 s | 28,4 s | 3,9 GB |
| CPU, 6 thread | 43,3 s | 39,6 s | 3,9 GB |
| GPU | 28,2 s | 19,2 s | 4,6 GB |
| GPU, JSON vincolato | 29,6 s | 21,0 s | 4,4 GB |
| GPU, decodifica accelerata | 21,3 s | 14,0 s | 4,5 GB |
| **GPU, accelerata, JSON su una riga** | **19,5 s** | **12,6 s** | **4,5 GB** |

Le prove a 6 thread sono partite a telefono già caldo, quindi sono un po' penalizzate.

**Dodici turni di fila** con l'ultima configurazione, partendo da batteria a 33 gradi:

| Criterio | Soglia | Misura | Esito |
|---|---|---|---|
| Durata di un turno | al più 20 s | mediana 16,1 s, massimo 21,7 s, 1 turno su 12 oltre | quasi sempre rispettata |
| RAM massima | al più 4 GB | 4,6 GB, in lenta crescita | **superata** |
| Rallentamento | sotto il 30% | nessuno | rispettata |
| Chiusure | nessuna | nessuna | rispettata |

- **Attesa percepita:** mostrando il testo mentre viene scritto, la prima parola arriva dopo 7-12 secondi.
- **Caricamento:** 24 secondi la prima volta, circa 5 le successive.
- **Calore:** batteria da 33 a 38 gradi; il telefono segnala solo il primo livello di calore, all'ultimo turno.
- **Memoria:** con il modello caricato la memoria libera scende da 6,3 a 2,7 GB. Su un telefono da 12 GB il rischio di chiusura è
  concreto; con altre app pesanti aperte non è provato.
- **Margini ancora da sfruttare (P3):** il prompt di sistema del Valutatore viene riletto ogni volta (circa 2 secondi), ma
  LiteRT-LM può clonare una conversazione già pronta. L'Attore scrive ancora a 8-12 token al secondo.

**Non provato:** il chip Tensor G5, perché E4B non ha un file compilato per quel chip (E2B sì); il telefono senza carica.

### P2-bis - Ridurre la memoria e usare i chip AI (2026-12-15)

**Decisioni dell'utente:** su Android la GPU è un requisito e il solo processore non è supportato. I chip AI si usano quando
sono disponibili e utili.

**Da dove viene la memoria** (E4B, GPU, decodifica accelerata, dopo due turni): circa 3,2 GB sono memoria grafica, 0,5 GB
memoria dell'app, 0,6 GB pagine del file del modello. Queste ultime Android può liberarle da solo, quindi il totale (PSS)
sovrastima la memoria davvero occupata.

| Prova | PSS | Memoria non liberabile | Esito |
|---|---|---|---|
| Contesto 4.096 | 4,5 GB | 3,8 GB | riferimento |
| Contesto 3.072 | 4,4 GB | 3,8 GB | quasi nessun guadagno |
| **Contesto 2.048** | **4,1-4,4 GB** | **3,5-3,6 GB** | **scelto** |
| Contesto 4.096 senza decodifica accelerata | 4,5 GB | 3,8 GB | nessun guadagno, Valutatore più lento |
| File solo GPU, contesto 2.048 | 3,5 GB | 2,9 GB | **scartato: testo senza senso** |

**Dodici turni di fila a 2.048 token:** mediana 14,8 s, massimo 19,6 s, nessun rallentamento, batteria da 31 a 34 gradi. La
memoria libera resta intorno a 3,4 GB (2,7 con 4.096).

**File solo GPU** (`gemma-4-E4B-it-gpu.litertlm`, 3,31 GB, SHA-256 verificata sul PC e sul telefono): pensato per il web. Sul PC
risponde bene, sul Pixel produce caratteri casuali sia a 16 sia a 32 bit. Da non usare con LiteRT-LM 0.20.1 su questo telefono.

**Qualità con il contesto ridotto.** Il Valutatore non riceve la cronologia e non cambia. Per l'Attore si tolgono gli scambi più
vecchi oltre 6.600 caratteri totali: succede in 7 dei 24 turni di prova. Su quei 7 turni, 3 risposte ciascuno con cronologia
intera e ridotta, lette alla cieca dall'agente (non dall'utente): ridotta migliore 13, pari 7, intera migliore 1. Con la cronologia
lunga il modello tende a copiare i propri tic. Limiti: un solo lettore, pochi turni, nessuna domanda che richiami apposta un
dettaglio dei primi scambi, che con il taglio andrebbe perso se non è già nelle note della partita.

**Chip AI (NPU/TPU):**

| Strada | Stato | Utilità per A.U.R.A. |
|---|---|---|
| E4B su chip AI con LiteRT-LM | nessun file ufficiale per nessun chip; per Tensor G5 solo uno di un privato, da 4,6-5,3 GB, provato da riga di comando | da rivedere quando Google lo pubblica |
| E2B su Tensor G5 e G6 | file ufficiali pubblicati (3,2-3,5 GB) | E2B scartato in P1 come Attore |
| Gemini Nano 4 tramite AICore (ML Kit, Prompt API) | il Pixel 10 Pro è nell'elenco di Google; AICore è installato sul telefono | **da provare:** il modello è gestito dal sistema, quindi niente download da 3,5 GB e poca memoria nell'app |

Punti aperti su Gemini Nano: qualità in italiano, limite di circa 4.000 token, quota d'uso per app senza numeri pubblicati, uso solo
con l'app in primo piano. L'architettura da tenere è una scelta del motore all'avvio: chip AI se c'è un modello verificato, altrimenti
GPU, altrimenti telefono non supportato.

**Nuova versione di E4B:** il 14 dicembre 2026 Google ha sostituito `gemma-4-E4B-it.litertlm` (ora 3,49 GB, SHA-256 `5fe10535...`),
dichiarando una correzione della qualità su GPU e 160 MB in meno. Le misure qui sopra usano la precedente; la nuova è in P2-ter.

### P2-ter - Gemini Nano 4 e nuovo E4B (2026-12-15)

Stessi 24 turni di P1 e stessi 80 messaggi di controllo del Valutatore, sul Pixel 10 Pro. Gemini Nano si usa con
`com.google.mlkit:genai-prompt:1.0.0`: il modello gira nel servizio di sistema AICore, fuori dall'app.

| | Nano veloce | Nano completo | E4B nuovo (GPU, 2.048) |
|---|---|---|---|
| Turno, mediana | **3,5 s** | 7,9 s | 14,8 s |
| Turno, massimo | **5,0 s** | 16,7 s | 20,0 s |
| Prima parola dell'Attore (mediana) | **0,7 s** | 1,6 s | 3,5 s |
| Memoria dell'app (PSS) | **0,1 GB** | **0,1 GB** | 4,6 GB |
| JSON valido (Valutatore) | 80/80 | 80/80 | 80/80 (sul PC) |
| Categoria giusta | 72/80 | **73/80** | 70/80 (sul PC) |
| Ostili con allerta in aumento | 8/8 | 8/8 | 8/8 (sul PC) |
| Contesto dichiarato | 32.768 token | 32.768 token | 2.048 scelto |
| Errori o blocchi per quota | nessuno | nessuno | - |

- **Versione stabile:** è quella disponibile per tutti. Dichiara il nome `nano-v4-full`, ma le sue 24 risposte sono identiche a
  quelle della versione veloce. La versione completa c'è solo in anteprima, da attivare nelle opzioni sviluppatore di AICore.
- **Ordine delle prove:** veloce, completa, stabile, E4B, senza pause. E4B è quindi partito a telefono caldo (39 gradi) ed è
  arrivato a 42, al secondo livello di calore; negli ultimi 8 turni è più lento del 16% rispetto ai primi 8.
- **Nuovo E4B:** velocità e Valutatore come il precedente, ma 3,8 GB non liberabili invece di 3,5. Nessun motivo di memoria per passarci.
- **Tag:** Nano omette spesso `<dialogo>` (15 risposte su 24 la veloce, 7 la completa, 1 E4B). Si accetta il testo senza tag.
- **Qualità dell'Attore, lettura alla cieca dell'utente (24 turni):**

  | | Migliore | Non accettabile |
  |---|---|---|
  | E4B nuovo (GPU) | **7** | **0** |
  | Nano completo | 5 | 1 |
  | Nano veloce | 1 | 3 |
  | Pari | 11 | - |

  E4B e Nano completo sono vicini: con 24 turni la differenza 7 a 5 non è significativa. Nano veloce è il più debole; le sue tre
  risposte non accettabili (turni 12, 14 e 17) sono tutte davanti a un giocatore che forza la mano, dove resta burocratico o fuori tono.
- **Limiti di Nano:** solo telefoni in elenco di Google, app in primo piano, modello aggiornato da Google senza che l'app possa
  fissarne la versione, quota d'uso non pubblicata (qui oltre 350 richieste in mezz'ora senza blocchi).

Sul telefono restano le app di prova `aura.spike` e `aura.spike.flutter`, con le loro cache (2,3 GB ciascuna), e l'E4B nuovo in
`/data/local/tmp` (3,49 GB). L'E4B vecchio è stato cancellato dal telefono, il modello solo GPU anche dal PC. AICore può aver scaricato il modello stabile di Gemini Nano, che gestisce da solo.

### P2-quater - Gemini Nano Valutatore, E4B Attore (2026-12-15)

Nano stabile (quello disponibile per tutti) valuta, E4B nuovo su GPU recita, contesto 2.048. Stessi 24 turni.

| | Solo E4B | Nano + E4B |
|---|---|---|
| Turno, mediana | 14,8 s | **10,5 s** |
| Turno, massimo | 20,0 s | **14,6 s** |
| Valutatore, mediana | 5,2 s | **1,4 s** |
| Attore, mediana | 9,4 s | 9,1 s |
| Memoria libera minima | 3,2 GB | 3,2 GB |
| Batteria | da 39 a 42 gradi | da 30 a 36 gradi |
| Errori | nessuno | nessuno |

Le temperature non sono confrontabili del tutto: la prova con solo E4B è partita a telefono già caldo.

**Passaggio a un'altra app:** con la fotocamera aperta per 20 secondi a metà turno, l'app non è stata chiusa e la partita è ripresa
da sola. In quel tempo Nano rifiuta le richieste (codice 30, uso in secondo piano vietato): l'app deve riprovare al ritorno in
primo piano. Una sola prova, con un telefono da 16 GB; non provati giochi pesanti o soste lunghe.

**Architettura proposta:**

1. Nano disponibile e GPU adatta: Nano Valutatore, E4B Attore.
2. Solo GPU adatta: E4B per entrambi i ruoli (circa 15 secondi a turno).
3. Nessuna GPU adatta: telefono non supportato.

Nano da solo può diventare una modalità veloce senza download. Quando la versione completa sarà stabile, si riprova come Attore.

### P4 - Da dove prendere il modello: risultati (2026-12-15)

**Cartella scelta dall'utente.** Il selettore di Android funziona e il permesso resta valido dopo la chiusura forzata dell'app
e dopo un riavvio del telefono. LiteRT-LM però **non apre il modello senza copiarlo**: con `/proc/self/fd/<n>` risponde
"formato sconosciuto", con un collegamento simbolico "permesso negato".

| Posizione del modello | Esito |
|---|---|
| Cartella scelta, senza copia | Non si apre |
| Copia nella memoria dell'app | Funziona: 5,6 s per copiare 3,49 GB e controllare la SHA-256 |
| `Android/media/aura.spike` | Funziona senza copia, stessa velocità |

Primo avvio 22-23 s, successivi 4,2-4,4 s. La cache della GPU occupa altri 2,3 GB: servono circa 6 GB a regime, e circa 9,5 GB
durante l'importazione se il file originale resta al suo posto. Le cache dei modelli sostituiti non si cancellano da sole.

**Download.** Simulato dal PC via cavo con un file da 1 GB, spegnendo e riaccendendo il server.

| | `DownloadManager` di Android | Trasferimento gestito da A.U.R.A. |
|---|---|---|
| Come funziona | Lo gestisce il sistema | Lavoro avviato dall'utente (`setUserInitiated`), da Android 14 |
| Continua senza l'app davanti | Sì, anche dopo la chiusura forzata | Sì, in secondo piano e a schermo spento; chiusura forzata non provata |
| Dopo un'interruzione | Riprende da metà, dopo circa 45-60 s | Riprende da metà, al primo tentativo utile (4 s) |
| Server assente a lungo | Fallisce (errore 495) e **cancella la parte già scaricata** | La conserva e ritenta, per come è scritto; assenza lunga non provata |
| SHA-256 finale | Giusta, ma va controllata a parte | Giusta, controllata nello stesso lavoro |

**Hugging Face** accetta la ripresa da metà file (risposta 206). L'impronta SHA-256 sta in `X-Linked-ETag` della prima risposta;
l'`ETag` del server finale è diverso e non è la SHA-256. Il collegamento finale scade dopo circa un'ora: per riprendere bisogna
ripartire dall'indirizzo originale.

**Raccomandazione:**

1. **Via principale: download dentro l'app** con il trasferimento gestito da noi, nella memoria interna. Perdere fino a 3,5 GB
   già scaricati, come può fare `DownloadManager`, non è accettabile.
2. **Seconda via: importare un file già presente**, scelto dall'utente. Si copia nell'app controllando l'impronta, poi si propone
   di eliminare l'originale.
3. Prima di iniziare servono almeno 6 GB liberi per il download e altrettanti, oltre all'originale, per l'importazione.
4. Quando si cambia modello, A.U.R.A. cancella la cache del vecchio: con E4B vecchio era arrivata a 9 GB.

**Non provato:** rete vera (passaggio da Wi-Fi a dati mobili, file intero da 3,5 GB),
limiti di durata del trasferimento gestito.

### P5 - Flutter (2026-12-15)

**Esito: l'app attuale gira su Android e gioca turni veri** con Nano Valutatore ed E4B Attore, usando regole e prompt dell'app.
Provata su una copia in `spike/android/p5/`: il codice dell'app non è cambiato. Build di debug, Pixel 10 Pro in carica.

| | Misura |
|---|---|
| Turno (5 turni, uno non cronometrato) | circa 10-14 s |
| Valutatore (Nano) | 1,3-1,6 s |
| Attore (E4B) | 8,0-12,1 s |
| Caricamento dei modelli | 31 s il primo avvio, poi 4-5 s |
| Memoria libera con i modelli caricati | 3,4 GB |

**Ponte:** un canale Kotlin nostro di circa 80 righe, dietro l'interfaccia `InferenceBridge` già esistente. Non serve un plugin.
Il JSON di Nano, senza vincolo, è stato valido in tutti i turni osservati. L'annullamento di una risposta in corso non è provato.

**Cosa si rompe nell'app attuale:**

| Problema | Rimedio |
|---|---|
| Compilazione: `file_picker` e `audioplayers` chiedono impostazioni opposte con AGP 9 | AGP 8.13 nella prova; risolto il 2027-01-01 con AGP 9.1.1, attivando il compilatore Kotlin per `file_picker` |
| L'avvio cerca cartelle desktop e `llama-server` | Avvio Android separato, con la cartella dati dell'app |
| GPU non visibile a LiteRT-LM | Dichiarare `libOpenCL.so` nel manifesto |
| Il tasto indietro esce dall'app e fa ripetere l'avvio; la partita resta salvata | Indietro = schermata precedente, con conferma in partita |
| Voce assente | File e libreria Android da preparare: lavoro a parte |

Funzionano senza modifiche: grafica, effetti, musica, salvataggio, ripresa della partita, uscita di 8 secondi e rientro.

**Layout da telefono.** Osservazione dell'utente: dopo la risposta la tastiera si riapriva e la copriva. Corretto nella copia:

- la tastiera si apre solo toccando il campo e si chiude all'invio; pulsante di invio e campo su più righe;
- intestazione sotto la barra di stato, con stati dei pilastri leggibili per intero;
- barra in fondo al menu che va a capo; testi che non parlano più di tasti e clic.

**Raccomandazione:** stessa app e stessa grafica, con disposizione da telefono dove serve. Non serve un'interfaccia nuova.
Resta da fare:

1. Impostazioni: togliere finestra, schermo intero, runtime e tasto ESC; una colonna sola.
2. Menu: riquadri più bassi, così le voci stanno in una schermata; etichetta `[CHECKPOINT]` sotto il testo.
3. Testo della risposta mostrato mentre viene scritto: rinviato, perché l'app controlla la risposta intera prima di mostrarla.
4. Primo avvio: schermata di download del modello al posto di quella desktop.
5. Schermo orizzontale: bloccarlo in verticale all'inizio, oppure provarlo.

Le tappe sono nel [piano di lavoro](ANDROID_IMPLEMENTATION_PLAN.md).

**Non provato:** schermo orizzontale, tutorial, manuale, replay, finale di partita, versione di rilascio, telefono senza carica.
Le partite dell'agente sono prove tecniche, non playtest umani.

### P6 - Voce di PANOPTICON (2026-12-15)

Motore di Windows (Kokoro `im_nicola`, pronuncia ed effetti in Dart) con ONNX Runtime 1.32.0 per Android
(`onnxruntime-android-1.32.0.aar`, Maven Central, SHA-256
`8e8dbb412ed4939675a157702f0c1e3621b436a645af7f7244536ac20bfad628`). App separata, compilata in versione di rilascio; sei battute, 65 s
di audio; telefono in carica. Velocità = durata dell'audio diviso tempo di calcolo.

| Modello | Dimensione | Velocità | Esito |
|---|---|---|---|
| `model.onnx`, come su Windows | 326 MB | 2,2 a freddo, 1,2-1,4 a telefono caldo (4 thread) | **scelto**; approvato dall'utente all'ascolto dal telefono |
| `model_fp16.onnx` | 163 MB | 1,0-1,5 | più lento |
| `model_q8f16.onnx` | 86 MB | - | scartato: produce valori non validi |

- **Thread:** quattro; con 2, 3 o 6 è più lento (prove in sequenza, con il telefono via via più caldo).
- **Attesa attiva dei thread** (`session.intra_op.allow_spinning`) disattivata: 1,39-1,40 stabile invece di 1,16-1,48 a telefono caldo.
- **Memoria:** 0,6-0,8 GB in più. Con E4B e voce caricati restano liberi circa 3,1 GB.
- **Con E4B al lavoro nello stesso momento:** E4B non rallenta in modo misurabile; la voce scende a 0,8-1,2 e può fare pause.
- **Venti turni simulati** (E4B risponde, poi la voce parla, senza Nano): tutti completi; il tempo per carattere resta costante, senza pause
  crescenti. Primo suono: mediana 2,8 s, massimo 5,0 s dopo la risposta. Batteria da 37 a 40 gradi.

**Da fare per l'app:** percorso del modello in UTF-8 fuori da Windows; libreria nell'APK; download facoltativo di modello e voce;
prima frase divisa meglio per ridurre l'attesa; voce liberata insieme a E4B quando manca memoria.

**Per la versione di rilascio (A5):** R8 rinomina le classi di LiteRT-LM e l'app si chiude alla prima risposta di E4B. Serve la regola
`-keep class com.google.ai.edge.litertlm.** { *; }`, verificata in questa prova. Gemini Nano in versione di rilascio non è stato provato.

**Non provato:** partita vera con la voce, trenta turni, telefono senza carica, altri telefoni.
