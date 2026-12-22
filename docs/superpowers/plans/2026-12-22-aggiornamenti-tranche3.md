# Aggiornamenti, tranche 3 (installazione automatica su Windows) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Su Windows, chi ha installato una versione ufficiale con l'installer e accende «Installa automaticamente» riceve la versione
ufficiale nuova da solo: l'app la scarica, la controlla con l'elenco firmato, si chiude dal menu, si aggiorna e si riapre.

**Architecture:** Le decisioni restano in `UpdateInstallController`, già in uso su Android. Questa tranche aggiunge un `UpdateInstaller`
per Windows: un magazzino nel core scarica e verifica l'installer, l'app lo avvia senza shell e si chiude. L'installer Inno Setup riceve
una modalità aggiornamento: aspetta che l'app si chiuda, controlla che nessun file sia bloccato, aggiorna e riapre l'app.

**Tech Stack:** Dart 3, Flutter, `dart:ffi` (`kernel32`), C++ (runner), Inno Setup 6.7 (Pascal Script), PowerShell 7.

**Spec:** [docs/superpowers/specs/2026-12-21-aggiornamenti-design.md](../specs/2026-12-21-aggiornamenti-design.md)

## Fatti verificati il 2026-12-22

Provati su questo PC con piccoli installer di prova (`AppId` diverso, nessuna voce nel registro):

- Un processo Dart può avviare l'installer con `ProcessStartMode.detached` e uscire: l'installer prosegue. Nessun avviso di Windows.
- `InitializeSetup` viene prima del controllo di `AppMutex`: se aspetta lì, `AppMutex` può restare com'è.
- **Un file bloccato lascia l'installazione a metà:** dopo 4 tentativi l'installer rinuncia (codice 5) e i file già sostituiti restano
  nuovi, gli altri vecchi. Il ripristino di Inno Setup non rimette quelli sovrascritti.
- Aprire ogni file in modo esclusivo dentro `PrepareToInstall` trova anche un `.exe` in esecuzione; rinunciando lì non cambia nulla
  (codice 7). La copia installata ha 217 file.
- `DeinitializeSetup` viene eseguita anche dopo una rinuncia o un errore: da lì si può sempre riaprire l'app.

Letti dal codice e da GitHub:

- La 0.7.0 pubblicata non ha `update-manifest.json`. La prima versione con questa funzione si installa a mano; la prova sul campo è
  l'aggiornamento successivo.
- `aura_setup_v0.7.0.exe` è 1.033.437.785 byte; GitHub espone `Accept-Ranges: bytes` ed ETag forte, quindi il download può riprendere.
- `DefaultArtifactDownloadEngine` riprende da metà, ma `getAvailableFreeSpace` restituisce sempre `null` e il client segue i redirect
  da solo. La sua cartella `staging` predefinita contiene anche modelli GGUF dell'utente.
- `FirstRunModelSetupScreen` annulla il download del modello quando si chiude: con il menu in vista non ce n'è mai uno in corso.
- La copia installata contiene `unins000.exe`, lo ZIP portatile no.

## Global Constraints

- Ramo `feat/aggiornamenti-windows` da `origin/main` aggiornato; un commit per task. Prima di ogni commit: `dart format --output=none
  --set-exit-if-changed` sui file toccati, `dart analyze --fatal-infos` (radice), `flutter analyze --fatal-infos` (`app/`), test
  interessati verdi (AGENTS.md §8).
- Commenti e testi d'interfaccia in italiano; testi nativi (C++, `.iss`) solo ASCII. Nei test solo gli entrypoint pubblici di
  `aura_core`. Niente `Future.delayed`, niente rete.
- «Installa automaticamente» è spenta per impostazione predefinita e agisce solo con il controllo acceso. Su una RC installata è
  visibile ma disattivata, con «Non disponibile sulle versioni di prova». Sullo ZIP portatile e su macOS non compare.
- Si avvia solo un file la cui dimensione e SHA-256 coincidono con l'elenco firmato, ricalcolati subito prima dell'avvio.
- L'installer si avvia senza shell (`runInShell: false`). L'app si chiude solo passando da `ApplicationShutdownCoordinator`.
- `AppId`, cartella e nome `AURA_APPLICATION_SINGLE_INSTANCE_MUTEX` non cambiano. L'installazione manuale si comporta come oggi.
- L'app vecchia avvia l'installer nuovo: parametri e nome del secondo mutex (Task 1) sono un contratto tra versioni e non si cambiano.
- File solo in `%LOCALAPPDATA%\AURA\updates`. **Mai** leggere, scrivere o pulire `%LOCALAPPDATA%\AURA\staging`.
- Messaggi, log ed errori senza percorsi, URL o `toString()` di eccezioni. Nessuna variabile o ramo di prova nel codice di produzione.
- Ogni download da Internet richiede il sì dell'utente. Le prove usano file costruiti sul PC.

