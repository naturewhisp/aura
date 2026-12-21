# Aggiornamenti dell'app: avviso e installazione automatica

Data: 2026-12-21 · Ramo: `feat/aggiornamenti`

## Perché

Chi prova A.U.R.A. oggi non sa che esiste una versione nuova finché non torna sulla pagina di GitHub. I feedback
devono riguardare il codice attuale: l'app deve dire quando c'è una versione nuova e, dove si può, installarla da sola.

## Obiettivi

- Nelle impostazioni, sezione «Aggiornamenti»:
  - **Controlla aggiornamenti** (acceso o spento): se c'è una versione nuova, una riga discreta nel menu principale
    con il link alla sua pagina.
  - **Installa automaticamente** (acceso o spento): solo Windows (installer) e Android, solo con il controllo acceso.
    Su macOS l'opzione non compare.
  - **Link sempre presente** all'ultima versione ufficiale: `https://github.com/naturewhisp/aura/releases/latest`.
    È solo un link: funziona anche con il controllo spento e non contatta nulla finché non lo si apre.
- Valori predefiniti: controllo acceso, installazione automatica spenta. Al primo avvio una riga spiega che A.U.R.A.
  contatterà GitHub una volta al giorno e come disattivarlo.
- L'app installa solo pacchetti elencati in un file firmato con la chiave del catalogo e con impronta corrispondente.

## Non obiettivi

- Aggiornamento automatico su macOS: l'app è nella sandbox, non è firmata da Apple né notarizzata, e non abbiamo un Mac
  per provarla. Su macOS solo avviso e link.
- Aggiornamento automatico della versione ZIP portatile di Windows: solo avviso e link.
- Aggiornamenti dei modelli: hanno già il loro catalogo e il loro percorso.
- Aggiornamenti parziali o differenziali: ogni aggiornamento scarica il pacchetto intero (installer Windows circa 1 GB,
  APK circa 230 MB). Alleggerirli è un lavoro successivo.
- Firma Authenticode di Windows: costa e richiede un'identità verificata.

## Anti-obiettivi (sarebbe un fallimento anche se funzionasse)

- Installare un file non verificato, o una versione più vecchia di quella installata.
- Interrompere una partita: l'installazione parte solo dal menu, mai durante il gioco.
- Far passare un utente da una versione ufficiale a una RC.
- Perdere partite, impostazioni o modelli con l'aggiornamento.
- Contattare la rete con il controllo spento.

## Canali: versioni ufficiali e RC

- **Chi ha una versione ufficiale** vede solo versioni ufficiali più recenti.
- **Chi ha una RC** vede la RC successiva e la versione ufficiale corrispondente o più recente (da `0.7.0-rc.1`:
  `0.7.0-rc.2` e `0.7.0`). Su una RC l'installazione automatica non è disponibile: l'opzione resta visibile ma
  disattivata, con la spiegazione «Non disponibile sulle versioni di prova».
- Le RC, dopo il collaudo in bozza, si pubblicano come **pre-release** (non più lasciate in bozza), così l'app le trova.
  La regola «prima bozza, pubblicazione solo con il sì dell'utente» resta.
- Confronto delle versioni con SemVer 2.0.0, come fa già `ReleaseVersionComparer`: `0.7.0` è più recente di `0.7.0-rc.1`.
- Build di sviluppo (`AURA_APP_VERSION` assente, cioè `unknown`): nessun controllo, solo il link.

## L'elenco firmato degli aggiornamenti

La procedura di rilascio (`release.yml`) produce un nuovo file, `update-manifest.json`, tra i file della versione:

- versione, tipo (`official` o `candidate`), commit sorgente, data;
- per ogni pacchetto installabile (installer Windows, APK): nome, dimensione, SHA-256;
- `keyId` e algoritmo dentro la parte firmata, come per il catalogo dei modelli.

È firmato con la stessa chiave Ed25519 e la stessa canonicalizzazione JCS (RFC 8785) del catalogo dei modelli, e passa da
`tool/verify_release_assets.ps1`. L'app lo verifica con la chiave pubblica che ha già (`BundledCatalogTrustStore`) e scarta:
firma non valida, `keyId` sconosciuto, versione non più recente, canale non ammesso, impronta o dimensione diverse.

L'impronta in `SHA256SUMS` non basta: sta sulla stessa pagina del file e non dimostra nulla da sola.

## Come l'app trova la versione nuova

Al massimo una volta al giorno, all'avvio e a controllo acceso:

1. legge l'elenco delle versioni pubbliche dall'API di GitHub (senza account; il limite di 60 richieste all'ora basta);
2. sceglie la più recente ammessa dal proprio canale;
3. scarica il suo `update-manifest.json` e ne verifica la firma;
4. se è valido, mostra la riga nel menu. Senza installazione automatica finisce qui.

Errori di rete o di verifica non disturbano chi gioca: nessuna riga, e un messaggio nei log senza percorsi né dettagli
interni.

## Installazione automatica

### Android

- Scarica l'APK, ne controlla dimensione e SHA-256, e lo installa con le sessioni di `PackageInstaller` chiedendo
  `USER_ACTION_NOT_REQUIRED`.
- Android lo consente a un'app che aggiorna se stessa e dichiara `UPDATE_PACKAGES_WITHOUT_USER_ACTION`; serve anche
  `REQUEST_INSTALL_PACKAGES`, che l'utente concede una volta. Android può comunque chiedere conferma
  (`STATUS_PENDING_USER_ACTION`): l'app la mostra e non insiste.
- Funziona solo perché tutte le versioni sono firmate con la stessa chiave.

### Windows (installer)

- Scarica l'installer fuori dal browser e lo controlla con l'elenco firmato.
- Dal menu, quando l'utente non sta giocando: avvia l'installer in modalità silenziosa senza passare dalla shell di Windows,
  poi si chiude con `ApplicationShutdownCoordinator` (salva, ferma i `llama-server`, chiude la finestra).
- L'installer oggi si ferma se A.U.R.A. è aperta: in modalità aggiornamento deve invece aspettare che si chiuda (con un tempo
  massimo), aggiornare e riaprire l'app.
- Da verificare su questo PC: che SmartScreen non intervenga e che Defender non scambi l'aggiornatore per una minaccia.

## Tranche

Ogni tranche è un commit a sé con test, analisi e formattazione puliti (AGENTS.md §8).

1. **Elenco firmato e avviso:** `update-manifest.json` nella procedura di rilascio e nella verifica; controllo, impostazioni,
   riga nel menu e link su tutte e tre le piattaforme; regole dei canali.
2. **Installazione automatica su Android**, provata sul Pixel con due versioni di prova firmate con la chiave di sviluppo.
3. **Installazione automatica su Windows**, provata su questo PC con due installer di prova.

### Prove

Il PC Windows e il Pixel dello sviluppatore sono dispositivi di prova: si possono installare, sostituire e disinstallare le
copie di A.U.R.A., modelli compresi. Le prove usano quindi il percorso reale: stesso `AppId` e stessa cartella su Windows,
stesso pacchetto su Android (gli APK firmati con la chiave di sviluppo richiedono prima di disinstallare la copia di rilascio).

## Lasciato a chi costruisce

Testi esatti dell'interfaccia, posizione della riga nel menu, formato preciso dei campi dell'elenco, dove salvare la data
dell'ultimo controllo, tempo massimo di attesa dell'installer.
