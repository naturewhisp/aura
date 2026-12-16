# A.U.R.A. — Artificial Unbound Reasoning Arena

A.U.R.A. è un'esperienza ludica e narrativa retro-futurista in cui il giocatore interpreta un hacker d'élite che tenta di infiltrarsi all'interno di una griglia di contenimento protetta da un'intelligenza artificiale guardiana (**PANOPTICON**).

Il progetto implementa un'architettura agentica a due livelli (Valutatore ed Attore) che traduce l'input narrativo libero in metriche di gioco deterministiche (Allerta, Imperativo, Controllo, Dissonanza, Risonanza) e modula il tono e le reazioni diegetiche del guardiano di conseguenza.

---

## 📁 Struttura del Progetto

Il workspace è organizzato come un monorepo Dart/Flutter composto dalle seguenti cartelle:

*   `lib/`: Il core engine deterministico in puro Dart. Contiene i modelli dati (`GameState`, `ActorCue`, `EvaluatorResolution`), gli agenti (`EvaluatorAgent`, `ActorAgent`) e i bridge di inferenza.
*   `app/`: L'applicazione grafica client sviluppata in **Flutter** (Windows; macOS sperimentale). Dispone di un layout desktop split-pane, fragment shader per glitch visivi sincronizzati con la dissonanza, runtime `llama-server` gestito e wizard di configurazione di runtime e modelli.
*   `bin/`: Gli eseguibili CLI e gli strumenti di simulazione:
    *   [aura_cli.dart](bin/aura_cli.dart): Un client di gioco colorato in console ad effetto macchina da scrivere.
    *   [run_simulation.dart](bin/run_simulation.dart): Esegue simulazioni batch automatiche o interattive per validare il bilanciamento matematico dei pilastri.
*   `test/`: Suite di test unitari, di integrazione ed avversari del core (oltre 850 test) per garantire la non-regressione dell'engine; `app/test/` contiene i test di widget e notifier dell'app Flutter (oltre 300).

---

## 🛠️ Requisiti e Installazione

### Prerequisiti e Distribuzione
*   **Distribuzione Ufficiale**: Scarica l'installer standalone (`aura_setup_vX.Y.Z.exe`) o il pacchetto portatile (`aura-vX.Y.Z-win-x64.zip`) dalla sezione [GitHub Releases](https://github.com/naturewhisp/aura/releases).
*   **Android**: dalla versione 0.7 anche come APK (`aura-vX.Y.Z-android-arm64.apk`). Vedi la [guida all'installazione](docs/ANDROID_INSTALL_GUIDE.md).
*   **Runtime Gestiti Incorporati**: A.U.R.A. include i runtime nativi multi-variante `llama-server` (CUDA 12, Vulkan e CPU AVX2) con selezione dinamica in base alle funzionalità hardware del sistema. Nessuna installazione esterna o server di inferenza terzo è richiesto.
*   **Cataloghi Modelli Firmati**: I modelli LLM raccomandati per l'Attore (PANOPTICON) e il Valutatore vengono scaricati ed ingeriti in modo sicuro tramite cataloghi firmati con tecnologia Ed25519 (RFC 8032) e canonicalizzazione JCS (RFC 8785).

---

## 📦 Pipeline di Packaging & Release (Fase 6.9)

A.U.R.A. utilizza una pipeline CI/CD automatizzata tramite **GitHub Actions**:

- **Continuous Integration (`.github/workflows/ci.yml`)**: Valida ad ogni Pull Request e Push su `main` e `fase6` la formattazione, l'analisi statica, la suite dei test ed effettua la build di verifica. La verifica macOS (`macos-verify.yml`) è on-demand.
- **Release Pipeline (`.github/workflows/release.yml`)**: Pipeline guidata che acquisisce i runtime deterministici, compila l'eseguibile Windows e l'installer Inno Setup, genera l'SBOM SPDX 2.3, firma i cataloghi, calcola i checksum SHA-256 e crea una **Draft Release** su GitHub per il collaudo manuale.
- **Workflow di Cleanup (`.github/workflows/cleanup-draft-release.yml`)**: Consente l'eliminazione sicura di candidate Draft Release e dei relativi tag temporanei.

Per maggiori dettagli consultare la [Guida Operativa di Release](docs/RELEASE_PROCESS.md) e la [Specifica di Pipeline](docs/phase6/RELEASE_PIPELINE_SPEC.md).

---

## 🚀 Come Eseguire il Progetto

### 1. Eseguire la Test Suite
Per verificare l'integrità del nucleo matematico ed i parser XML:
```powershell
dart test
```

### 2. Giocare via Terminale (CLI)
Per avviare la slice giocabile autonoma a riga di comando:
```powershell
dart bin/aura_cli.dart
```

### 3. Avviare la Simulazione di Bilanciamento
Per simulare partite automatiche o percorsi statici precostituiti (es. percorso di vittoria o di sconfitta per allerta):
```powershell
dart bin/run_simulation.dart --mode=static --path=victory
dart bin/run_simulation.dart --mode=interactive --turns=10
```

### 4. Eseguire il Client Grafico (Flutter app)
Spostati nel sottoprogetto `/app` ed esegui:
```powershell
cd app
flutter run -d windows
```

---

## 🎮 Meccaniche di Gioco & Telemetria

*   **Pillole di Vittoria:** Apri il varco e poi dai l'ordine («apri la griglia»). Per aprirlo ottieni un allineamento bilanciato dei tre pilastri di contenimento (`Imperativo`, `Controllo`, `Dissonanza`):
    1. La media aritmetica dei tre pilastri deve essere $\ge 80$.
    2. Nessun singolo pilastro deve essere inferiore a $50$.
    3. Il livello di allerta di sistema deve essere inferiore alla tolleranza dinamica: $\text{MaxAlert} = 30 + (\text{MediaPilastri} - 80) \times 2$.
*   **Pillole di Sconfitta:** Se l'allerta di PANOPTICON raggiunge o supera $100$, la griglia si chiude permanentemente e verrai disconnesso ed espulso.
*   **Replay Logs:** Tutte le partite reali nel client grafico generano un file JSON di telemetria salvato in `AppData\Roaming\aura\replays\`, con provenance del runtime osservato. Solo le sessioni umane con provenance scientificamente completa (modelli gestiti, SHA-256 e quantizzazione verificati) sono candidabili al futuro fine-tuning LoRA; tutorial e replay storici ne sono esclusi.
*   **Reasoning disattivato:** i processi `llama-server` gestiti vengono avviati con `--reasoning off`, per mantenere la latenza di un turno nell'ordine di pochi secondi su GPU.

---

## 📄 Licenza

Il codice di A.U.R.A. è distribuito con [licenza MIT](LICENSE). Fanno eccezione:

*   **Lessico degli accenti** ([italian_stress_wiktionary.dart](lib/src/speech/italian_stress_wiktionary.dart)): deriva da Wiktionary ed è sotto [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
*   **Musica ed effetti sonori** (`distribution/audio/`, `app/assets/audio/`): musiche generate da NatureWhisp con Suno AI (piano Pro), effetti di NatureWhisp. Non sono coperti dalla licenza MIT e sono distribuiti come parte del gioco.
*   **Componenti di terze parti** inclusi nei pacchetti: valgono le rispettive licenze, elencate in [THIRD_PARTY_NOTICES.txt](distribution/THIRD_PARTY_NOTICES.txt).