## Review Focus

1. **Un file di A.U.R.A. è ancora bloccato (antivirus, `llama-server` rimasto aperto):** non cambia nessun file, l'app si riapre e propone di riprovare. Test in Task 1.
2. **L'utente riapre A.U.R.A. dal collegamento mentre l'installer lavora:** l'app non parte sopra i file a metà. Test in Task 1.
3. **La rete cade o il PC va in sospensione a metà download (1 GB):** riprende da solo dal punto raggiunto, senza dare errore. Test in Task 2.
4. **L'aggiornamento non riesce:** l'app riaperta non ci riprova da sola a ogni avvio. Test in Task 3.
5. **L'antivirus elimina o ferma l'installer appena avviato:** A.U.R.A. resta aperta e lo segnala, invece di sparire. Test in Task 3.

---

### Task 1: Installer in modalità aggiornamento

Prima il rischio: se l'installer non può aspettare, aggiornare e riaprire in sicurezza, ci si ferma e se ne parla con l'utente.

**Files:**
- Modify: `tool/aura_installer.iss`
- Modify: `app/windows/runner/main.cpp`
- Create: `tool/tests/installer_update_test.ps1`, `tool/tests/installer_stub.dart` (finta `aura_app.exe`: annota gli argomenti ricevuti;
  con `--hold <mutex> <secondi>` tiene il mutex e poi esce)

**Interfaces:**
- Produces, contratto tra versioni:
  - parametri: `/SILENT /SUPPRESSMSGBOXES /NOCANCEL /NORESTART /SP- /AURAUPDATE=1 /DIR=<cartella dell'app> /LOG=<file>`
  - mutex `AURA_UPDATE_IN_PROGRESS_MUTEX`: esiste da quando l'installer è partito fino alla sua uscita
  - l'app viene riaperta con l'argomento `--after-update`

`/SILENT` e non `/VERYSILENT`: resta visibile l'avanzamento, altrimenti A.U.R.A. sembra sparita. `/NOCANCEL` perché annullare a metà
lascerebbe file mescolati.

- [ ] **Step 1: Scrivere la prova `installer_update_test.ps1`**

Compila due volte `aura_installer.iss` con ISCC e `/DMyAppId=`, `/DMyAppMutex=`, `/DUpdateMutex=`, `/DSourceDir=`, `/DOutputDir=` di prova
(cartella temporanea, contenuto minimo), così non tocca mai la copia vera. Esce con 1 al primo caso fallito. Casi, in parallelo dove
usano mutex e cartelle distinti, durata totale entro un minuto:

| Caso | Atteso |
|---|---|
| app aperta che si chiude dopo 4 s | file nuovi; app riaperta con `--after-update` |
| app che non si chiude (`/AURAWAIT=3`) | nessun file cambiato; app non riaperta; codice diverso da 0 |
| un file tenuto aperto oltre l'attesa (`/AURAWAIT=3`) | **tutti** i file identici a prima; app riaperta |
| un file liberato dopo 2 s | file nuovi; app riaperta |
| cartella con spazi | file nuovi nella stessa cartella |
| senza `/AURAUPDATE` e app aperta | si ferma come oggi; `UpdateMutex` mai creato |

- [ ] **Step 2: Eseguirla e vederla fallire**

Run: `pwsh -NoProfile -File tool/tests/installer_update_test.ps1`
Expected: FAIL sul primo caso (oggi l'installer si ferma se l'app è aperta)

- [ ] **Step 3: Implementare in `aura_installer.iss`**

- I cinque valori sopra diventano `#ifndef` con i valori attuali come predefiniti; `UpdateMutex` = `AURA_UPDATE_IN_PROGRESS_MUTEX`.
- `function IsUpdate(): Boolean` legge `{param:AURAUPDATE|0}`; `{param:AURAWAIT|60}` è l'attesa massima in secondi, per ciascuna fase.
- `InitializeSetup`: in aggiornamento crea `UpdateMutex`, poi aspetta (passi di 200 ms) che `MyAppMutex` si liberi; scaduto il tempo
  restituisce `False` senza finestre. Altrimenti resta il codice attuale.
