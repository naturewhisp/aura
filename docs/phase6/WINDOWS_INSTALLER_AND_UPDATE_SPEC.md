# Windows Installer, Provisioning Wizard and Update Specification

**Project:** A.U.R.A. — Artificial Unbound Reasoning Arena  
**Target path:** `docs/phase6/WINDOWS_INSTALLER_AND_UPDATE_SPEC.md`  
**Status:** Normative Specification  
**Phase:** 6.0 — Architecture and Distribution Design Gate  
**Parent documents:**
- `docs/phase6/CROSS_PLATFORM_RUNTIME_ADR.md`
- `docs/phase6/MODEL_LIFECYCLE_SPEC.md`
- `docs/phase6/HARDWARE_PROFILE_SPEC.md`
- `docs/phase6/MODEL_MANIFEST_SPEC.md`

**Primary target:** Windows x64 Installer & Application Setup  
**Document revision:** 1.0  
**Last updated:** 2026-07-21

---

## 1. Purpose

This specification defines the normative behavior for the Windows installation wizard, initial hardware-aware provisioning, application updates, repair procedures, and uninstallation.

---

## 2. Core Architectural Principle

> **"The installer performs initial hardware-aware provisioning; the application maintains permanent control over model store, performance profiles, models, compatible imports, updates, repair, and rollback."**

To prevent duplicate logic, **the installer and the desktop application share the exact same application service boundary** (`ModelProvisioningService`) and `ModelLifecycleManager`. The installer does not contain a secondary, independent implementation of model lifecycle, integrity checking, or hardware recommendation logic.

---

## 3. Initial Provisioning Wizard Flow

The initial setup wizard (executed during installation or on first desktop application boot) follows 15 explicit normative steps:

```text
1. Hardware Probe
       │
       ▼
2. Recommendation Profile Generation
       │
       ▼
3. Proposal Presentation (Backend, Models, Space, Rationale)
       │
       ▼
4. Model Store Directory Confirmation / Custom Selection
       │
       ▼
5. Optional Local GGUF Directory Scanning
       │
       ▼
6. Local Model Inspection & Classification (6 Levels)
       │
       ▼
7. User Action Selection (Adopt / Import / Download / Defer)
       │
       ▼
8. Model License Terms Acceptance
       │
       ▼
9. Disk Space Preflight Check
       │
       ▼
10. Resumable Download Execution (Missing Approved Artifacts)
       │
       ▼
11. Integrity & Format Verification (SHA-256 / GGUF Headers)
       │
       ▼
12. Atomic Managed Store Registration
       │
       ▼
13. Model Execution Plan Activation
       │
       ▼
14. Runtime Smoke Test
       │
       ▼
15. Provisioning Summary & Final Report
```

### 3.1 Step Details & Normative Requirements

1. **Hardware Probe:** `HardwareProbe` queries system RAM, dedicated VRAM, CPU architecture, instruction set extensions (AVX2/AVX512), and GPU backends (CUDA/Vulkan).
2. **Recommendation Generation:** `HardwareProfileBuilder` generates a `HardwareProvisioningProposal` containing recommended backend, variants, quantizations, and context sizes.
3. **Proposal Presentation:** UI displays hardware detected, recommended plan, estimated RAM/VRAM usage, required download space, and clear explainable rationale.
4. **Model Store Directory Selection:** User confirms default path (`%LOCALAPPDATA%\AURA\models`) or selects a custom directory path.
5. **Optional Directory Scanning:** User may point the wizard to existing local folders containing `.gguf` files.
6. **Local Model Inspection:** `ModelInspector` inspects headers and `IntegrityVerifier` computes hashes to classify local files into 6 normative levels (`exactVerifiedMatch`, `compatibleKnownVariant`, `compatibleUnverifiedImport`, `externallyOwnedBinding`, `incompatible`, `unknownReviewRequired`).
7. **User Action Selection:** User chooses whether to adopt/import compatible local files, download missing variants, or defer model acquisition to later.
8. **License Agreement:** User reviews and accepts applicable license terms for model variants requiring agreement.
9. **Space Preflight:** `ModelStore` verifies target disk free space (download size $+ 15\%$ safety margin).
10. **Resumable Download:** Missing approved artifacts are transferred via HTTP Range requests writing to `.partial` files under `/staging/`.
11. **Verification:** `IntegrityVerifier` checks SHA-256 and GGUF header consistency.
12. **Atomic Registration:** Files are committed to `/models/` and registered in `InstalledModelRegistry`.
13. **Plan Activation:** `ModelExecutionPlanResolver` maps logical roles to installed model variants and runtime loading requirements; the active runtime/session then creates the corresponding `ModelHandle`s.
14. **Runtime Smoke Test:** Executes a 1-token non-gameplay generation test to verify backend readiness.
15. **Final Report:** Displays summary, active backend, and launch options.

