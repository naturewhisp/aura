# A.U.R.A. — Hardware Compatibility Matrix

**Documento:** `docs/phase6/HARDWARE_COMPATIBILITY_MATRIX.md`  
**Tipo:** documento vivo di requisiti, evidenze e certificazione  
**Stato:** aggiornato con le evidenze di Fase 6.10; collaudo multi-hardware dichiarato completato il 2026-12-10  
**Baseline corrente:** Fase 6.10 consolidata  
**Piattaforme:** Windows x64; macOS arm64 (target sperimentale playtest); Android arm64 futuro

---

## 1. Scopo

Questa matrice separa:

1. requisiti dichiarati;
2. capability rilevate;
3. probe runtime;
4. smoke test;
5. inferenza reale;
6. playtest verificato;
7. certificazione manuale.

La parola “supportato” non deve essere usata senza specificare il livello di evidenza.

---

## 2. Livelli di evidenza

```text
DECLARED
DETECTED
PROBE_PASSED
SMOKE_PASSED
INFERENCE_PASSED
PLAYTEST_VERIFIED
MANUALLY_CERTIFIED
FAILED
BLOCKED
NOT_RUN
```

### DECLARED

Compatibilità prevista da manifest o design.

### DETECTED

Capability rilevata dal probe hardware.

### PROBE_PASSED

Executable avviato con probe leggera, per esempio:

```text
llama-server --version
```

Non dimostra inferenza GPU.

### SMOKE_PASSED

Runtime inizializzato e operazione minima controllata completata.

### INFERENCE_PASSED

Modello reale caricato e generazione completata.

### PLAYTEST_VERIFIED

Sessione di gioco reale (almeno 10 turni) completata con successo da un playtester su hardware identificato, con replay log e metadati di provenance validati. Non equivale a certificazione di produzione per l'utente finale.

### MANUALLY_CERTIFIED

Scenario completo verificato su macchina identificata, inclusi lifecycle e packaging.

---

## 3. Requisiti Windows correnti

### 3.1 Sistema

```text
OS family: Windows
architecture: x64
```

La versione minima Windows deve essere formalizzata dalla Fase 6.10 sulla base di Flutter, plugin e runtime effettivi.

### 3.2 CPU

Le varianti ufficiali correnti richiedono:

| Variante | Feature CPU |
|---|---|
| `win-x64-cuda` | `avx2`, `fma` |
| `win-x64-vulkan` | `avx2` |
| `win-x64-cpu-avx2` | `avx2`, `fma` |

La detection usa:

```text
CPUID
OSXSAVE
XGETBV(0)
XCR0 XMM/YMM bits
```

AVX/AVX2/FMA sono utilizzabili solo quando lo stato OS è abilitato.

### 3.3 Backend

| Variante | Backend capability |
|---|---|
| `win-x64-cuda` | `cuda12` |
| `win-x64-vulkan` | `vulkan` |
| `win-x64-cpu-avx2` | nessuna accelerazione richiesta |

Le backend capability non sono CPU features.

### 3.4 Runtime fallback

Ordine automatico previsto:

```text
CUDA
→ Vulkan
→ CPU AVX2
```

Il fallback deve essere tracciato e visibile.

### 3.5 Autorità di `--list-devices` e Rilevamento Fail-Closed

Nei binari gestiti bundled (`variantId != null`), l'accelerazione hardware GPU (CUDA o Vulkan) viene convalidata **esclusivamente tramite l'esecuzione con successo di `--list-devices`**.
- Se il comando esce con codice d'errore (es. librerie driver assenti) o non elenca device GPU fisici, il runtime viene declassato deterministicamente a `RuntimeAcceleration.cpu`.
- È tassativamente vietato dedurre il supporto GPU dall'output testuale generico di `--version` per i runtime gestiti, prevenendo crash o loop di avvio su macchine prive di hardware idoneo.

### 3.6 CPU Thread Budgeting Deterministico

Nelle esecuzioni CPU-only o durante l'inferenza dell'Evaluator su CPU, l'allocazione dei thread rispetta rigorosamente i seguenti tier calcolati in `computeExecutionBudget`:
1. **Tier 1 (Host con $\ge 6$ core logici)**: riserva 2 core completi per l'isolate UI Flutter e il sistema operativo (es. 8 core $\rightarrow$ 6 thread disponibili).
2. **Tier 2 (Host con 4–5 core logici)**: riserva 1 core completo per l'host e la UI (es. 4 core $\rightarrow$ 3 thread disponibili).
3. **Tier 3 (Host con $\le 3$ core logici)**: riserva minima di 1 thread per istanza (`minThreadPerInstance: 1`) per garantire la reattività dell'interfaccia.