- `PrepareToInstall`: in aggiornamento aspetta che `FirstLockedFile(ExpandConstant('{app}'))` sia vuoto; scaduto il tempo restituisce
  un testo non vuoto, che ferma tutto prima della copia. `function FirstLockedFile(Dir: String): String` è ricorsiva e apre ogni file
  con `TFileStream.Create(Path, fmOpenReadWrite or fmShareExclusive)`.
- `DeinitializeSetup`: in aggiornamento, se `MyAppMutex` è libero ed esiste l'eseguibile in `{param:DIR}`, lo avvia con `--after-update`
  (`ewNoWait`). Usare `{param:DIR}`, non `{app}`, che non è definita se `InitializeSetup` ha rinunciato.
- `CurUninstallStepChanged`: elimina sempre `{localappdata}\AURA\updates`, anche in modalità silenziosa; prima del controllo
  `UninstallSilent()`.

- [ ] **Step 4: Eseguire la prova e vederla passare**

Run: come lo Step 2. Expected: sei casi `OK`, codice 0.

- [ ] **Step 5: Guardia in `main.cpp`**

All'inizio di `wWinMain`, prima del mutex di istanza singola: se `OpenMutexW(SYNCHRONIZE, FALSE, L"AURA_UPDATE_IN_PROGRESS_MUTEX")`
riesce e `command_line` non contiene `--after-update`, uscire subito con `EXIT_SUCCESS`. Nessuna finestra: terrebbe bloccati i file da
sostituire. L'avanzamento dell'installer è già visibile.

- [ ] **Step 6: Provare la guardia sulla build vera**

Run: `flutter build windows --debug` in `app/`; poi, con il mutex creato da PowerShell
(`[Threading.Mutex]::new($false,'AURA_UPDATE_IN_PROGRESS_MUTEX')`), avviare `aura_app.exe` senza e con `--after-update`.
Expected: senza argomento esce con 0 in meno di un secondo; con l'argomento la finestra si apre (poi chiuderla).

- [ ] **Step 7: Commit** `feat(installer): modalita' aggiornamento che aspetta, controlla i file e riapre l'app`

---

### Task 2: Magazzino degli aggiornamenti nel core

**Files:**
- Create: `lib/src/updates/update_package_store.dart` (esportato da `lib/aura_core.dart`)
- Create: `lib/src/updates/free_disk_space.dart` (`GetDiskFreeSpaceExW` via FFI, come `cpu_feature_detector.dart`)
- Test: `test/updates/update_package_store_test.dart`

**Interfaces:**
- Consumes: `UpdatePackage`, `isAllowedUpdateUri`, `DefaultArtifactDownloadEngine`, `ProvisioningPathResolver`.
- Produces:
  - `int? freeDiskSpace(String directory)`: `null` se non si può sapere o fuori da Windows
  - `enum UpdatePackageState { absent, waiting, downloading, verifying, ready, failed }`
  - `enum UpdatePackageFailure { download, corrupt, noSpace }`
  - `final class UpdatePackageStatus { final UpdatePackageState state; final int bytes; final UpdatePackageFailure? failure; final int missingBytes; }`
  - `final class UpdatePackageStore`
    - `UpdatePackageStore({required String directory, http.Client? client, int? Function(String) freeSpace = freeDiskSpace, Future<void> Function(Duration)? wait})`
    - `static const int installReserveBytes = 3000000000;` (la copia installata è circa 2,7 GB)
    - `static const Duration retryDelay = Duration(seconds: 30);`
    - `Future<UpdatePackageStatus> status(UpdatePackage package)`
    - `Future<void> download(Uri url, UpdatePackage package)`: ritorna a download avviato; non fa nulla se è già in corso o pronto
    - `Future<void> cancel()`: aspetta l'arresto e conserva la parte scaricata
    - `Future<bool> verify(UpdatePackage package)`: ricalcola dimensione e SHA-256; se non coincidono elimina il file
    - `String pathOf(UpdatePackage package)`
    - `Future<void> discard({String? keepFileName})`: elimina il resto della cartella, parte scaricata compresa
    - `Future<void> close()`