---

## 4. Shared Application Service Boundary

```text
┌──────────────────────────────────────┐     ┌──────────────────────────────────────┐
│     Windows Installer Wizard         │     │     App Settings / Setup Wizard      │
└──────────────────┬───────────────────┘     └──────────────────┬───────────────────┘
                   │                                            │
                   └─────────────────────┬──────────────────────┘
                                         │
                                         ▼
                     ┌──────────────────────────────────────┐
                     │       ModelProvisioningService       │
                     └──────────────────┬───────────────────┘
                                         │
                   ┌─────────────────────┴─────────────────────┐
                   ▼                                           ▼
       ┌──────────────────────┐                    ┌──────────────────────┐
       │ HardwareProfiler     │                    │ ModelLifecycleManager│
       └──────────────────────┘                    └──────────────────────┘
```

The `ModelProvisioningService` contract orchestrates:
- Hardware probe evaluation and proposal generation;
- Model store migration and validation;
- Local artifact scanning and classification;
- Download execution with user consent;
- Plan activation and smoke testing.

---

## 5. Offline & Zero-Download Setup Modes

1. **Zero-Download Mode:** The installer permits installation without downloading any model files. The app boots in offline deterministic mode or prompts for model configuration upon launch.
2. **Offline Local Setup:** The installer can consume pre-downloaded model artifacts or local GGUF directories provided on installation media or local drives without network access.
3. **No Implicit Network Access:** The installer **never initiates network requests** without explicit user consent.

---

## 6. Application Upgrade, Repair, and Uninstall

### 6.1 Application Upgrade
- Upgrading the A.U.R.A. executable or Flutter shell **preserves all existing managed model store contents**, custom store paths, configuration, audio packs, and replay logs.
- Existing verified models do not need to be re-downloaded upon app update.

#### 6.1.1 Aggiornamento automatico (installazioni fatte con l'installer)

Si attiva solo su una versione ufficiale installata con l'installer (nella cartella c'è `unins000.exe`), con il controllo degli
aggiornamenti acceso e l'opzione «Installa automaticamente», spenta per impostazione predefinita.

**Contratto tra versioni.** L'app vecchia avvia l'installer nuovo: parametri, nome del mutex e argomento di riapertura non si cambiano.

| Elemento | Significato |
|---|---|
| `/SILENT /SUPPRESSMSGBOXES /NOCANCEL /NORESTART /SP-` | si vede solo l'avanzamento, senza domande, annullamento o riavvio del PC |
| `/AURAUPDATE=1` | modalità aggiornamento; senza, l'installazione manuale si comporta come sempre |
| `/DIR=<cartella dell'app>` | cartella da aggiornare |
| `/LOG=<cartella updates>\install.log` | registro dell'installer |
| mutex `AURA_UPDATE_IN_PROGRESS_MUTEX` | esiste da quando l'installer parte fino alla sua uscita |
| `--after-update` | argomento con cui l'installer riapre l'app |

**Flusso.**

1. L'app scarica l'installer (circa 1 GB) con ripresa e ne controlla dimensione e SHA-256 contro l'elenco firmato.
2. Dopo il conto alla rovescia nel menu salva le impostazioni, ricalcola l'impronta, controlla lo spazio libero, scrive il segnaposto
   `installing.json` e avvia l'installer senza shell.
3. Aspetta il mutex fino a 2 minuti. Se non compare, resta aperta e segnala che l'installer è stato bloccato; altrimenti si chiude
   passando dal coordinatore di chiusura.
4. L'installer aspetta fino a 60 secondi che l'app sia chiusa.
5. Prima di copiare prova ad aprire in modo esclusivo ogni file della cartella e aspetta fino a 60 secondi quelli in uso. Se uno resta
   bloccato rinuncia senza cambiare nulla.