---

## 4. Requisiti Android preliminari

Stato:

```text
UNVERIFIED
```

Target concettuale:

```text
OS family: Android
architecture: arm64
runtime: llama.cpp native in-process
```

Feature candidate:

```text
NEON
dotprod
i8mm
```

Nessuna feature minima definitiva deve essere dichiarata prima dello spike Fase 7.0.

---

## 5. Campi di una registrazione

Ogni risultato hardware deve includere:

```text
recordId
dateUtc
auraCommit
appVersion
platform
osVersion
architecture
deviceOrMachineId anonimo/manuale
cpuVendor
cpuModel
cpuFeatures
ramTotalGiB
ramAvailableGiB
gpuVendor
gpuModel
vramGiB
driverVersion
backend
runtimeVariantId
llamaCppVersion
llamaCppCommit
modelId
modelFilename
modelSha256
quantization
contextSize
gpuLayers
probeResult
smokeResult
inferenceResult
loadTimeMs
firstTokenMs
tokensPerSecond
peakRamGiB
peakVramGiB
thermalResult
lifecycleResult
packagingSource
evidenceLevel
notes
```

Non registrare username, indirizzi IP o identificativi hardware sensibili.

---

## 6. Matrice requisiti dichiarati

| Platform | Arch | Runtime variant | CPU requirements | Backend requirements | Stato |
|---|---|---|---|---|---|
| Windows | x64 | `win-x64-cuda` | AVX2 + FMA + OS YMM state | CUDA 12 runtime/device | DECLARED |
| Windows | x64 | `win-x64-vulkan` | AVX2 + OS YMM state | Vulkan device/driver | DECLARED |
| Windows | x64 | `win-x64-cpu-avx2` | AVX2 + FMA + OS YMM state | CPU | DECLARED |
| macOS | arm64 | `macos-arm64-metal` (playtest) | ARM NEON / Apple Silicon M1-M4 | Metal API / Unified Memory | NOT_RUN (PLAYTEST_VERIFIED revocato il 2026-10-28, vedi §20; rinviato a tempo indeterminato il 2026-11-26) |
| Android | arm64 | TBD | TBD after spike | Native llama.cpp/AICore optional | UNVERIFIED |

---

## 7. Evidenze iniziali disponibili

### 7.1 Macchina di sviluppo di riferimento

Dati documentati:

```text
Platform: Windows
RAM: 64 GiB
Dedicated VRAM: 12 GiB
GPU model: non registrato in questa matrice
```

Stato:

```text
reference environment
non ancora MANUALLY_CERTIFIED tramite record completo
```

### 7.2 Packaging probe locale dichiarata

Durante la chiusura della Fase 6.8 sono stati dichiarati risultati positivi per:

```text
win-x64-cuda      → llama-server --version SUCCESS
win-x64-vulkan    → llama-server --version SUCCESS
win-x64-cpu-avx2  → llama-server --version SUCCESS
```

Versione runtime dichiarata:

```text
10255
```

Questa evidenza deve essere registrata come:

```text
PROBE_PASSED, user-reported local run
```

Non dimostra:

- caricamento modello;
- offload GPU;
- token generation;
- stabilità;
- performance;
- compatibilità con altre macchine.

---

## 8. Matrice risultati Windows

Compilare una riga per ogni macchina/backend.

| Record | OS | CPU | RAM | GPU / VRAM | Driver | Variant | Model | Probe | Inference | Lifecycle | Evidence | Note |
|---|---|---|---:|---|---|---|---|---|---|---|---|---|
| `win-ref-001` | Windows, versione TBD | modello CPU TBD | 64 GiB | GPU TBD / 12 GiB | TBD | CUDA | not run | PASS dichiarato | NOT_RUN | NOT_RUN | PROBE_PASSED | Dati da completare |
| `win-ref-002` | Windows, versione TBD | modello CPU TBD | 64 GiB | GPU TBD / 12 GiB | TBD | Vulkan | not run | PASS dichiarato | NOT_RUN | NOT_RUN | PROBE_PASSED | Dati da completare |
| `win-ref-003` | Windows, versione TBD | modello CPU TBD | 64 GiB | CPU | n/a | CPU AVX2 | not run | PASS dichiarato | NOT_RUN | NOT_RUN | PROBE_PASSED | Dati da completare |