Scelte: il motore riceve un `ProvisioningPathResolver` con radice in `directory`, quindi la parte scaricata sta in
`<directory>\staging`, mai nella cartella dei modelli; `operationId` è il nome del file. Il file prende il nome definitivo solo dopo la
verifica. L'impronta si calcola con `Isolate.run`, perché 1 GB bloccherebbe la grafica. Il client imposta `followRedirects = false`,
così i redirect li controlla il motore (mai verso `http`).

- [ ] **Step 1: Scrivere i test** (`MockClient.streaming` di `package:http/testing.dart`, cartelle temporanee, `wait` finto)

  - `scarica, verifica e diventa pronto`: `state == ready`, `bytes == sizeBytes`, contenuto di `pathOf` uguale all'atteso
  - `rete caduta a metà: aspetta 30 secondi e riprende dal punto raggiunto`: durante l'attesa `state == waiting`; la seconda richiesta ha
    `Range: bytes=<n>-` e `If-Range`; alla fine `ready`
  - `riprende dopo la chiusura dell'app`: nuova istanza sulla stessa cartella, stessa intestazione `Range`
  - `404: fallisce senza riprovare`: `failure == download`, `wait` mai chiamato
  - `impronta diversa: file eliminato`: `failure == corrupt`, nessun file con il nome definitivo
  - `spazio insufficiente: nessuna richiesta di rete`: `failure == noSpace`, `missingBytes == sizeBytes + 3000000000 - libero`; lo stesso
    `missingBytes` si legge da `status` anche prima di `download`
  - `spazio sconosciuto: scarica comunque`
  - `redirect verso http rifiutato` e `indirizzo non https rifiutato`: `failure == download`
  - `cancel conserva la parte scaricata`, `verify falso ed elimina se un byte cambia dopo la verifica`
  - `discard conserva solo il file indicato e la sua parte`
  - `discard non tocca le cartelle vicine`: con `AURA\staging\modello.gguf` accanto ad `AURA\updates`, il modello resta
  - `freeDiskSpace` su Windows restituisce un valore positivo per la cartella temporanea e `null` per un'unità inesistente

- [ ] **Step 2: Eseguirli e vederli fallire** — Run: `dart test test/updates/update_package_store_test.dart`. Expected: errore di
  compilazione, `UpdatePackageStore` non definita
- [ ] **Step 3: Implementare i due file**
- [ ] **Step 4: Eseguirli e vederli passare**, poi `dart test test/updates test/provisioning`. Expected: tutti superati
- [ ] **Step 5: Commit** `feat(aggiornamenti): download verificato dell'installer con ripresa`

---

### Task 3: Installatore per Windows

