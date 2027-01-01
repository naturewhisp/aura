# A.U.R.A. — Release & Distribution Operational Guide

**Documento:** `docs/RELEASE_PROCESS.md`  
**Fase:** 6.9 — GitHub Actions, Draft Releases, Catalog Signing & Distribution  
**Stato:** Guida Operativa di Distribuzione  

---

## 1. Panoramica del Processo di Rilascio

A.U.R.A. utilizza una pipeline di Continuous Integration e Release basata su **GitHub Actions**, **Inno Setup**, **Firma Ed25519 dei cataloghi** e **GitHub Releases**.

La regola fondamentale del processo di rilascio è:

```text
build una sola volta
→ verifiche locali e probe
→ creazione Draft Release & caricamento asset
→ download e collaudo degli stessi byte scaricati
→ pubblicazione manuale della medesima Draft (senza rebuild)
```

Nessuna ricompilazione o rigenerazione dei pacchetti viene eseguita tra la fase di collaudo e la pubblicazione finale.

---

## 2. Architettura dei Workflow GitHub Actions

### 2.1 `ci.yml` — CI Ordinaria
- **Trigger**: Pull Request e push su `main`.
- **Ruolo**: Esegue i gate di qualità primari:
  - Format check (`dart format`, `flutter format`)
  - Analisi statica (`dart analyze`, `flutter analyze`)
  - Unit e Widget test (`dart test`, `flutter test`)
  - Compilazione Flutter Release Windows (`flutter build windows --release`)
  - Validazione dei manifest di runtime e audio asset
- **Permessi**: `contents: read` (nessun accesso a segreti di release o permessi di scrittura).

### 2.2 `release.yml` — Pipeline di Rilascio
- **Trigger**:
  1. Manuale (`workflow_dispatch`) da branch in cui il file è registrato nel branch predefinito.
  2. Push di tag controllato `phase6-release-test-*` (per test pre-merge dal branch `fase6`).
- **Ruolo**: Compila, pacchiizza, firma i cataloghi, valida e crea una **Draft Release** con tutti gli asset allegati.
- **Permessi**: `contents: write` limitato al job di release.

### 2.3 `cleanup-draft-release.yml` — Cleanup Candidate
- **Trigger**: Manuale (`workflow_dispatch`).
- **Ruolo**: Elimina in modo sicuro una candidate Draft Release e il relativo git tag temporaneo dopo verifica di sicurezza fail-closed.

---

## 3. Test della Release dal Branch `fase6` Prima del Merge in `master`

Per via delle limitazioni dell'interfaccia GitHub Actions, il pulsante **Run workflow** (`workflow_dispatch`) nella UI richiede che il file del workflow sia presente sul branch predefinito (`master` o `main`).

Per testare integralmente la pipeline di release **dal branch `fase6` prima del merge su `master`**, è disponibile un trigger temporaneo e controllato via tag di test.

### 3.1 Procedura di Test via Tag `phase6-release-test-*`

1. Assicurarsi di essere sul branch `fase6` e sincronizzati:
   ```bash
   git switch fase6
   git pull
   ```

2. Creare e inviare un tag di test:
   ```bash
   git tag phase6-release-test-0.1.0-rc.1
   git push origin phase6-release-test-0.1.0-rc.1
   ```

3. GitHub Actions avvierà automaticamente il workflow `release.yml` ancorandosi al commit `github.sha` del branch `fase6` con i seguenti vincoli di sicurezza:
   - `release_kind`: `candidate`
   - `channel`: `dev`
   - `draft`: `true`
   - `prerelease`: `true`
   - Release `stable` o `official`: **Strictly Forbidden (Fail-Closed)**

4. Al termine del job, verificare la **Draft Release** creata nella sezione GitHub Releases denominata `A.U.R.A. phase6-release-test-0.1.0-rc.1`.

5. Dopo aver completato i test sui file compilati (ZIP ed Installer), eliminare sia la Draft Release che il tag di test:
   ```bash
   gh release delete phase6-release-test-0.1.0-rc.1 --cleanup-tag
   ```

---

## 4. Guida Operativa all'Avvio di un Rilascio Ordinario (`release.yml`)

Una volta effettuato il merge di Fase 6.9 su `master`:

1. Navigare nella tab **Actions** del repository su GitHub.
2. Selezionare il workflow **Release Pipeline** nella barra laterale sinistra.
3. Cliccare su **Run workflow** e selezionare il branch/tag target.
4. Inserire i parametri richiesti:

| Campo | Tipo | Esempio / Valori | Descrizione |
|---|---|---|---|
| `version` | Text | `0.1.0-rc.1` o `0.1.0` | Versione SemVer esatta (SENZA prefisso `v`). |
| `channel` | Choice | `dev`, `beta`, `stable` | Canale di destinazione del pacchetto. |
| `release_kind` | Choice | `candidate`, `official` | `candidate` per test builds; `official` per release finale. |
| `require_installer` | Boolean | `true` / `false` | Se `true`, richiede la compilazione dell'installer Inno Setup. |

---

## 5. Policy SemVer & Requisiti di Sicurezza (Fail-Closed)

La pipeline rifiuta immediatamente l'esecuzione nei seguenti casi:

1. **Prefisso `v` nell'input `version`**: L'input deve essere es. `0.1.0-rc.1`. Il prefisso `v` viene aggiunto automaticamente al git tag (`v0.1.0-rc.1`).
2. **Release `candidate`**: La versione DEVE contenere un suffisso prerelease (es. `-rc.1`, `-beta.1`, `-dev.1`).
3. **Release `official`**:
   - La versione NON deve contenere suffissi prerelease.
   - Il canale DEVE essere `stable`.
   - `require_installer` DEVE essere `true`.
4. **Canale `beta`**: `require_installer` DEVE essere `true`.

---

## 6. Asset Prodotti nella GitHub Draft Release

Ogni esecuzione con successo del workflow `release.yml` produce i seguenti asset caricati nella Draft Release:

```text
aura-v<version>-win-x64.zip           Archive Portable ZIP
aura_setup_v<version>.exe              Installer Standalone Inno Setup
aura-v<version>-macos-universal.zip    App macOS sperimentale
aura-v<version>-android-arm64.apk      App Android firmata
AURA-<version>-SHA256SUMS.txt          Checksum SHA-256 degli asset di release
release-manifest.json                  Metadata ufficiali di release e tracciabilità
runtime-manifest.json                  Manifest di runtime multi-variante
audio-manifest.json                    Manifest degli asset audio di release
model-manifest.json                    Catalogo dei modelli firmato (Ed25519 envelope)
update-manifest.json                   Elenco firmato dei pacchetti installabili (aggiornamenti)
SBOM.spdx.json                         Software Bill of Materials (SPDX 2.3 JSON)
THIRD_PARTY_NOTICES.txt                Avvisi di terze parti e licenze incluse
```

Nel file `release-manifest.json` vengono registrati:
```json
{
  "sourceCommit": "<github.sha>",
  "sourceRef": "<github.ref>",
  "sourceBranch": "<github.ref_name>"
}
```

### 6.1 `update-manifest.json`

Elenco firmato che l'app legge per sapere se esiste una versione nuova (vedi [specifica degli aggiornamenti](superpowers/specs/2026-12-21-aggiornamenti-design.md)).
Contiene versione, tipo (`official` o `candidate`), commit sorgente, data e, per ogni pacchetto installabile (installer Windows, APK),
nome, dimensione e SHA-256. Lo firma `tool/updates/sign_update_manifest.dart` con la stessa chiave Ed25519 e la stessa canonicalizzazione
JCS del catalogo dei modelli, con `keyId` e algoritmo dentro la parte firmata.