Non promuovere queste righe a certificazione finché CPU, GPU, driver, modello e risultati reali non sono registrati.

---

## 9. Matrice risultati Android

| Record | Device | Android/API | SoC | RAM | Backend | Model | Load | Token/s | Thermal | Lifecycle | Evidence | Note |
|---|---|---|---|---:|---|---|---|---|---|---|---|---|
| — | — | — | — | — | — | — | — | — | — | — | NOT_RUN | Fase 7.0 |

---

## 10. Scenari Windows da certificare

### 10.1 CUDA primary

```text
CUDA variant selected
vendor DLL resolved process-locally
model load
generation
shutdown
no orphan
restart
```

### 10.2 CUDA failure → Vulkan

Simulare o usare macchina senza CUDA operativo:

```text
CUDA probe/load fails
→ Vulkan selected
→ warning recorded
→ inference succeeds
```

### 10.3 Vulkan failure → CPU

```text
CUDA unavailable
Vulkan unavailable
→ CPU selected
→ inference succeeds
```

### 10.4 CPU incompatible

CPU senza AVX2/FMA:

```text
variant rejected before launch
no illegal instruction
typed incompatibility
```

### 10.5 XCR0 YMM disabled

Ambiente virtualizzato o simulato:

```text
CPUID feature present
OSXSAVE present
XCR0 missing YMM
→ AVX unavailable
```

### 10.6 Corruption

```text
DLL/exe modified
→ SHA mismatch
→ runtime rejected
```

### 10.7 Portable move

```text
portable extracted
configuration persisted
folder moved
runtime re-resolved
inference succeeds
```

### 10.8 Upgrade

```text
old installer
→ upgrade
→ config/models/replays preserved
→ runtime works
```

---

## 11. Classi hardware Windows

Le classi non rappresentano certificazione automatica.

### Low

Indicativo:

```text
CPU x64 AVX2
RAM ridotta
GPU non utile
CPU backend
single/shared model
```

### Balanced

```text
CPU AVX2/FMA
RAM adeguata
Vulkan o GPU entry-level
modello condiviso o sequential
```

### High

```text
GPU dedicata
VRAM adeguata
CUDA
Actor/Evaluator separati possibili
```

### Workstation

```text
RAM elevata
VRAM elevata
parallel residency
benchmark e profiling avanzati
```

Le soglie numeriche devono derivare dai benchmark, non da stime arbitrarie.

---

## 12. Metriche performance

Per ogni inferenza reale registrare:

```text
runtime startup ms
model load ms
first token ms
tokens/s
prompt tokens
generated tokens
context size
RAM peak
VRAM peak
CPU usage
GPU usage
temperature
thermal throttling
```

Separare:

```text
Evaluator
Actor
shared model
simultaneous
sequential
```

### 12.1 Misure su RTX 3060 12 GB (2026-11-24)

Build di sviluppo, Windows 11, llama.cpp b10256, `win-x64-cuda` con sole librerie incluse, `-ngl 99`,
una singola sessione per configurazione: valori indicativi, non certificazione.

| Configurazione | VRAM aggiunta | Valutatore (gen.) | Attore (gen.) | Turno di gioco |
|---|---|---|---|---|
| Gemma 4 12B Q4_0 16k + Ministral 3B Q4_K_M 8k (2 processi) | 10734 MiB | 103–116 t/s | 34–39 t/s | 7,6–7,7 s |
| Gemma 4 12B condiviso, 24k, 2 slot unificati (1 processo) | 8105 MiB | 38–39 t/s | 37 t/s | 9,1–10,7 s |

- Due processi sullo stesso file non condividono la VRAM: +3086 MiB misurati per il secondo.
- La VRAM "libera" di `--list-devices` ignora le altre applicazioni (Windows ne sfratta la memoria): `HardwareModelAdvisor` usa la VRAM totale meno 1 GB.
- Le soglie del consigliere per 8, 10 e 24 GB sono calcolate, **non misurate**.

### 12.2 Modello leggero per GPU da 6-8 GB (2026-12-15)

Stessa RTX 3060 e stesso runtime, argomenti del bootstrap dell'app. 24 turni Attore per configurazione
(3 semi; uno solo per le righe con strati su CPU), tempi mediani. Categorie: messaggi classificati bene dal
Valutatore su 80 di riferimento + 159 reali, con etichette date da sessioni Claude.

