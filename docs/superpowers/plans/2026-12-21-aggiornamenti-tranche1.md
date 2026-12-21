# Aggiornamenti, tranche 1 (elenco firmato e avviso) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ogni versione pubblicata porta un `update-manifest.json` firmato; l'app, a controllo acceso, trova la versione nuova
ammessa dal suo canale e mostra una riga nel menu con il link alla pagina. Nessuna installazione automatica in questa tranche.

**Architecture:** La logica sta nel core (`lib/src/updates/`): modello e verifica dell'elenco firmato, lettura delle versioni da
GitHub dietro un trasporto iniettabile, scelta del canale, orchestrazione. Gli strumenti di rilascio firmano e verificano l'elenco
con la stessa chiave e la stessa JCS del catalogo dei modelli. L'app (desktop e Android condividono `BootMenuScreen`) aggiunge
impostazioni, controllo giornaliero e riga nel menu.

**Tech Stack:** Dart 3, Flutter, `package:cryptography` (Ed25519), `Rfc8785JcsCanonicalizer`, `ReleaseVersionComparer`,
`url_launcher`, PowerShell 7, GitHub Actions.

**Spec:** [docs/superpowers/specs/2026-12-21-aggiornamenti-design.md](../specs/2026-12-21-aggiornamenti-design.md)

## Global Constraints

- Ramo `feat/aggiornamenti`; un commit per task; prima di ogni commit `dart format --output=none --set-exit-if-changed` sui file
  toccati, `dart analyze --fatal-infos` (radice) e `flutter analyze --fatal-infos` (`app/`), test interessati verdi (AGENTS.md §8).
- Commenti e testi d'interfaccia in italiano. Nei test solo `package:aura_core/aura_core.dart`, `aura_offline.dart`, `aura_testing.dart`.
- Niente `Future.delayed` nei test; niente rete nei test (trasporto finto).
- Firma: `signatureAlgorithm: 'ed25519-v1'`, input firmato = byte UTF-8 di `Rfc8785JcsCanonicalizer.canonicalizeBytes(signedPayload)`,
  `keyId` e algoritmo dentro `signedPayload`. Chiavi: `CATALOG_SIGNING_PRIVATE_KEY`, `CATALOG_SIGNING_PUBLIC_KEY`, `CATALOG_SIGNING_KEY_ID`.
- Un elenco `official` è valido solo se firmato con `aura-catalog-release-2026-01`; un `candidate` anche con
  `aura-catalog-development-2026-01`.
- Link fisso: `https://github.com/naturewhisp/aura/releases/latest`. API: `https://api.github.com/repos/naturewhisp/aura/releases?per_page=30`.
- Build di sviluppo (`SessionProvenanceFactory.defaultAppVersion == 'unknown'`): nessuna richiesta di rete, solo il link.
- Controllo spento: nessuna richiesta di rete. Al massimo un controllo riuscito ogni 24 ore.
- Messaggi d'errore e log senza percorsi, URL completi delle risorse o `e.toString()`.

## Review Focus

1. **Versioni pubblicate senza `update-manifest.json`** (tutte fino alla 0.7.0): vanno saltate senza errore; l'utente della 0.7.0 vede la prima che lo ha. Test in Task 3.
2. **Elenco `official` firmato con la chiave di sviluppo**, o versione dell'elenco diversa dal tag: rifiutato. Test in Task 1 e Task 3.
3. **GitHub irraggiungibile, limite di richieste (403) o risposta enorme/malformata**: nessuna riga, nessun crash, data dell'ultimo controllo non aggiornata. Test in Task 3 e Task 5.
4. **Orologio spostato** (ultimo controllo nel futuro): il controllo è considerato dovuto. Test in Task 5.
5. **Nome di file nell'elenco con separatori o `..`**: rifiutato, perché nelle tranche 2 e 3 diventa un percorso sul disco. Test in Task 1.

---

### Task 1: Elenco firmato degli aggiornamenti (modello, firma, verifica)

**Files:**
- Create: `lib/src/updates/update_manifest.dart`
- Create: `lib/src/updates/update_manifest_verifier.dart`
- Modify: `lib/src/provisioning/domain/release_version_comparer.dart` (nuovo metodo pubblico)
- Modify: `lib/aura_core.dart` (export dei due file nuovi)
- Test: `test/updates/update_manifest_test.dart`