**Files:**
- Create: `app/lib/src/platform/windows/windows_update_installer.dart`
- Create: `app/lib/src/platform/windows/named_mutex.dart` (`bool namedMutexExists(String name)`, `OpenMutexW` via FFI)
- Modify: `app/lib/src/updates/update_installer.dart` (nuovo codice d'errore)
- Modify: `app/lib/src/updates/update_install_controller.dart` (`_inspect`)
- Test: `app/test/windows_update_installer_test.dart`, `app/test/update_install_controller_test.dart`

**Interfaces:**
- Consumes: `UpdatePackageStore` (Task 2); parametri e mutex del Task 1.
- Produces:
  - `UpdateInstallError.notInstalled = 'notInstalled'`: installazione avviata in un avvio precedente e non riuscita
  - `final class WindowsUpdateInstaller implements UpdateInstaller`
    - `WindowsUpdateInstaller({required UpdatePackageStore store, required String updatesDirectory, required String installDirectory, required Future<void> Function() requestExit, Future<void> Function(String executable, List<String> arguments)? launch, bool Function(String)? mutexExists, Future<void> Function(Duration)? wait})`
    - `static const Duration startTimeout = Duration(minutes: 2);` (Defender può controllare 1 GB prima di lasciarlo partire)
    - `static WindowsUpdateInstaller? forThisCopy({required Future<void> Function() requestExit})`: `null` se accanto all'eseguibile
      manca `unins000.exe` (ZIP portatile, sviluppo) o se manca `LOCALAPPDATA`
    - `static bool isInstalledCopy(String installDirectory)`: la regola di `unins000.exe`, usata da `forThisCopy`

Regole:
- `platform` è `windowsInstaller`; `canInstall` è sempre `true`; `requestPermission` non fa nulla; `busy`, `needsConfirmation` e
  `waitsFor` non si usano su Windows.
- Cartelle: il magazzino usa `updates\package`; segnaposto e log stanno in `updates`, fuori dalla sua pulizia.
- `install`: `store.verify` → controllo dello spazio (`installReserveBytes`) → segnaposto `installing.json` (`fileName`, `sha256`) scritto
  su disco → avvio → attesa di `AURA_UPDATE_IN_PROGRESS_MUTEX` (ogni 200 ms, al massimo `startTimeout`) → `requestExit`. Durante tutto
  questo `status` è `installing`.
- Se l'avvio fallisce o il mutex non compare: niente `requestExit`, segnaposto rimosso, errore `blocked`. File alterato: `modelCorrupt`.
- `status`: con un segnaposto dello stesso file, lasciato da un avvio precedente, restituisce `failed` con `notInstalled`. `download` e
  `install` lo rimuovono; `discard(keepFileName:)` lo conserva solo se è di quel file. Segnaposto illeggibile: ignorato ed eliminato.
- Il log dell'installer va in `updates\install.log`, solo sul PC.

- [ ] **Step 1: Scrivere i test**

`windows_update_installer_test.dart`:
  - `avvia l'installer con i parametri del contratto`: lista degli argomenti esattamente uguale a quella del Task 1, con `/DIR=` della
    cartella con spazi in un solo elemento
  - `chiude l'app solo quando l'installer è partito`: `requestExit` non chiamato finché `mutexExists` è falso, chiamato una volta dopo
  - `installer eliminato o fermato dall'antivirus: l'app resta aperta`: `blocked`, `requestExit` mai chiamato, nessun segnaposto
  - `avvio rifiutato da Windows` (`launch` lancia `ProcessException`): come sopra
  - `file alterato dopo il download: non si avvia`: `modelCorrupt`, `launch` mai chiamato
  - `spazio finito prima di installare`: `noSpace`, `launch` mai chiamato
  - `segnaposto di un avvio precedente: notInstalled`; dopo `download` torna `ready` senza richieste di rete
  - `segnaposto illeggibile ignorato`; `copia portatile riconosciuta`: `isInstalledCopy` falso senza `unins000.exe`, vero con

`update_install_controller_test.dart`:
  - `installazione non riuscita: al riavvio non riprova da sola`: con `notInstalled`, nessun `download` né `install`,
    `canRetry == true`, versione registrata come saltata
  - `installazione non riuscita: installNow riprova`

- [ ] **Step 2: Eseguirli e vederli fallire** — Run in `app/`: `flutter test test/windows_update_installer_test.dart
  test/update_install_controller_test.dart`. Expected: errore di compilazione, `WindowsUpdateInstaller` non definita
- [ ] **Step 3: Implementare.** In `_inspect` il caso oggi riservato a `declined` vale anche per `notInstalled` e conserva il codice ricevuto
- [ ] **Step 4: Eseguirli e vederli passare**, compresi tutti i test esistenti del controller
- [ ] **Step 5: Commit** `feat(aggiornamenti): installatore per Windows`

---

### Task 4: Collegamento nell'app e testi

**Files:**
- Create: `app/lib/src/platform/desktop_app.dart`: `AuraApp createDesktopApp({UpdateChecker? updateChecker, UpdateManifestVerifier? updateVerifier, UpdateInstaller? updateInstaller})`,
  come `createAndroidApp`; compone l'app, crea la regia se c'è un installatore e la libera alla chiusura del notifier. I parametri
  servono all'entrypoint di prova (Task 5)
- Modify: `app/lib/main.dart` (usa `createDesktopApp`; commento di `updateInstall`)
- Modify: `app/lib/src/screens/boot_menu_screen.dart` (`_buildAutoInstallSetting`)
- Modify: `app/lib/src/widgets/update_install_line.dart` (`_reason`)
- Test: `app/test/boot_menu_updates_test.dart`

**Interfaces:**
- Consumes: `WindowsUpdateInstaller.forThisCopy` (Task 3), `UpdateInstallController`.
- `requestExit` è `ServicesBinding.instance.exitApplication(AppExitType.cancelable)`, che passa da `didRequestAppExit` e quindi dal
  coordinatore: salva, ferma i `llama-server`, chiude la finestra.
- I testi dipendono da `UpdateInstaller.platform`, esposto dal controller come `UpdatePackagePlatform get platform`, mai da `Platform.isWindows`.

Testi esatti per Windows:
- opzione: «Scarica la versione ufficiale nuova (circa 1 GB) e la installa dal menu, mai durante una partita»
- `blocked`: «BLOCCATO DA WINDOWS O DALL'ANTIVIRUS»
- `notInstalled`: nessun motivo aggiuntivo, resta «AGGIORNAMENTO NON INSTALLATO» con [RIPROVA] e [APRI PAGINA]

- [ ] **Step 1: Scrivere i test**: i tre testi con piattaforma Windows; quelli Android invariati; accendere l'opzione su Windows non apre
  `InstallPermissionDialog`; RC installata: opzione disattivata con «Non disponibile sulle versioni di prova»; senza regia (ZIP, macOS)
  l'opzione non compare e resta il link alla pagina
- [ ] **Step 2: Eseguirli e vederli fallire** — Run in `app/`: `flutter test test/boot_menu_updates_test.dart`. Expected: FAIL, si legge
  «circa 230 MB»
- [ ] **Step 3: Implementare**
- [ ] **Step 4: Suite complete**, in parallelo: `dart test` nella radice e `flutter test` in `app/`. Expected: tutto superato
- [ ] **Step 5: Commit** `feat(app): installazione automatica degli aggiornamenti su Windows`

---

### Task 5: Prova reale su questo PC e documenti

**Files:**
- Create: `app/tool/update_probe_windows.dart` (app vera, chiave pubblica usa e getta, client che porta `github.com` su `127.0.0.1:8765`;
  riusa `probeUri` e `probeVerifier` di `update_probe.dart`, spostati in `app/tool/update_probe_common.dart`)
- Modify: `app/pubspec.yaml` (`http` tra le `dev_dependencies`, se serve all'entrypoint)
- Modify: `docs/RELEASE_PROCESS.md` (§8.3, prova su Windows), `ARCHITECTURE.md` (tranche 3, dopo la tranche 2),
  `docs/phase6/WINDOWS_INSTALLER_AND_UPDATE_SPEC.md` (§6.1, §7.3)

- [ ] **Step 1: Preparare** due versioni `0.91.1` e `0.91.2` con lo stesso `AppId` e la stessa cartella della copia installata, runtime e
  voce veri (dimensione reale), elenco `official` firmato con la chiave usa e getta, server locale con supporto `Range`. Compilazioni in
  secondo piano. Nessun download da Internet.
- [ ] **Step 2: Percorso completo.** Installare la 0.91.1, accendere l'opzione, aspettare il conto alla rovescia.
  Expected: l'app si chiude, si vede l'avanzamento, l'app si riapre da sola alla 0.91.2; partita salvata, impostazioni e modelli
  invariati; nessun `llama-server` rimasto; installer eliminato da `updates`; una sola voce in «App installate». Annotare i tempi.
- [ ] **Step 3: Casi contrari, sulla copia vera**
  - server spento a metà download e riacceso: riprende (il registro del server mostra `Range`)
  - `aura_app.exe` avviata a mano durante la copia: non parte
  - un file della cartella tenuto aperto oltre 60 secondi: versione invariata, app riaperta, [RIPROVA]; riavviando non riprova da sola
  - un byte dell'installer cambiato dopo il download: non si avvia
- [ ] **Step 4: SmartScreen e Defender.** `Get-Item <installer> -Stream *` non deve mostrare `Zone.Identifier`; scansione con
  `MpCmdRun.exe -Scan -ScanType 3 -File <installer>`. Expected: nessuna minaccia, nessuna finestra di avviso durante lo Step 2. Se
  Defender interviene, fermarsi e parlarne con l'utente: non aggiungere esclusioni.
- [ ] **Step 5: Documenti.** Contratto dei parametri, flusso, limiti: Windows non distingue le reti a consumo; con Controllo intelligente
  delle app attivo gli installer non firmati sono bloccati; se il PC si spegne durante la copia, l'installer va rieseguito a mano; dalla
  0.7.0 si passa a mano.
- [ ] **Step 6: Controlli finali.** `tool/run_ci_tests.ps1` e `tool/tests/installer_update_test.ps1`. Expected: tutto superato
- [ ] **Step 7: Commit** `docs(aggiornamenti): prova su Windows e contratto dell'installer`

Alla fine sul PC resta la 0.91.2 di prova. Rimettere una versione pubblicata richiede un download di circa 1 GB: chiederlo all'utente.