- **Chiave per tipo:** un elenco `official` è valido solo se firmato con `aura-catalog-release-2026-01`; un `candidate` anche con `aura-catalog-development-2026-01`.
- **Cosa verifica `tool/verify_release_assets.ps1`:** firma e trust store (stesso dell'app), versione e tipo uguali a quelli richiesti,
  nome, dimensione e SHA-256 dei pacchetti uguali ai file presenti, e la presenza dell'installer e dell'APK quando sono richiesti.
  Se manca o non torna, il rilascio si ferma.
- **Nome e posizione dell'APK:** chi ha acceso l'installazione automatica scarica da
  `https://github.com/naturewhisp/aura/releases/download/v<version>/<nome nell'elenco firmato>`. L'indirizzo si ricava dall'elenco, non
  dalla pagina. Dopo la firma non si rinomina l'APK, non lo si sostituisce e non si cambia il tag: il download fallirebbe, oppure il file
  verrebbe rifiutato.

---

## 7. Procedura di Collaudo Manuale della Draft Release

Prima di pubblicare una Draft Release, un collaboratore deve eseguire la seguente procedura di collaudo su una macchina target Windows:

1. **Verifica Checksum**:
   - Scaricare `AURA-<version>-SHA256SUMS.txt`, `aura-v<version>-win-x64.zip` e `aura_setup_v<version>.exe`.
   - Verificare gli hash via PowerShell:
     ```powershell
     Get-FileHash -Algorithm SHA256 aura-v<version>-win-x64.zip
     Get-FileHash -Algorithm SHA256 aura_setup_v<version>.exe
     ```
   - Confrontare con i valori presenti in `AURA-<version>-SHA256SUMS.txt`.

2. **Test della Versione Portable (ZIP)**:
   - Estrarre `aura-v<version>-win-x64.zip` in una cartella locale.
   - Avviare `aura_app.exe`.
   - Verificare che il bootstrap rilevi correttamente i runtime bundled (`win-x64-cuda`, `win-x64-vulkan`, `win-x64-cpu-avx2`).
   - Verificare l'assenza di crash e la riproduzione dell'audio di sottofondo.
   - Chiudere l'applicazione e verificare che nessun processo `llama-server.exe` rimanga orfano.

3. **Test dell'Installer Inno Setup (EXE)**:
   - Eseguire `aura_setup_v<version>.exe`.
   - Completare l'installazione guidata.
   - Avviare A.U.R.A. dal collegamento sul Desktop / Menu Start.
   - Verificare il corretto funzionamento.
   - Disinstallare tramite *Impostazioni > App installate* e verificare la pulizia completa.

---

## 8. Pubblicazione della Draft Release (Official / Stable)

Una volta superato il collaudo manuale:

1. Accedere alla sezione **Releases** su GitHub.
2. Individuare la Draft Release creata per la versione target.
3. Cliccare su **Edit draft**.
4. Deselezionare la spunta **Save as draft**.
5. Cliccare su **Publish release**.

> [!IMPORTANT]
> **Nessun Rebuild**: Gli asset pubblicati sono esattamente quelli caricati durante la fase di Draft. Nessuna nuova build o rigenerazione viene eseguita.

### 8.1 Release candidate come pre-release

Una candidate (`-rc.N`) che ha superato il collaudo in bozza si pubblica come **pre-release**: al punto 4 si spunta anche **Set as a pre-release**
(da riga di comando `gh release edit <tag> --draft=false --prerelease`), sempre con il sì esplicito dell'utente. Così non diventa mai
«l'ultima release» di GitHub e il link fisso `releases/latest` continua a indicare l'ultima versione ufficiale. Chi ha una RC vede la RC successiva e la versione ufficiale corrispondente o più recente; chi ha una versione ufficiale non vede mai una RC.

### 8.2 Prima prova dell'aggiornamento automatico su Android

Le RC non si installano mai da sole, quindi una candidate non può provare l'aggiornamento automatico dall'inizio alla fine. La prima prova
reale è tra due versioni **ufficiali** che contengono entrambe questa funzione: si installa la prima, si accende l'opzione e si pubblica la
seconda. Chi ha la `0.7.0` o una versione precedente deve installare a mano la prima versione che la contiene.

- L'app controlla al massimo una volta ogni 24 ore: la versione nuova può comparire il giorno dopo.
- Una versione ufficiale segnata come pre-release su GitHub non viene proposta a chi ha una versione ufficiale.

**Prova prima del rilascio.** Lo stesso percorso si può provare su un telefono collegato al PC, avviando l'app da
[update_probe.dart](../app/tool/update_probe.dart). Il server locale e l'elenco firmato non sono nel repository: vanno preparati a parte.
Servono:

- **Due APK di debug con versioni senza suffisso**, per esempio `0.91.1` e `0.91.2`, e dataset `developer_evaluation`. Con `-dev`, `-beta` o
  `-rc`, o senza `AURA_APP_VERSION`, l'installazione automatica non è disponibile. Il comando con tutti i parametri è all'inizio di
  `update_probe.dart`. Gli APK vanno compilati in debug, perché le altre build rifiutano il server locale, e sullo stesso PC, così hanno
  la stessa firma. Un'A.U.R.A. ufficiale già sul telefono va prima disinstallata: si perdono partite e modelli.
- **Una coppia di chiavi Ed25519 usa e getta.** La pubblica va in `PROBE_PUBLIC_KEY`: senza, l'app non parte. La privata resta fuori dal
  repository.
- **L'elenco firmato della seconda versione**, con l'APK chiamato `aura-v<version>-android-arm64.apk`. Lo crea
  `tool/updates/sign_update_manifest.dart` con `--kind official`, `--key-id aura-catalog-release-2026-01` e la chiave privata usa e getta.
- **Un server locale** su `127.0.0.1:8765` che risponda agli stessi percorsi di GitHub: `/repos/naturewhisp/aura/releases` per l'elenco delle
  versioni e `/naturewhisp/aura/releases/download/v<version>/<file>` per elenco firmato e APK. Per provare la ripresa deve accettare `Range`.
  Nell'elenco delle versioni gli indirizzi (`html_url`, `browser_download_url`) restano quelli `https` di GitHub: l'app rifiuta gli altri,
  ed è l'app di prova a inoltrare le richieste al server locale.
- **Il collegamento** `adb reverse tcp:8765 tcp:8765` e il Wi-Fi acceso: l'aggiornamento si scarica solo con una rete non a consumo.

### 8.3 Prova dell'aggiornamento automatico su Windows

Come su Android, le RC non si installano da sole: il percorso completo si prova prima del rilascio con due versioni di prova sullo stesso
PC, avviate da [update_probe_windows.dart](../app/tool/update_probe_windows.dart). Server locale, chiavi ed elenco firmato non sono nel
repository: vanno preparati a parte. **La prova sostituisce la copia di A.U.R.A. installata** (stesso `AppId`, stessa cartella, stessi
salvataggi e impostazioni): alla fine va rimessa una versione pubblicata, con un download di circa 1 GB.

Che cosa preparare:

- **Due build senza suffisso**, per esempio `0.91.1` e `0.91.2`, con dataset `developer_evaluation`. Il comando con tutti i parametri è
  all'inizio di `update_probe_windows.dart`.
- **Una coppia di chiavi Ed25519 usa e getta.** La pubblica va in `PROBE_PUBLIC_KEY`; la privata resta fuori dal repository.
- **Il contenuto del pacchetto** di ciascuna versione: ciò che produce Flutter (senza eventuali `runtime/` e `speech/` rimaste nella
  cartella di build) più runtime, voce, audio, manifest e licenze presi da una copia installata, così la dimensione è quella vera.
- **Due installer** compilati con `ISCC.exe /DMyAppVersion=<versione> /DSourceDir=<cartella> /DOutputDir=<cartella>` su
  [aura_installer.iss](../tool/aura_installer.iss). Si installa a mano il primo.
- **L'elenco firmato della seconda versione**, creato con [sign_update_manifest.dart](../tool/updates/sign_update_manifest.dart). La
  cartella indicata da `--release-dir` contiene l'installer della seconda versione:

  ```powershell
  dart run tool/updates/sign_update_manifest.dart --version <versione> --kind official --commit <SHA> --release-dir <cartella> --out <cartella>/update-manifest.json --key-id aura-catalog-release-2026-01 --key-file <privata usa e getta>
  ```

  Le variabili d'ambiente `CATALOG_SIGNING_*` vanno tolte: la chiave privata presa dall'ambiente ha la precedenza su `--key-file`.
- **Un server locale** su `127.0.0.1:8765` con gli stessi percorsi descritti al §8.2 (l'installer si chiama `aura_setup_v<version>.exe`). Deve
  accettare `Range` e `If-Range` e dare un ETag forte. Conviene che registri le richieste e che si possa limitarne la velocità.

Poi si accende «Installa automaticamente» e si aspetta il conto alla rovescia nel menu. La data dell'ultimo controllo sta nelle
impostazioni: se la copia sostituita ha controllato nelle ultime 24 ore, la versione di prova non controlla subito.

Casi da provare, con l'esito della prova del 2026-12-22:

| Caso | Esito |
|---|---|
| Aggiornamento 0.91.1 -> 0.91.2 | copia in 52-54 s, app riaperta da sola; partita salvata identica, 135 replay, modelli intatti, una sola voce in «App installate», installer eliminato |
| Rete interrotta al 25% | in attesa, ripresa da sola con `Range` dal byte esatto (206) |
| App aperta a mano durante la copia | non parte; si riapre solo la nuova |
| File della cartella bloccato oltre 60 s | nulla copiato, app riaperta alla vecchia versione, [RIPROVA], nessun nuovo tentativo da solo; poi installata senza riscaricare |
| Un byte dell'installer cambiato | non avviato, file eliminato, [RIPROVA] |
| `Zone.Identifier` e Defender | assente; nessuna minaccia, nessuna finestra di avviso |

Per le ultime due righe: `Get-Item <installer> -Stream *` e `MpCmdRun.exe -Scan -ScanType 3 -File <installer>`. Se Defender interviene non si
aggiungono esclusioni: se ne parla prima.

Non ancora verificato: PC spento durante la copia, Controllo intelligente delle app attivo, una vera release firmata dalla CI.

Il solo installer, senza toccare la copia vera, si prova con [installer_update_test.ps1](../tool/tests/installer_update_test.ps1), che usa
`AppId`, mutex e cartelle propri.

---

## 9. Procedura di Cleanup Candidate (`cleanup-draft-release.yml`)

Se una candidate release non supera i test o deve essere sostituita:

1. Navigare nella tab **Actions** > **Cleanup Draft Release**.
2. Cliccare su **Run workflow**.
3. Inserire:
   - `tag`: Il tag della release da eliminare (es. `v0.1.0-rc.1` o `phase6-release-test-0.1.0-rc.1`).
   - `confirm_string`: La stringa di conferma esatta: `DELETE-<tag>`.
4. Il workflow verificherà che la release sia effettivamente in stato **Draft** prima di procedere all'eliminazione della release e del tag.

---

## 10. Configurazione Secret ed Environment GitHub

Per la firma dei cataloghi di produzione e la gestione dei ruoli, sono previsti due Environment su GitHub:

1. `release-candidate`: Per release candidate e test automatizzati.
2. `release`: Per le release ufficiali (protetto con approvazione manuale dei reviewer).

### Secret di Repository / Environment:
- `CATALOG_SIGNING_PRIVATE_KEY`: Chiave privata hex Ed25519 per la firma dei cataloghi di produzione.
- `CATALOG_SIGNING_KEY_ID`: ID simbolico della chiave (es. `aura-catalog-production-2026-v1`).

---

## 11. Assenza dei Modelli nei Pacchetti

I pacchetti di distribuzione ufficiali di A.U.R.A. **NON includono file di modello GGUF** per mantenere il payload distribuibile ridotto (< 150 MB).

Alla prima esecuzione dell'applicazione, la procedura di prima installazione guida l'utente nel download verificato del modello tramite il catalogo firmato `model-manifest.json`.

---

## 12. APK Android

`release.yml` costruisce l'APK in un job senza segreti (`build-android`) e lo firma nel job di release. Gradle non vede mai la chiave.
Senza i segreti Android la procedura si ferma.

### 12.1 La chiave

La crea e la custodisce il proprietario del progetto, una volta sola, con PowerShell 7:

```powershell
pwsh -File tool/android/create_release_key.ps1 -GitHubSecrets
```

- La chiave resta in `.aura-android/aura-release.p12` nella cartella dell'utente. La password non viene salvata sul PC.
- `-GitHubSecrets` copia entrambe in `ANDROID_KEYSTORE_BASE64` e `ANDROID_KEY_PASSWORD`, negli ambienti `release-candidate` e `release`.
- `tool/android/release-certificate.sha256` contiene solo l'impronta pubblica e va versionato: la procedura rifiuta ogni altra firma.
- Servono due copie della chiave e della password in posti diversi. Persa la chiave, nessun aggiornamento si installa sopra l'app già
  distribuita.

### 12.2 Versioni

Android vuole un numero sempre crescente, ricavato dalla versione: `0.7.0-dev.1` vale 70001, `0.7.0-beta.1` 70031, `0.7.0-rc.1` 70061 e
`0.7.0` 70099. Sono ammessi solo i suffissi `dev`, `beta` e `rc`, da 1 a 29.

### 12.3 Provare un APK sul PC

```powershell
pwsh -File tool/android/build_release_apk.ps1 -Version 0.7.0-dev.1 -OutFile build/android/da-firmare.apk
```

```powershell
pwsh -File tool/android/sign_release_apk.ps1 -Version 0.7.0-dev.1 -InFile build/android/da-firmare.apk -OutFile build/android/aura.apk
```

Dopo ogni aggiornamento di AGP, Gradle o delle librerie Android, avviare su un telefono proprio questo APK: gli errori di R8 (per esempio
la chiusura all'avvio) non compaiono nella build di sviluppo né nella CI.

Le partite giocate con queste build non contano come playtest umani: `human_playtest` vale solo nei pacchetti della procedura.

### 12.4 Registrazione presso Google

Google sta estendendo la verifica degli sviluppatori alle app distribuite fuori dal Play Store (nel mondo dal 2027). Servono il nome
`io.github.naturewhisp.aura` e l'impronta della chiave, nella Play Console o tramite la Android Developer Console API.

Google non documenta un modo per annullare la registrazione: si fa solo a chiave definitiva e copie di riserva fatte, con il sì
esplicito del proprietario. Le credenziali OAuth restano fuori dal repository.