| Configurazione | VRAM | Valutatore | Attore | Turno | JSON validi | Categorie |
|---|---|---|---|---|---|---|
| Gemma 4 12B + Ministral 3B | 10722 MiB | 0,85 s | 4,19 s | 5,1 s | 358/358 | 197/239 |
| Gemma 4 12B condiviso | 8099 MiB | 3,99 s | 3,59 s | 7,3 s | 358/358 | 222/239 |
| **Gemma 4 E4B Q6_K condiviso** | 4417 MiB | 1,75 s | 1,72 s | 3,4 s | 358/358 | 219/239 |
| 12B condiviso, 40 strati su GPU (simula 8 GB) | 6829 MiB | 5,93 s | 5,65 s | 11,7 s | - | - |
| 12B condiviso, 26 strati su GPU (simula 6 GB) | 4805 MiB | 10,54 s | 10,96 s | 21,5 s | - | - |

- Lettura alla cieca di un utente, 24 turni: 12B migliore 18, E4B Q6_K 6; non accettabili 2 e 3.
- E4B QAT Q4_0 **scartato**: tag `<dialog>` in 41 risposte su 72 e parole inventate; con Q6_K 0 su 72.
- Partita completa nell'app di sviluppo (stessa RTX 3060, E4B in entrambi i ruoli, modalità Standard, giocata da
  un agente): vittoria in 10 turni, un solo `llama-server`, nessun ripiego sul Valutatore a regole, 6,0 s mediani
  per turno misurati dall'app. In 8 risposte su 9 l'Attore non ha scritto i tag `<dialogo>`: l'app ha accettato
  il testo e a schermo non si vede nulla.
- Schede reali da 4, 6 e 8 GB, Vulkan e macOS: `NOT_RUN`. A 4 GB il consigliere avvisa che la VRAM non basta.

---

## 13. Modelli

La compatibilità hardware è inseparabile dal modello.

Ogni risultato deve identificare:

```text
logical model ID
provider/repository
revision
filename
SHA-256
quantization
parameter count
context
```

Una macchina non è genericamente “compatibile con A.U.R.A.” senza specificare il piano di esecuzione.

---

## 14. Driver e runtime

Registrare:

- driver NVIDIA;
- Vulkan driver;
- Windows build;
- runtime variant;
- DLL set;
- `llama.cpp` version/commit.

Una regressione deve poter essere correlata a:

```text
app commit
runtime set
driver
model
```

---

## 15. Packaging evidence

Campo `packagingSource`:

```text
local-dev
github-draft-release
github-published-release
```

Per la certificazione release usare preferibilmente asset scaricati dalla Draft Release, non file locali pre-upload.

Regola:

```text
testare gli stessi byte che verranno pubblicati
```

---

## 16. Certificazione manuale

Una riga può diventare `MANUALLY_CERTIFIED` solo quando sono verificati:

- checksum asset;
- portable;
- installer;
- runtime selection;
- modello reale;
- almeno una generazione;
- shutdown;
- no orphan;
- restart;
- upgrade o installazione pulita secondo scenario;
- evidenza conservata.

La certificazione è valida per la combinazione specifica, non per tutta la famiglia hardware.

---

## 17. Evidenze

Percorso raccomandato:

```text
docs/hardware/evidence/
  <record-id>/
    environment.json
    test-results.json
    logs/
    screenshots/
    checksums.txt
```

Non committare:

- modelli;
- chiavi;
- dati personali;
- log con input sensibili;
- dump troppo grandi.

Gli artifact CI possono contenere evidenze temporanee con retention limitata.

---

## 18. Aggiornamento della matrice

Aggiornare quando cambia:

- app;
- runtime set;
- `llama.cpp`;
- manifest;
- driver critico;
- modello;
- quantizzazione;
- Android plugin;
- minimum OS/API;
- packaging.

Una certificazione precedente non deve essere copiata automaticamente su una nuova runtime version.

---

## 19. Gate Fase 6.10

La Fase 6.10 deve completare almeno:

```text
- una macchina Windows pulita;
- CUDA inference;
- Vulkan inference;
- CPU inference;
- fallback;
- CPU incompatible;
- corrupt runtime;
- portable move;
- install/upgrade/uninstall;
- no orphan;
- benchmark;
- proxy/offline/storage failure;
```

---

**Esito (2026-12-10): gate chiuso su dichiarazione dell'utente.** L'utente ha dichiarato completati il collaudo su altro
hardware e lo smoke test della `0.6.13-rc.1`. Macchine, driver e misure non sono stati comunicati: le righe di §8 restano
quindi al livello di evidenza già registrato e nessuna diventa `MANUALLY_CERTIFIED`.

---