**Interfaces:**
- Produces:
  - `enum UpdateReleaseKind { official, candidate }` (JSON `'official'`/`'candidate'`)
  - `enum UpdatePackagePlatform { windowsInstaller, android }` (JSON `'windows-installer'`/`'android'`)
  - `final class UpdatePackage { platform, fileName, sizeBytes, sha256; toJson(); factory fromJson(Map) }`
  - `final class UpdateManifest { schemaVersion ('1.0'), signatureAlgorithm, keyId, version, releaseKind, sourceCommit, issuedAt, packages; toJson(); factory fromJson(Map); UpdatePackage? packageFor(UpdatePackagePlatform) }`
  - `Future<Map<String, dynamic>> signUpdateManifest(UpdateManifest manifest, List<int> privateKeySeed)` → `{'signedPayload': manifest.toJson(), 'signature': base64}`
  - `final class UpdateManifestVerifier { UpdateManifestVerifier({required CatalogTrustStore trustStore}); Future<UpdateManifest> verify(Object? envelopeJson); static const releaseKeyIds = {'aura-catalog-release-2026-01'}; }`
  - `final class UpdateCheckException implements Exception { final UpdateCheckFailure reason; }`, `enum UpdateCheckFailure { malformedManifest, unknownKey, badSignature, keyNotAllowedForKind, network, malformedFeed }`; `toString()` senza causa.
  - `ReleaseVersionComparer.compareVersionStrings(String a, String b) → int` (SemVer 2.0.0; lancia `ProvisioningException` se una non è valida)

- [ ] **Step 1: Scrivere i test che falliscono** (`test/updates/update_manifest_test.dart`), con una coppia di chiavi generata nel test e `InMemoryCatalogTrustStore.fromKeys`:
  - `firma e verifica: l'elenco torna identico` → `verify(await signUpdateManifest(m, seed))` uguale a `m` (stessi campi, stessi pacchetti).
  - `firma alterata` (cambiare `sizeBytes` dopo la firma) → `UpdateCheckFailure.badSignature`.
  - `keyId sconosciuto` → `unknownKey`.
  - `official firmato con chiave non di rilascio` (trust store con la chiave registrata come `aura-catalog-development-2026-01`) → `keyNotAllowedForKind`; lo stesso elenco con `releaseKind: candidate` e versione `0.7.1-rc.1` → valido.
  - `tipo incoerente con la versione`: `official` con `0.7.1-rc.1` e `candidate` con `0.7.1` → `malformedManifest`.
  - `fileName con separatori o ..` (`'..\\x.exe'`, `'a/b.apk'`, `''`) → `malformedManifest`; `sha256` non di 64 caratteri esadecimali minuscoli → `malformedManifest`; `sizeBytes` `0` o decimale → `malformedManifest`.
  - `envelope non JSON-oggetto` (`null`, lista, stringa) → `malformedManifest`.
  - `compareVersionStrings`: `('0.7.0','0.7.0-rc.1') > 0`, `('0.7.0-rc.2','0.7.0-rc.1') > 0`, `('0.7.1','0.7.0') > 0`, `('0.7.0','0.7.0') == 0`, `'v0.7.0'` → lancia.

- [ ] **Step 2: Eseguirli e vederli fallire**
  Run: `dart test test/updates/update_manifest_test.dart` — Expected: errori di compilazione (simboli assenti).

- [ ] **Step 3: Implementare** i simboli di *Produces*. Parsing rigido come i manifest esistenti (`is int` per `sizeBytes`, nessuna conversione silenziosa).
  La verifica fa, nell'ordine: forma dell'envelope → `UpdateManifest.fromJson` → algoritmo `ed25519-v1` → chiave nel trust store →
  firma base64 di 64 byte valida sui byte JCS di `signedPayload` → regola chiave/tipo → coerenza tipo/versione.

- [ ] **Step 4: Eseguire i test** — Expected: PASS. Poi `dart analyze --fatal-infos`.

- [ ] **Step 5: Commit** `feat(aggiornamenti): elenco firmato degli aggiornamenti`

---

### Task 2: Firma e verifica dell'elenco nella procedura di rilascio