6. Alla fine, anche dopo una rinuncia o un errore, riapre l'app con `--after-update` (se non è già aperta): parte la versione che si trova
   sul disco. Finché il mutex esiste, l'app aperta senza quell'argomento esce subito.
7. La versione nuova elimina segnaposto e installer. Se invece trova il segnaposto per lo stesso file, l'aggiornamento non è riuscito:
   mostra [RIPROVA] e non ritenta da sola, nemmeno ai prossimi avvii.

**Limiti.**

- Su Windows A.U.R.A. non distingue le reti a consumo: il download parte su qualunque rete.
- Con il Controllo intelligente delle app attivo gli installer non firmati, come questo, possono essere bloccati.
- Se il PC si spegne durante la copia l'installazione può restare a metà: l'installer va rieseguito a mano.
- La `0.7.0` e le versioni precedenti non si aggiornano da sole: la prima versione con questa funzione si installa a mano.

### 6.2 Application Repair
- Repair mode verifies app binaries, runtime sidecars, and model store integrity.
- Corrupted model files are quarantined and re-downloaded or re-imported; intact models are left untouched.

### 6.3 Selective Uninstallation
- Uninstaller prompts the user with explicit checkboxes:
  - `[ ] Remove Application Executable and Runtime` (Checked by default)
  - `[ ] Remove Managed Model Store (%LOCALAPPDATA%\AURA\models)` (Unchecked by default)
  - `[ ] Remove Audio Assets and User Replays` (Unchecked by default)
- User models are never deleted during uninstallation unless explicitly checked by the user.

---

## 7. Windows Directory Layout Ownership & Precedence Rules

### 7.1 Directory Ownership Tripartition
1. **Program Files Directory (`C:\Program Files\AURA\`) [Read-Only / Installer Owned]**:
   - Holds application executable `aura.exe`, Inno Setup uninstaller `unins000.exe`, and optional baseline sidecar `bundled_runtime\llama-server.exe`.
   - Modifiable only with Administrator privileges during Windows setup or official application update installers.
2. **Local AppData Directory (`%LOCALAPPDATA%\AURA\`) [Read-Write / Application Owned]**:
   - Holds app-acquired sidecar binaries (`runtimes\build-b3500-win-x64\`), GGUF models (`models\`), atomic staging area (`staging\`), HTTP download cache (`cache\`), application/sidecar logs (`logs\`), local inventory (`installation_record.json`), and active session state (`active_state.json`).
   - Modifiable directly by the non-elevated user application without requiring UAC elevation.

### 7.2 Sidecar Execution Precedence Policy
When `DefaultApplicationBootstrap` resolves `executablePath`:
1. Check `active_state.json` for an active custom or app-acquired runtime build under `%LOCALAPPDATA%\AURA\runtimes\<build_id>\llama-server.exe`. If present, valid, and executable, select it (**Precedence 1**).
2. Fall back to the baseline bundled sidecar under `C:\Program Files\AURA\bundled_runtime\llama-server.exe` (**Precedence 2**).
3. If neither path exists or is executable, fail bootstrap with `ApplicationBootstrapFailure.executableNotFound`.

### 7.3 Artifact Retention & Uninstall Policy
- **Transient Cleanup:** The application does not clean `%LOCALAPPDATA%\AURA\staging\` upon startup. Model ingestion removes only the temporary folder of its own operation. The directory may hold user models, which are never touched.
- **Aggiornamenti dell'app:** tutto sta in `%LOCALAPPDATA%\AURA\updates`: l'installer in `package\` (la parte scaricata in
  `package\staging\`), il segnaposto `installing.json` e il registro `install.log`. La versione nuova elimina installer e segnaposto; la
  disinstallazione elimina l'intera cartella, anche in modalità silenziosa. L'aggiornamento non legge, non scrive e non pulisce mai
  `%LOCALAPPDATA%\AURA\staging`, che può contenere modelli dell'utente.
- **Uninstallation Retention:** The Inno Setup uninstaller defaults to preserving user models, runtimes, and replays in `%LOCALAPPDATA%\AURA\` to prevent accidental data loss when upgrading or reinstalling A.U.R.A.
