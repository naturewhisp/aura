# Aggiornamenti, tranche 2 (installazione automatica su Android) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Su Android, chi ha una versione ufficiale e accende «Installa automaticamente» riceve la versione ufficiale nuova da solo:
l'app scarica l'APK, lo controlla con l'elenco firmato e lo installa dal menu, mai durante una partita.

**Architecture:** Il download riusa `ModelDownloader`/`ModelDownloadService` (riprende da metà, continua in secondo piano) con una
cartella separata. L'installazione è una sessione di `PackageInstaller` dietro il canale `aura/update`. Le decisioni (quando scaricare,
conto alla rovescia, cosa fare dopo un rifiuto) stanno in Dart, in `UpdateInstallController`, dietro l'interfaccia `UpdateInstaller`
che la tranche 3 implementerà per Windows.

**Tech Stack:** Dart 3, Flutter, Kotlin, `PackageInstaller`, `JobScheduler`, JUnit 4, `adb`.

**Spec:** [docs/superpowers/specs/2026-12-21-aggiornamenti-design.md](../specs/2026-12-21-aggiornamenti-design.md)

## Fatti verificati il 2026-12-22

- Pixel di prova: Android 17 (API 37), A.U.R.A. 0.7.0 installata a mano (`versionCode` 70099, `targetSdk` 36), 116 GB liberi.
- `USER_ACTION_NOT_REQUIRED` vale anche per l'app che aggiorna se stessa, senza esserne l'installatore registrato. L'APK deve avere
  `targetSdk` almeno 35 su Android 17, 34 su Android 16, 33 su Android 15 e 31 su Android 14: la nostra (36) va bene.
  Fonte: [SessionParams.setRequireUserAction](https://developer.android.com/reference/android/content/pm/PackageInstaller.SessionParams#setRequireUserAction(int)).
- Con `targetSdk` 35 o superiore, `Session.commit` rifiuta un `PendingIntent` immutabile: serve `FLAG_MUTABLE` con intent esplicito.
- Provato sul Pixel (Android 17) il 2026-12-22, con versioni di sviluppo:
  - senza il permesso «Installa app» Android chiede sempre conferma; con «Consenti sempre» l'aggiornamento è silenzioso (0.90.1 → 0.90.2 → 0.90.3);
  - un secondo aggiornamento dopo 23 secondi ha chiesto conferma nonostante il permesso, dopo 84 secondi no: Android limita quelli ravvicinati;
  - Android termina il processo e, con A.U.R.A. in primo piano, la riapre da solo. Non provato su Android 14-16;
  - rifiuto → `declined`; APK con un byte cambiato → `modelCorrupt`, versione invariata.

## Global Constraints

- Ramo `feat/aggiornamenti-android` da `origin/main`; un commit per task; prima di ogni commit `dart format --output=none
  --set-exit-if-changed` sui file toccati, `dart analyze --fatal-infos` (radice), `flutter analyze --fatal-infos` (`app/`), test
  interessati verdi (AGENTS.md §8). Per il Kotlin: `./gradlew :app:testDebugUnitTest` in `app/android`.
- Commenti e testi d'interfaccia in italiano. Nei test solo gli entrypoint pubblici di `aura_core`. Niente `Future.delayed`, niente rete.
- «Installa automaticamente» è spenta per impostazione predefinita e agisce solo con il controllo acceso.
- Su una RC l'opzione è visibile ma disattivata, con il testo «Non disponibile sulle versioni di prova». Su desktop in questa tranche
  non compare.
- L'installazione parte solo dal menu principale con l'app in primo piano.
- Si installa solo un file la cui dimensione e SHA-256 coincidono con l'elenco firmato. L'impronta si ricalcola mentre i byte
  entrano nella sessione, prima del `commit`.
- Android può chiedere conferma: l'app la mostra una volta e, se l'utente rifiuta, non riprova da sola per quella versione.
- Download automatico solo su rete non a consumo.
- Messaggi, log ed errori senza percorsi, URL o `toString()` di eccezioni.
- Nessuna variabile o ramo di prova nel codice di produzione: la prova sul telefono usa un entrypoint separato in `app/tool/`.
- Sul Pixel si possono installare, sostituire e disinstallare le copie di A.U.R.A., modelli compresi. Restano esclusi file personali,
  altre app e impostazioni del telefono. Ogni download richiede il sì dell'utente.

## Review Focus

1. **Download del modello chiesto mentre un aggiornamento scarica o aspetta il Wi-Fi:** oggi fallirebbe con «occupato». Il modello ha la precedenza e l'aggiornamento riprende dopo. Test in Task 2.
2. **L'utente apre una partita durante il conto alla rovescia:** l'installazione si ferma e riparte solo al ritorno nel menu. Test in Task 5.
3. **L'utente rifiuta la conferma o l'installazione fallisce:** niente ciclo di tentativi a ogni avvio; resta un pulsante per riprovare. Test in Task 4.
4. **Esce la versione successiva mentre la precedente è già scaricata:** si scarta il vecchio APK (230 MB) e si scarica il nuovo. Test in Task 4.
5. **Controllo o installazione automatica spenti a metà download:** il download si ferma e l'APK si elimina. Test in Task 4.

---

### Task 1: Installazione con `PackageInstaller` e prova sul Pixel

Prima il rischio: se Android non accetta l'installazione senza conferma, il resto del piano cambia.

**Files:**
- Create: `app/android/app/src/main/kotlin/io/github/naturewhisp/aura/UpdateInstaller.kt` (sessione, stato, ricevitore dell'esito)
- Create: `app/android/app/src/main/kotlin/io/github/naturewhisp/aura/UpdateChannel.kt` (canale `aura/update`)
- Modify: `app/android/app/src/main/kotlin/io/github/naturewhisp/aura/MainActivity.kt` (canale; finestra di conferma)
- Modify: `app/android/app/src/main/AndroidManifest.xml` (permessi `REQUEST_INSTALL_PACKAGES` e `UPDATE_PACKAGES_WITHOUT_USER_ACTION`; ricevitore `UpdateInstallReceiver` non esportato)
- Create: `app/tool/update_probe.dart` (entrypoint di prova: versione installata, pulsanti «Permesso» e «Installa», stato)
- Test: `app/android/app/src/test/kotlin/io/github/naturewhisp/aura/UpdateInstallerTest.kt`

**Interfaces:**
- Produces (Kotlin):
  - `object UpdateInstallState { enum class Phase { IDLE, INSTALLING, NEEDS_CONFIRMATION, FAILED }; val phase; val errorCode: String?; var confirmation: Intent? }`
  - `fun copyVerified(source: InputStream, target: OutputStream, sizeBytes: Long, sha256: String)`: lancia `EngineException(MODEL_CORRUPT)` se dimensione o impronta non coincidono
  - `fun installFailureCode(status: Int): String` → `declined`, `blocked`, `rejected`, `noSpace`, `installFailed`
  - `class UpdateInstaller(context) { fun install(apk: File, sizeBytes: Long, sha256: String); fun abandonStale() }`
- Produces (canale `aura/update`): `canInstall` → bool; `requestPermission` → null; `install {fileName, sizeBytes, sha256}` → null;
  `installStatus` → `{phase: 'idle'|'installing'|'needsConfirmation'|'failed', error: String?}`.
- APK letto da `filesDir/updates/<fileName>`.

- [ ] **Step 1: Test che falliscono** (`UpdateInstallerTest.kt`)

```kotlin
@Test fun `copia i byte quando dimensione e impronta coincidono`()   // target uguale alla sorgente
@Test fun `rifiuta un file con un byte cambiato`()                    // assertThrows, code == MODEL_CORRUPT
@Test fun `rifiuta un file più lungo del previsto senza leggerlo tutto`() // byte scritti <= sizeBytes
@Test fun `rifiuta un file troncato`()
@Test fun `traduce gli esiti di Android`() {
    assertEquals("declined", installFailureCode(PackageInstaller.STATUS_FAILURE_ABORTED))
    assertEquals("blocked", installFailureCode(PackageInstaller.STATUS_FAILURE_BLOCKED))
    assertEquals("rejected", installFailureCode(PackageInstaller.STATUS_FAILURE_INVALID))
    assertEquals("rejected", installFailureCode(PackageInstaller.STATUS_FAILURE_CONFLICT))
    assertEquals("rejected", installFailureCode(PackageInstaller.STATUS_FAILURE_INCOMPATIBLE))
    assertEquals("noSpace", installFailureCode(PackageInstaller.STATUS_FAILURE_STORAGE))
    assertEquals("installFailed", installFailureCode(PackageInstaller.STATUS_FAILURE_TIMEOUT))
    assertEquals("installFailed", installFailureCode(PackageInstaller.STATUS_FAILURE))
}
```

- [ ] **Step 2: Eseguirli.** `./gradlew :app:testDebugUnitTest --tests "*UpdateInstallerTest"` → FAIL (simboli assenti).
- [ ] **Step 3: Implementare.**
  - Sessione `MODE_FULL_INSTALL` con `setAppPackageName(context.packageName)`, `setSize(sizeBytes)`,
    `setRequireUserAction(USER_ACTION_NOT_REQUIRED)`, `setPackageSource(PACKAGE_SOURCE_OTHER)`. Copia con `copyVerified`, `fsync`, `commit`.
    Qualsiasi errore prima del `commit` chiama `abandon()`.
  - `PendingIntent.getBroadcast` esplicito verso `UpdateInstallReceiver`, `FLAG_MUTABLE or FLAG_UPDATE_CURRENT`.
  - `STATUS_PENDING_USER_ACTION`: il ricevitore salva `EXTRA_INTENT` in `UpdateInstallState.confirmation`; `MainActivity` lo apre subito se è
    in primo piano, altrimenti in `onResume`, una volta sola.
  - `requestPermission` apre `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` con `package:<nome>`.
  - `abandonStale` chiude le sessioni proprie rimaste da un avvio precedente; si chiama alla creazione del canale.
- [ ] **Step 4: Test verdi**, `flutter analyze --fatal-infos` pulito.
- [ ] **Step 5: Prova sul Pixel** (la fa chi coordina, con il telefono collegato via USB).
  1. Costruire due APK di sviluppo 0.90.1 e 0.90.2 con `flutter build apk --debug --target-platform android-arm64 -t tool/update_probe.dart`,
     `--build-name`, `--build-number` da `Get-AndroidVersionCode` (900199 e 900299) e `--dart-define=AURA_APP_VERSION`.
  2. Disinstallare A.U.R.A. 0.7.0 (firma diversa), installare 0.90.1, copiare 0.90.2 in `files/updates/` con `adb push` e `run-as`.
  3. «Installa» **senza** il permesso «Installa app sconosciute»; annotare se Android chiede conferma. Ripetere **con** il permesso.
  4. Ripetere con un byte cambiato nell'APK: atteso `failed`/`modelCorrupt`, versione invariata.

  Atteso: con il permesso, `versionName` passa a 0.90.2 senza finestre. Annotare l'esito in «Fatti verificati».
  **Se Android chiede conferma anche con il permesso, fermarsi e parlarne con l'utente.**
- [ ] **Step 6: Commit** `feat(android): installazione dell'aggiornamento con PackageInstaller`

---

### Task 2: Download dell'APK in una cartella separata

**Files:**
- Modify: `ModelStore.kt`, `ModelDownloadService.kt`, `ModelChannel.kt`, `UpdateChannel.kt` (stessa cartella Kotlin del Task 1)
- Test: `ModelDownloaderTest.kt` (casi nuovi), Create: `DownloadConflictTest.kt`

**Interfaces:**
- Produces:
  - `ModelSpec(url, fileName, sizeBytes, sha256, folder: String = "models")`; `folder` vale `models` o `updates`, viaggia negli extra del lavoro, ed è la sottocartella di `filesDir`
  - `enum class DownloadDecision { START, ALREADY_RUNNING, REPLACE, BUSY }`,
    `fun decideDownload(currentFile: String?, currentFolder: String?, requested: ModelSpec): DownloadDecision`
  - canale `aura/update`: `download {url, fileName, sizeBytes, sha256}` (sempre rete non a consumo), `cancelDownload`,
    `discard {keepFileName: String?}`, `status {fileName, sizeBytes, sha256}` →
    `{phase: 'idle'|'waiting'|'downloading'|'verifying'|'ready'|'installing'|'needsConfirmation'|'failed', bytes, error}`; sostituisce `installStatus`

- [ ] **Step 1: Test che falliscono**

```kotlin
// DownloadConflictTest.kt
@Test fun `nessun lavoro in corso`()                         // START
@Test fun `stesso file già in corso`()                       // ALREADY_RUNNING
@Test fun `il modello prende il posto dell'aggiornamento`()  // corrente in updates, richiesto in models -> REPLACE
@Test fun `l'aggiornamento aspetta il modello`()             // corrente in models, richiesto in updates -> BUSY
@Test fun `un aggiornamento più nuovo sostituisce il precedente`() // updates/updates, nomi diversi -> REPLACE
@Test fun `la voce aspetta il modello`()                     // models/models, nomi diversi -> BUSY (come oggi)
// ModelDownloaderTest.kt
@Test fun `scarica nella cartella updates`()                 // file in updates/, models/ vuota
```

- [ ] **Step 2: Eseguirli** → FAIL.
- [ ] **Step 3: Implementare.** `REPLACE` annulla il lavoro corrente (la parte scaricata resta) e avvia il nuovo; la coda unica di
  `ModelTransfer` garantisce che il primo abbia chiuso il file. `download` di un aggiornamento non chiede il permesso delle notifiche.
  `ready` significa file presente con la dimensione attesa (l'impronta è già stata controllata a fine download e si ricontrolla
  installando). `discard` elimina in `updates/` tutto tranne `keepFileName` e la sua parte.
- [ ] **Step 4: Tutti i test Kotlin verdi**, compresi quelli esistenti del modello.
- [ ] **Step 5: Commit** `feat(android): download dell'aggiornamento separato dai modelli`

---

### Task 3: Indirizzo del pacchetto e debiti della tranche 1

**Files:**
- Modify: `lib/src/updates/release_feed.dart`, `lib/src/updates/update_http_transport.dart`, `lib/aura_core.dart` se serve
- Modify: `tool/updates/sign_update_manifest.dart`, `tool/updates/verify_update_manifest.dart`
- Modify: `app/lib/src/state_management/game_controller_notifier.dart`, `app/lib/src/screens/boot_menu_screen.dart`
- Test: `test/updates/update_checker_test.dart`, `test/updates/update_manifest_tool_test.dart`, `app/test/game_controller_notifier_test.dart`, `app/test/boot_menu_screen_test.dart`

**Interfaces:**
- Produces:
  - `Uri updatePackageUri(UpdateManifest manifest, UpdatePackage package)` →
    `https://github.com/naturewhisp/aura/releases/download/v<versione>/<fileName>` (segmenti codificati). L'indirizzo deriva da dati firmati, non dal feed.
  - `Future<void> GameControllerNotifier.startUpdateCheck()`: una volta per avvio, carica le impostazioni se non lo sono e chiama `checkForUpdatesIfDue()`

- [ ] **Step 1: Test che falliscono**
  - `updatePackageUri` per `0.8.0` e `aura-v0.8.0-android-arm64.apk` dà
    `https://github.com/naturewhisp/aura/releases/download/v0.8.0/aura-v0.8.0-android-arm64.apk`.
  - Un trasporto scaduto o con risposta troppo grande interrompe la richiesta (`HttpClientRequest.abort` o chiusura della risposta), senza svuotarla. Test con server locale su `127.0.0.1` e client iniettato.
  - Gli script con cartella inesistente o JSON non valido escono con codice 1 e una riga `[FAIL-CLOSED]`, senza `#0` né percorsi in `stderr`.
  - Notifier: con versione `unknown`, senza verificatore o con controllo spento **all'avvio**, `update_found_envelope` salvato resta sul disco e `availableUpdate` è null. Busta alterata, pagina estranea o versione non più nuova: cancellato, come oggi.
  - Avvio fallito (`initializeModels` lancia): il controllo parte lo stesso e la riga «NUOVA VERSIONE DISPONIBILE» compare nella schermata d'errore.
- [ ] **Step 2: Eseguirli** → FAIL.
- [ ] **Step 3: Implementare.**
- [ ] **Step 4: `dart test` e `flutter test` completi verdi.**
- [ ] **Step 5: Commit** `fix(aggiornamenti): controllo anche con motore fermo e avviso conservato`

---

### Task 4: Regia dell'installazione in Dart

**Files:**
- Create: `app/lib/src/updates/update_installer.dart` (interfaccia e stato)
- Create: `app/lib/src/updates/update_install_controller.dart`
- Create: `app/lib/src/platform/android/android_update_installer.dart` (canale `aura/update`)
- Modify: `app/lib/src/settings/app_settings.dart`, `app/lib/src/state_management/game_controller_notifier.dart`
- Test: `app/test/update_install_controller_test.dart`, `app/test/platform/android_update_installer_test.dart`, `app/test/app_settings_test.dart`

**Interfaces:**
- Consumes: canale del Task 2, `updatePackageUri` del Task 3.
- Produces:

```dart
enum UpdateInstallPhase { idle, waiting, downloading, verifying, ready, installing, needsConfirmation, failed }
final class UpdateInstallStatus { final UpdateInstallPhase phase; final int bytes; final String? error; }
abstract interface class UpdateInstaller {
  UpdatePackagePlatform get platform;
  Future<bool> canInstall();
  Future<void> requestPermission();
  Future<UpdateInstallStatus> status(UpdatePackage package);
  Future<void> download(Uri url, UpdatePackage package);
  Future<void> cancelDownload();
  Future<void> install(UpdatePackage package);
  Future<void> discard({String? keepFileName});
}
final class UpdateInstallController extends ChangeNotifier {
  UpdateInstallController({required GameControllerNotifier notifier, required UpdateInstaller installer});
  static const Duration countdown = Duration(seconds: 10);
  bool get isAllowedOnThisVersion; // ufficiale e non 'unknown'
  UpdateInstallStatus get status;
  int? get secondsLeft;            // null se il conto non è attivo
  bool get canRetry;               // versione rifiutata o fallita
  bool? get canInstall;            // null finché non è stato letto; riletto da refreshPermission
  Future<void> refreshPermission();
  Future<void> setEnabled(bool value);
  Future<void> openPermissionSettings();
  void setMenuVisible(bool visible);
  void postpone();                 // fino al prossimo avvio
  Future<void> installNow();       // anche dopo un rifiuto
}
```

  - `AppSettings.updateAutoInstall` (`update_auto_install`, `false`) e `updateSkippedVersion` (`update_skipped_version`, null, con sentinel in `copyWith`); nel notifier `updateAutoInstall`, `updateSkippedVersion`, `Future<void> setUpdateAutoInstall(bool)`, `Future<void> setUpdateSkippedVersion(String?)`.

**Regole:**
- Il controller ascolta il notifier. Con installazione accesa, controllo acceso, versione ufficiale, `availableUpdate` con pacchetto per
  `installer.platform` e versione diversa da `updateSkippedVersion`: `discard(keepFileName: pacchetto)`, poi `download` se non è `ready`.
  Un errore `busy` si ritenta al controllo di stato successivo.
- `Timer.periodic` di 1 secondo solo durante trasferimento, conto alla rovescia o installazione.
- `ready` e menu visibile: parte il conto da 10. Menu non visibile: il conto si annulla e ricomincia da 10 al ritorno. A zero: attende `saveSettings()`, poi `install`.
- `failed` o `declined` in installazione: salva `updateSkippedVersion`; `canRetry` diventa vero. Un download fallito non salva nulla e si ritenta al prossimo avvio.
- `modelCorrupt`: `discard()` e nessun nuovo tentativo in questo avvio.
- Spegnere controllo o installazione: `cancelDownload()` e `discard()`.
- Nessun aggiornamento disponibile all'avvio: `discard()` (toglie l'APK appena installato).
- `setEnabled(true)` salva l'impostazione e non apre mai da solo la pagina di Android: prima l'app spiega cosa scegliere (Task 5).
- `openPermissionSettings()` attende il salvataggio delle impostazioni, poi chiama `requestPermission()`: Android può chiudere l'app quando il permesso cambia.
- In `needsConfirmation` il controller non chiama mai `install` da solo.

- [ ] **Step 1: Test che falliscono**, con `FakeUpdateInstaller` e `fakeAsync`: un test per ogni regola qui sopra, più:
  - RC installata (`0.8.0-rc.1`) con ufficiale disponibile: nessuna chiamata all'installatore.
  - Installazione automatica spenta: nessuna chiamata a `download`.
  - Uscita dal menu a 3 secondi dalla fine: `install` mai chiamato; al ritorno il conto riparte da 10.
  - Nuova versione con APK precedente pronto: `discard` con il nome nuovo, poi `download` del nuovo.
  - Controller chiuso durante un download: nessun timer attivo, nessuna notifica.
  - `AndroidUpdateInstaller`: nomi dei metodi e argomenti esatti sul canale; fase sconosciuta → `idle`; `PlatformException` → `failed` con il solo codice.
- [ ] **Step 2: Eseguirli** → FAIL.
- [ ] **Step 3: Implementare.**
- [ ] **Step 4: Test verdi, analisi pulita.**
- [ ] **Step 5: Commit** `feat(aggiornamenti): regia dell'installazione automatica`

---

### Task 5: Menu, impostazioni e avviso dopo l'aggiornamento

**Files:**
- Modify: `app/lib/main.dart` (`AuraApp.updateInstall`), `app/lib/src/screens/app_startup_gate.dart`, `app/lib/src/screens/boot_menu_screen.dart`
- Modify: `app/lib/src/platform/android/android_app.dart` (crea e chiude il controller; parametri opzionali `updateChecker`, `updateVerifier`, `updateInstaller` per la prova)
- Create: `app/android/app/src/main/kotlin/io/github/naturewhisp/aura/UpdatedReceiver.kt`; Modify: `AndroidManifest.xml`, `UpdateInstaller.kt`
- Test: `app/test/boot_menu_screen_test.dart`, `app/test/mobile_layout_test.dart`, `app/test/platform/android_app_test.dart`

**Interfaces:**
- Consumes: `UpdateInstallController`.
- Produces: `BootMenuScreen.updateInstall`, `AuraApp.updateInstall` (`UpdateInstallController?`, null su desktop).

**Testi della riga nel menu**, dopo «NUOVA VERSIONE DISPONIBILE: v…». Con l'installazione spenta la riga resta quella di oggi, con il solo [APRI PAGINA]:

| Stato | Testo | Azioni |
|---|---|---|
| waiting | IN ATTESA DEL WI-FI | [APRI PAGINA] |
| downloading | DOWNLOAD: 42% | [APRI PAGINA] |
| verifying | CONTROLLO DEL FILE | nessuna |
| ready, conto attivo | A.U.R.A. SI CHIUDE E SI AGGIORNA TRA 10 SECONDI | [INSTALLA ORA] [PIÙ TARDI] |
| ready, rimandato | PRONTA DA INSTALLARE | [INSTALLA ORA] |
| installing | INSTALLAZIONE IN CORSO | nessuna |
| needsConfirmation | ANDROID CHIEDE LA TUA CONFERMA | nessuna |
| failed o versione saltata | AGGIORNAMENTO NON INSTALLATO | [RIPROVA] [APRI PAGINA] |

**Impostazioni:** «INSTALLA AUTOMATICAMENTE» sotto «CONTROLLA AGGIORNAMENTI», con descrizione «Scarica con il Wi-Fi la versione
ufficiale nuova (circa 230 MB) e la installa dal menu, mai durante una partita». Disattivata con il controllo spento o su una RC, dove la
descrizione è «Non disponibile sulle versioni di prova». Assente se `updateInstall` è null.

**Spiegazione prima della pagina di Android** (richiesta dall'utente il 2026-12-22). Accendendo l'opzione senza permesso, A.U.R.A. mostra un riquadro prima di aprire la pagina «Installa app»:

- Titolo: «PERMESSO DI ANDROID»
- Testo: «Per aggiornarsi da sola, A.U.R.A. ha bisogno di un permesso. Nella prossima schermata scegli "Consenti sempre" (su altre versioni di
  Android attiva l'interruttore), poi torna indietro. Android avvisa che può essere rischioso: A.U.R.A. lo usa solo per installare i propri
  aggiornamenti ufficiali, dopo averli controllati. Puoi toglierlo quando vuoi.»
- [APRI IMPOSTAZIONI]: accende l'opzione, la salva e apre la pagina. [NON ORA]: l'opzione resta spenta.
- Al ritorno il permesso si rilegge. Se manca con l'opzione accesa, sotto compare «Manca il permesso: Android chiederà conferma a ogni
  aggiornamento» con [CONCEDI], che riapre il riquadro. Con il permesso già concesso il riquadro non compare.

- [ ] **Step 1: Test che falliscono**
  - Un test per riga della tabella: testo, azioni e zone da toccare di almeno `kMobileTapSize`; nessun overflow a 360 px di larghezza.
  - `setMenuVisible(true)` solo con `_subScreen == "menu"`, rotta in cima e app in primo piano; falso aprendo impostazioni, manuale, replay o una partita e mandando l'app in secondo piano.
  - Opzione assente su desktop, disattivata su RC e con controllo spento.
  - Senza permesso: accendere l'opzione mostra il riquadro e non apre ancora la pagina di Android; [APRI IMPOSTAZIONI] salva e poi la apre; [NON ORA] e il tasto Indietro lasciano l'opzione spenta. Con il permesso: nessun riquadro.
  - Al ritorno in primo piano: riga «Manca il permesso» presente senza permesso, assente dopo averlo concesso.
  - Riquadro leggibile a 360 px con testo ingrandito al 200%, senza overflow.
- [ ] **Step 2: Eseguirli** → FAIL.
- [ ] **Step 3: Implementare.** `UpdatedReceiver` riceve `MY_PACKAGE_REPLACED` e, solo se `UpdateInstaller` ha lasciato il segnaposto
  `updates/installing`, mostra la notifica «A.U.R.A. è stata aggiornata: toccala per riaprirla» e toglie il segnaposto. Un'installazione fatta a mano non notifica.
  Se Android ha già riaperto l'app la notifica non serve: non si mostra con `MainActivity` in primo piano e `onResume` la toglie.
- [ ] **Step 4: Tutti i test verdi** (`flutter test`, Kotlin), analisi pulita.
- [ ] **Step 5: Commit** `feat(aggiornamenti): installazione automatica nel menu e nelle impostazioni`

---

### Task 6: Prova completa sul Pixel e documenti

**Files:**
- Modify: `app/tool/update_probe.dart` (ora avvia l'app vera)
- Modify: `ARCHITECTURE.md`, `docs/ANDROID_INSTALL_GUIDE.md`, `docs/RELEASE_PROCESS.md`, `AURA_TGDD_v1_1_revised.md` solo se cita gli aggiornamenti

**Entrypoint di prova:** chiama `createAndroidApp` con un trasporto che serve feed ed elenco da `http://127.0.0.1:8765` e un
`AndroidUpdateInstaller` avvolto che riscrive l'indirizzo dell'APK sullo stesso server. Il verificatore usa un
`InMemoryCatalogTrustStore` che associa `aura-catalog-release-2026-01` a una chiave usa e getta creata per la prova e tenuta fuori dal repository.
Il server locale arriva al telefono con `adb reverse tcp:8765 tcp:8765`; il traffico in chiaro è ammesso solo nelle build di debug.

- [ ] **Step 1: Preparare** 0.91.1 e 0.91.2 (`developer_evaluation`), l'elenco `official` firmato con la chiave usa e getta e il server locale. Motore: modalità veloce (Gemini Nano), così non si scarica alcun modello.
- [ ] **Step 2: Provare sul Pixel** e annotare ogni esito:
  1. Accendere l'opzione: riquadro di spiegazione, permesso, download, conto alla rovescia, installazione, riapertura in 0.91.2 senza notifica residua, impostazioni conservate, cartella `updates/` vuota.
  2. Interrompere il server a metà e riavviarlo: il download riprende.
  3. Entrare in un'altra schermata durante il conto: nessuna installazione.
  4. APK alterato sul server: rifiutato, versione invariata.
  5. [PIÙ TARDI], poi riavvio: il conto torna.
  6. Opzione spenta durante il download: file eliminato.
  7. Permesso revocato: compare la conferma di Android; rifiutandola, al riavvio nessun nuovo tentativo e [RIPROVA] presente.

  Non giocare turni.
- [ ] **Step 3: Documenti.** ARCHITECTURE: flusso, regole e canale `aura/update`. Guida Android: come accendere l'opzione, il permesso, la
  chiusura dell'app. RELEASE_PROCESS: la prima prova reale è tra due versioni **ufficiali** che contengono questa tranche, perché le RC non si installano da sole.
- [ ] **Step 4: Verifica finale.** `dart test`, `flutter test`, test Kotlin, analisi, formato; build APK `--release` e controllo che `update_probe` non vi compaia.
- [ ] **Step 5: Rimettere il Pixel** in uno stato concordato con l'utente. Reinstallare la 0.7.0 richiede il suo sì per scaricare APK e modelli.
- [ ] **Step 6: Commit** `docs(aggiornamenti): installazione automatica su Android`

---

## Scelte di chi ha scritto il piano

- Conto alla rovescia di 10 secondi con [PIÙ TARDI]: l'installazione chiude l'app e non deve sorprendere.
- Solo Wi-Fi, senza opzione per i dati mobili: l'APK pesa circa 230 MB e la pagina resta a un tocco.
- Notifica dopo l'aggiornamento: serve solo se Android non riapre l'app da solo, come invece fa sul Pixel di prova.
- Una versione rifiutata non si ripropone da sola; la successiva sì.
- Il controllo parte anche se il motore non si avvia, e l'avviso appare nella schermata d'errore: chi è bloccato ha più bisogno della correzione. Da lì non si installa nulla.