**Files:**
- Create: `tool/updates/sign_update_manifest.dart`
- Create: `tool/updates/verify_update_manifest.dart`
- Modify: `tool/package_release.ps1` (dopo l'installer, prima di «10. Calcolo SHA256SUMS.txt»)
- Modify: `tool/verify_release_assets.ps1` (nuovo passo dopo «6. Verifica firma del catalogo»)
- Test: `test/updates/update_manifest_tool_test.dart`

**Interfaces:**
- Consumes: `UpdateManifest`, `signUpdateManifest`, `UpdateManifestVerifier` (Task 1), `BundledCatalogTrustStore`.
- Produces:
  - `dart run tool/updates/sign_update_manifest.dart --version V --kind official|candidate --commit SHA --release-dir DIR --out FILE`:
    calcola dimensione e SHA-256 a stream di `aura_setup_vV.exe` e `aura-vV-android-arm64.apk` se presenti in `DIR`, firma con
    `CATALOG_SIGNING_PRIVATE_KEY`/`CATALOG_SIGNING_KEY_ID` (stessi fallback di `sign_catalog.dart`), si auto-verifica, exit 0/1.
  - `dart run tool/updates/verify_update_manifest.dart --manifest FILE --release-dir DIR [--public-key-hex HEX]`: verifica firma con
    `BundledCatalogTrustStore` (più la chiave passata, se c'è), poi che ogni pacchetto esista in `DIR` con dimensione e SHA-256 uguali. exit 0/1.
  - La logica sta in funzioni pubbliche testabili in `lib/src/updates/update_manifest_builder.dart`:
    `Future<UpdateManifest> buildUpdateManifest({required String version, required UpdateReleaseKind kind, required String sourceCommit, required String keyId, required Map<UpdatePackagePlatform, File> files, required DateTime issuedAt})`
    e `Future<List<String>> checkPackagesAgainstFiles(UpdateManifest m, String releaseDir)` (restituisce i nomi dei pacchetti non conformi).

- [ ] **Step 1: Test che falliscono** (cartella temporanea con due file finti):
  - `buildUpdateManifest` produce un pacchetto per file con dimensione e SHA-256 attesi (calcolati nel test con `package:crypto`).
  - `checkPackagesAgainstFiles` → `[]` sui file giusti; contiene il nome se un byte cambia o il file manca.
- [ ] **Step 2: Eseguirli e vederli fallire.**
- [ ] **Step 3: Implementare** builder, i due script (sottili: argomenti, chiavi, I/O, exit code) e i passi PowerShell:
  - `package_release.ps1`: `Invoke-NativeCommand { dart run "$PSScriptRoot\updates\sign_update_manifest.dart" --version $Version --kind $ReleaseKind --commit $sourceCommit --release-dir $releaseRootDir --out "$releaseRootDir\update-manifest.json" } "Firma dell'elenco degli aggiornamenti"`. L'APK è già in `release/` (firmato prima in `release.yml`).
  - `verify_release_assets.ps1`: fallisce se `update-manifest.json` manca, se la verifica esce ≠ 0, o se con `-RequireInstaller`/`-RequireAndroidApk` il pacchetto corrispondente non è nell'elenco.
- [ ] **Step 4: Prova locale** con la chiave di sviluppo in `.local/catalog-keys/` su una cartella di prova: firma, verifica (exit 0); alterare un byte del file finto → verifica exit 1. Test verdi.
- [ ] **Step 5: Commit** `feat(rilascio): elenco firmato degli aggiornamenti tra i file della versione`

---

### Task 3: Ricerca della versione nuova (GitHub, canali, verifica)

**Files:**
- Create: `lib/src/updates/update_http_transport.dart`
- Create: `lib/src/updates/release_feed.dart`
- Create: `lib/src/updates/update_checker.dart`
- Modify: `lib/aura_core.dart` (export)
- Test: `test/updates/update_checker_test.dart` (fixture: `test/fixtures/github_releases_sample.json`, risposta reale ridotta dell'API con 0.7.0, 0.7.0-rc.1 in bozza esclusa e una pre-release)

**Interfaces:**
- Consumes: Task 1.
- Produces:
  - `abstract interface class UpdateHttpTransport { Future<List<int>> get(Uri uri, {required int maxBytes}); Future<void> close(); }` e `final class IoUpdateHttpTransport implements UpdateHttpTransport` (`dart:io` `HttpClient`, solo `https`, redirect seguiti solo verso `https`, header `User-Agent: AURA-updater` e `Accept: application/vnd.github+json`, timeout 15 s, oltre `maxBytes` o status ≠ 200 → `UpdateCheckException(network)`).
  - `final class PublishedRelease { version, isPrerelease, pageUrl, Uri? manifestUrl }`; `List<PublishedRelease> parseReleaseFeed(Object? json)`: scarta bozze, tag non `v<SemVer>`, `pageUrl` fuori da `https://github.com/naturewhisp/aura/releases/`; `manifestUrl` = asset `update-manifest.json` se presente (solo `https`). JSON non valido → `UpdateCheckException(malformedFeed)`.
  - `PublishedRelease? pickUpdateTarget({required String installedVersion, required List<PublishedRelease> releases})`: installata non SemVer → `null`; installata ufficiale → solo non pre-release più recenti; installata candidate → qualsiasi più recente; tra le ammesse con `manifestUrl != null`, la più recente.
  - `sealed class UpdateCheckResult` con `UpdateAvailable(UpdateManifest manifest, String pageUrl)`, `UpToDate()`, `UpdateCheckFailed(UpdateCheckFailure reason)`.
  - `final class UpdateChecker { UpdateChecker({required UpdateHttpTransport transport, required UpdateManifestVerifier verifier}); Future<UpdateCheckResult> check({required String installedVersion}); }`: feed (max 1 MiB) → `pickUpdateTarget` → elenco (max 64 KiB) → verifica → `manifest.version` deve essere uguale alla versione del tag, altrimenti `malformedManifest`. Ogni eccezione diventa `UpdateCheckFailed`; mai un'eccezione verso il chiamante.

- [ ] **Step 1: Test che falliscono** (trasporto finto che risponde per URL e conta le chiamate):
  - `pickUpdateTarget`: da `0.7.0` con [0.7.1-rc.1 pre, 0.7.1] → `0.7.1`; da `0.7.0` con solo [0.7.1-rc.1] → `null`; da `0.7.0-rc.1` con [0.7.0-rc.2, 0.7.0] → `0.7.0`; da `0.7.0-rc.1` con solo [0.7.0-rc.2] → `0.7.0-rc.2`; da `0.7.1` con [0.7.0] → `null`; da `unknown` → `null`.
  - Versione più recente senza `update-manifest.json` saltata a favore della precedente che lo ha (Review Focus 1); nessuna con elenco → `UpToDate`.
  - `parseReleaseFeed` sulla fixture: bozza esclusa, `pageUrl` corretto.
  - `check`: elenco valido → `UpdateAvailable`; versione dell'elenco ≠ tag → `UpdateCheckFailed(malformedManifest)`; trasporto che lancia (403/rete) → `UpdateCheckFailed(network)`; feed `"<html>"` → `UpdateCheckFailed(malformedFeed)`; nessuna eccezione propagata in nessun caso.
- [ ] **Step 2: Eseguirli e vederli fallire.**
- [ ] **Step 3: Implementare** i simboli di *Produces*.
- [ ] **Step 4: Test verdi**, `dart analyze --fatal-infos`.
- [ ] **Step 5: Commit** `feat(aggiornamenti): ricerca della versione nuova su GitHub`

---

### Task 4: Impostazioni degli aggiornamenti

**Files:**
- Modify: `app/lib/src/settings/app_settings.dart`
- Test: `app/test/app_settings_test.dart`

**Interfaces:**
- Produces: in `AppSettings` i campi `bool updateCheckEnabled` (JSON `update_check_enabled`, predefinito `true`),
  `String? updateLastCheckAt` (`update_last_check_at`, ISO-8601 UTC, predefinito `null`), `bool updateNoticeSeen`
  (`update_notice_seen`, predefinito `false`); `copyWith` con sentinel per `updateLastCheckAt`.

- [ ] **Step 1: Test che falliscono**: valori predefiniti; andata e ritorno JSON; file vecchio senza le chiavi → predefiniti; tipo sbagliato → `FormatException` (come gli altri campi); `copyWith(updateLastCheckAt: null)` azzera.
- [ ] **Step 2: Vederli fallire** (`cd app; flutter test test/app_settings_test.dart`).
- [ ] **Step 3: Implementare** seguendo `_readBool`/`_readString` esistenti.
- [ ] **Step 4: Test verdi.**
- [ ] **Step 5: Commit** `feat(aggiornamenti): impostazioni del controllo`

---

### Task 5: Controllo giornaliero nel notifier

**Files:**
- Modify: `app/lib/src/state_management/game_controller_notifier.dart`
- Create: `app/lib/src/updates/update_schedule.dart`
- Test: `app/test/update_schedule_test.dart`, `app/test/game_controller_notifier_test.dart`

**Interfaces:**
- Consumes: `UpdateChecker`, `UpdateCheckResult` (Task 3), campi di Task 4.
- Produces:
  - `bool isUpdateCheckDue({required String? lastCheckAt, required DateTime now})`: `true` se `null`, non interpretabile, nel futuro, o più vecchio di 24 ore.
  - Nel notifier: `bool updateCheckEnabled`, `UpdateAvailable? availableUpdate`, `bool updateNoticeSeen`; `Future<void> toggleUpdateCheck(bool value)` (spegnendo azzera `availableUpdate`); `Future<void> checkForUpdatesIfDue({DateTime? now})`; `void markUpdateNoticeSeen()`. Il `UpdateChecker` è iniettato dal costruttore (`updateChecker`, facoltativo: se `null` nessun controllo), creato in `main.dart` e in `android_app.dart` con `IoUpdateHttpTransport` e `UpdateManifestVerifier(trustStore: BundledCatalogTrustStore())`.
  - Regole: nessuna chiamata se controllo spento o versione `unknown`; `updateLastCheckAt` aggiornato solo dopo `UpdateAvailable` o `UpToDate`; il risultato non si salva su disco (si ricalcola al controllo successivo). Il primo controllo parte dopo il bootstrap, senza ritardarlo.

- [ ] **Step 1: Test che falliscono**:
  - `isUpdateCheckDue`: `null` → true; 23 h fa → false; 25 h fa → true; tra 2 h (futuro) → true; `'xyz'` → true.
  - Notifier con checker finto: controllo spento → zero chiamate; versione `unknown` → zero chiamate (iniettare la versione come parametro del costruttore, predefinito `SessionProvenanceFactory.defaultAppVersion`); `UpdateAvailable` → `availableUpdate` valorizzato e data salvata; `UpdateCheckFailed` → data invariata, `availableUpdate` nullo; `toggleUpdateCheck(false)` azzera.
- [ ] **Step 2: Vederli fallire.**
- [ ] **Step 3: Implementare.**
- [ ] **Step 4: Test verdi**, `flutter analyze --fatal-infos`.
- [ ] **Step 5: Commit** `feat(aggiornamenti): controllo giornaliero all'avvio`

---

### Task 6: Riga nel menu, sezione delle impostazioni, documenti

**Files:**
- Modify: `app/lib/src/screens/boot_menu_screen.dart`
- Modify: `docs/RELEASE_PROCESS.md`, `AGENTS.md` (§9), `ARCHITECTURE.md`, `docs/ANDROID_INSTALL_GUIDE.md`, `docs/MACOS_PLAYTEST_GUIDE.md`
- Test: `app/test/boot_menu_screen_test.dart`

**Interfaces:**
- Consumes: notifier di Task 5.
- Produces (testi esatti):
  - Riga nel menu, se `availableUpdate != null`: `NUOVA VERSIONE DISPONIBILE: v<versione>` con azione `[APRI PAGINA]` che apre `pageUrl` (`launchUrl`, `LaunchMode.externalApplication`).
  - Riga al primo avvio, se `!updateNoticeSeen` e versione ≠ `unknown`: `A.U.R.A. controlla una volta al giorno se ci sono versioni nuove su GitHub. Puoi disattivarlo nelle impostazioni.`; sparisce dopo la prima visita alle impostazioni o al primo clic, tramite `markUpdateNoticeSeen()`.
  - Sezione impostazioni `--- AGGIORNAMENTI ---` dopo gli shader: `_buildToggleSetting("CONTROLLA AGGIORNAMENTI", "Una volta al giorno chiede a GitHub se c'è una versione nuova. Nessun dato personale viene inviato", ...)`; riga link `ULTIMA VERSIONE UFFICIALE` → `https://github.com/naturewhisp/aura/releases/latest`, sempre visibile. Su build di sviluppo il toggle è sostituito da `Non disponibile sulle build di sviluppo`.

- [ ] **Step 1: Test di widget che falliscono** (con `GameControllerProvider`, `pump` a passi, niente `pumpAndSettle`): riga presente con `availableUpdate`, assente senza; riga del primo avvio presente/assente secondo `updateNoticeSeen`; sezione impostazioni con toggle e link; su versione `unknown` testo «Non disponibile sulle build di sviluppo».
- [ ] **Step 2: Vederli fallire.**
- [ ] **Step 3: Implementare** l'interfaccia; poi i documenti:
  - `RELEASE_PROCESS.md`: le RC, dopo il collaudo in bozza, si pubblicano come pre-release con il sì dell'utente; `update-manifest.json` tra i file e cosa verifica.
  - `AGENTS.md` §9 «Draft-First Lifecycle»: aggiungere che le candidate approvate si pubblicano come pre-release.
  - `ARCHITECTURE.md`: breve sezione sugli aggiornamenti (flusso, regole dei canali, chiave per tipo).
  - Guide Android e macOS: una riga sull'avviso e sul link.
- [ ] **Step 4: Verifica completa**: `tool/run_ci_tests.ps1` verde. Prova a mano sulla build di sviluppo con `--dart-define=AURA_APP_VERSION=0.6.0`: il menu mostra `NUOVA VERSIONE DISPONIBILE` solo dopo che esiste una versione pubblicata con `update-manifest.json`; prima, nessuna riga e nessun errore nei log.
- [ ] **Step 5: Commit** `feat(aggiornamenti): avviso nel menu e sezione delle impostazioni`