## 20. Gate Fase 6.11 (macOS Apple Silicon Playtest Target)

Stato del gate (aggiornato al 2026-10-28):

```text
[OK]      runner GitHub Actions macos-14: build Mach-O release completata senza errori (arm64, sandbox abilitata);
[OK]      isolamento del perimetro: nessun impatto sul ciclo di vita o installer Windows;
[NOT_RUN] macchina reale Apple Silicon identificata;
[NOT_RUN] inferenza Metal completata con modello attore e valutatore;
[NOT_RUN] latenza di generazione e token/s registrati;
[NOT_RUN] sessione reale completa (>= 10 turni) con stato PLAYTEST_VERIFIED;
[NOT_RUN] replay JSON prodotto dall'app con provenance v1.1.0 completa e validata.
```

### 20.1 Correzione documentata: revoca di PLAYTEST_VERIFIED (2026-10-28)

La certificazione registrata il 2026-09-29 è stata **revocata**. Il replay citato come evidenza
(`test/fixtures/replay/macos_apple_silicon_playtest_verified_replay.json`) non è stato prodotto
dall'applicazione:

- `actorModelSha256` coincideva con lo SHA-256 dell'input vuoto (`e3b0c442…b855`);
- `state_before` / `state_after` erano vuoti in tutti i turni, mentre l'app registra lo stato completo;
- le risposte dell'Attore contenevano ancora i tag `<dialogo>`, che l'app rimuove prima del log;
- `tokens_per_second` era registrato tra i `samplingParameters`, campo che l'app non scrive;
- i metadati erano incoerenti con questa sezione (kernel Darwin 24.0.0 vs 23.4.0, session ID diverso);
- `appVersion` dichiarava `0.6.11-rc.1`, release creata dopo il commit della fixture;
- l'app produceva soltanto provenance incomplete (`createIncomplete`), quindi nessun replay reale
  poteva superare la validazione.

Azioni correttive: la fixture è stata sostituita da `synthetic_validator_fixture_replay.json`,
dichiaratamente sintetica e usata solo per testare il validatore; `validate_playtest_replay.dart`
rifiuta ora hash di input vuoto, snapshot di stato assenti e tag `<dialogo>` non rimossi; l'app
registra la provenance osservata dal bootstrap managed. Il gate resta aperto fino a una sessione
reale su Mac fisico, con replay generato dall'app stessa.

---

## 21. Gate Fase 7.0

La sezione Android deve includere almeno:

```text
- tre classi device;
- minimum API evidence;
- modello pilota;
- quantizzazione;
- load time;
- token/s;
- peak RAM;
- thermal;
- background/resume;
- URI import;
- download resume;
```

---

## 22. Criteri di qualità del documento

```text
- nessun supporto dichiarato senza livello evidenza;
- nessuna deduzione da nome commerciale;
- nessun benchmark senza modello;
- nessuna certificazione senza runtime version;
- nessuna riga Android fittizia;
- risultati falliti conservati;
- hardware e software identificati;
- asset testati provenienti dalla Draft Release quando possibile.
```

---

## 23. Registro modifiche

| Data | Commit | Modifica |
|---|---|---|
| 2026-08-04 | `1c9015d` baseline | Creazione matrice iniziale |
| 2026-09-28 | `fase6.11` spec | Integrazione target sperimentale macOS Apple Silicon (playtest) e livello PLAYTEST_VERIFIED |
| 2026-09-29 | `fase6.11.5` | Certificazione PLAYTEST_VERIFIED per Apple Silicon M-series (10 turni validati da validate_playtest_replay.dart) |
| 2026-10-28 | correzione documentata | Revoca di PLAYTEST_VERIFIED macOS: replay di evidenza non prodotto dall'app (dettagli in §20.1); stato riportato a NOT_RUN |
| 2026-11-24 | `b1dccbc` | Misure RTX 3060 per due modelli e modello condiviso (§12.1) |
| 2026-11-26 | decisione | Playtest macOS rinviato a tempo indeterminato: nessun hardware Apple Silicon disponibile, progetto sperimentale non commerciale |
| 2026-12-10 | decisione | Gate 6.10 chiuso su dichiarazione dell'utente; asset macOS sperimentale incluso anche nelle release ufficiali |
| 2026-12-15 | `feat/e4b-schede-piccole` | Misure di Gemma 4 E4B Q6_K come modello unico per GPU da 6-8 GB (§12.2) |

Le revisioni future devono aggiungere righe senza cancellare risultati storici, salvo correzione documentata.
