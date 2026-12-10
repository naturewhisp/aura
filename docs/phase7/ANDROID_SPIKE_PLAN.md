# Fase 7 - Android: prove tecniche preliminari

| | |
|---|---|
| Stato | Da iniziare |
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

Nessuna prova eseguita.
