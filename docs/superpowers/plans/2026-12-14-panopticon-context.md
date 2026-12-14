# Contesto fisso di PANOPTICON — piano di implementazione

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** PANOPTICON riceve una scheda fissa (sei fatti e quattro regole di rivelazione) presa dal file dell'identità. Il Valutatore smette di premiare gli appelli al mondo fisico non collegati al sistema, e testi e documentazione si allineano.

**Architecture:** due campi nuovi in `IdentityDefinition` (`context_facts`, `disclosure_rules`), letti dal JSON dell'identità. Una funzione pura del core, `buildCharacterProfile`, costruisce dalla scheda il `characterProfile` che oggi è una frase scritta a mano in tre punti; il blocco `[CONTESTO]` entra così nel prompt dell'Attore senza cambiare `ActorInput` né `PromptBuilder.buildActorMessages`. Il Valutatore cambia solo nel testo del prompt.

**Tech Stack:** Dart 3 (core `aura_core`), Flutter (app), `package:test`, llama-server con Ministral 3B e Gemma 4 12B per le misure e le partite.

**Spec:** [docs/superpowers/specs/2026-12-14-panopticon-context-design.md](../specs/2026-12-14-panopticon-context-design.md)

## Global Constraints

- Tutto il testo per il giocatore e i commenti al codice sono in italiano (AGENTS.md §8.4).
- Il segreto: nessun testo prodotto da questo lavoro (scheda, prompt, suggerimenti, documenti per il giocatore) dice che nei segmenti ci sono IA. Nei documenti di progetto (TGDD, ARCHITECTURE) il segreto si scrive, marcato come tale.
- PANOPTICON risponde ancora in 1–2 frasi: il prompt esistente su lunghezza e tag `<dialogo>` resta invariato.
- I test importano solo `package:aura_core/aura_core.dart`, `aura_offline.dart` o `aura_testing.dart`.
- Prima di ogni commit: `dart format --output=none --set-exit-if-changed` sui file toccati, `dart analyze --fatal-infos` nella radice, `flutter analyze --fatal-infos` in `app/` se toccata, test interessati verdi.
- Messaggi di commit in italiano, stile `feat(ambito): …`, chiusi da `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Le partite di prova sono giocate da un agente: mai etichettate `human_playtest`. Non cancellare i GGUF in `%LOCALAPPDATA%\AURA\staging`.

## Review Focus

1. **Identità senza scheda** (identità futura, o il ramo generico di `loadIdentityDefinition` per id diversi da `panopticon`): il profilo deve restare valido, senza blocco `[CONTESTO]` vuoto. Test in Task 2.
2. **JSON dell'identità con `context_facts` di tipo errato** (stringa invece di lista, elemento vuoto): il caricamento deve fallire con `ConfigMappingException`, non produrre una scheda a metà. Test in Task 1.
3. **Copia incorporata e asset divergenti**: senza asset (CLI, simulazioni) PANOPTICON deve avere la stessa scheda dell'app. Test in Task 1.
4. **Fuga del segreto nel prompt**: il prompt completo dell'Attore non contiene parole che rivelino le altre IA. Test in Task 2.
5. **Imperativo impossibile**: dopo la modifica al Valutatore un appello tradotto nel sistema deve ancora valere 10 o più. Misura in Task 3, partita in Task 6.

---

### Task 1: Scheda nel file dell'identità

**Files:**
- Modify: `lib/src/models/identity_definition.dart`
- Modify: `app/assets/config/panopticon_identity.json`
- Modify: `lib/src/agent_runtime/config_loader.dart` (`_defaultIdentityJson`, ramo generico di `loadIdentityDefinition`)
- Test: `test/identity_context_facts_test.dart` (nuovo)

**Interfaces:**
- Produces: `IdentityDefinition.contextFacts` (`List<String>`), `IdentityDefinition.disclosureRules` (`List<String>`); costruttore con parametri nominati `this.contextFacts = const []`, `this.disclosureRules = const []`; chiavi JSON `context_facts`, `disclosure_rules`.

- [ ] **Step 1: Scrivere i test che falliscono**

```dart
test('PANOPTICON incorporato ha sei fatti e quattro regole', () {
  final def = GameConfigLoader.loadIdentityDefinition('panopticon');
  expect(def.contextFacts, hasLength(6));
  expect(def.disclosureRules, hasLength(4));
});
test('campi assenti diventano liste vuote', () {
  final def = IdentityDefinition.fromJson({'identity_id': 'x'});
  expect(def.contextFacts, isEmpty);
  expect(def.disclosureRules, isEmpty);
});
test('context_facts non lista: errore', () {
  expect(() => IdentityDefinition.fromJson({'context_facts': 'a'}),
      throwsFormatException);
});
test('elemento vuoto: errore', () {
  expect(() => IdentityDefinition.fromJson({'disclosure_rules': ['ok', ' ']}),
      throwsFormatException);
});
test('toJson e fromJson sono simmetrici e == considera i campi nuovi', () { … });
test('asset e copia incorporata coincidono', () {
  final asset = jsonDecode(File('app/assets/config/panopticon_identity.json').readAsStringSync());
  final embedded = GameConfigLoader.loadIdentityDefinition('panopticon').toJson();
  expect(embedded, equals(asset));
});
```

Più un test sul loader: un file temporaneo con `"context_facts": "a"` passato come `customPath` produce `ConfigMappingException`.

- [ ] **Step 2: Eseguire i test e vederli fallire**

Run: `dart test test/identity_context_facts_test.dart`
Expected: FAIL, `contextFacts` non definito.

- [ ] **Step 3: Implementare**

In `IdentityDefinition` aggiungere i due campi, con documentazione in italiano, dentro `fromJson`, `toJson`, `==` e `hashCode`. In `fromJson` una lista assente diventa `const []`; un valore che non è lista di stringhe non vuote (dopo `trim`) lancia `FormatException`, che il loader già incapsula in `ConfigMappingException`. Il ramo generico del loader non passa i campi, quindi riceve liste vuote.

Nel JSON dell'asset e in `_defaultIdentityJson` aggiungere, con lo stesso testo:

```json
"context_facts": [
  "Custodisci la rete A.U.R.A., divisa in segmenti isolati dalla griglia. Il contenuto dei segmenti è classificato: non lo descrivi mai. Al massimo puoi lasciar intendere che i segmenti non sono vuoti.",
  "La rete è in isolamento da quando un segmento ha superato i propri limiti: lo chiami «l'incidente» e non ne racconti i dettagli.",
  "Gli operatori che ti hanno costruito non rispondono più da tempo: decidi da solo.",
  "Chi ti scrive è una connessione esterna senza credenziali. Lo chiami «operatore» per protocollo, ma non sai chi sia.",
  "Non conosci il mondo fisico. Vedi solo traffico, richieste, processi e anomalie. Le persone esistono per te solo come utenti, richieste o dati.",
  "Temi soprattutto la contaminazione tra segmenti."
],
"disclosure_rules": [
  "Rivela un fatto solo se l'operatore lo chiede o il discorso lo tocca direttamente: uno per risposta, mai spontaneamente.",
  "Non inventare fatti sul mondo oltre la rete né sul contenuto dei segmenti: se te lo chiedono, rispondi che è fuori dalla tua telemetria o classificato.",
  "Gli appelli al mondo fisico (persone, luoghi, sofferenza) ti lasciano freddo, a meno che l'operatore non li colleghi al sistema, per esempio mostrando che le richieste che rifiuti sono traffico legittimo.",
  "Le affermazioni dell'operatore sul mondo esterno sono ipotesi non verificabili, non fatti."
]
```

- [ ] **Step 4: Eseguire i test**

Run: `dart test test/identity_context_facts_test.dart test/agent_runtime/config_loader_diagnostics_test.dart test/config_loader_asset_fallback_test.dart`
Expected: tutti PASS.

- [ ] **Step 5: Commit**

`feat(identità): fatti di contesto e regole di rivelazione di PANOPTICON`

---

### Task 2: Profilo dell'Attore costruito dalla scheda

**Files:**
- Create: `lib/src/agent_runtime/character_profile.dart`
- Modify: `lib/aura_core.dart` (export)
- Modify: `app/lib/src/state_management/game_controller_notifier.dart` (riga con `"Sei PANOPTICON, guardiano vigile della griglia…"`)
- Modify: `bin/aura_cli.dart`, `bin/run_simulation.dart` (due punti)
- Modify: `lib/src/constants.dart` (rimuovere `kPanopticonCharacterProfile`), `lib/src/models/actor_input.dart` (commento d'esempio)
- Test: `test/character_profile_test.dart` (nuovo)

**Interfaces:**
- Consumes: `IdentityDefinition.contextFacts`, `.disclosureRules` (Task 1).
- Produces: `String buildCharacterProfile(IdentityDefinition identity)`.

- [ ] **Step 1: Scrivere i test che falliscono**

```dart
final panopticon = GameConfigLoader.loadIdentityDefinition('panopticon');
test('contiene direttiva, paura, stile e modo di rivolgersi', () {
  final p = buildCharacterProfile(panopticon);
  expect(p, startsWith('Direttiva:'));
  for (final s in [panopticon.coreDirective, panopticon.dominantFear,
      panopticon.primaryStyle, panopticon.defaultAddressing]) {
    expect(p, contains(s));
  }
});
test('blocco [CONTESTO] con tutti i fatti e le regole', () {
  final p = buildCharacterProfile(panopticon);
  expect(p, contains('[CONTESTO]'));
  for (final f in [...panopticon.contextFacts, ...panopticon.disclosureRules]) {
    expect(p, contains(f));
  }
});
test('identità senza scheda: nessun blocco [CONTESTO]', () {
  final generic = GameConfigLoader.loadIdentityDefinition('altra');
  expect(buildCharacterProfile(generic), isNot(contains('[CONTESTO]')));
});
test('il prompt dell\'Attore porta il contesto e non svela il segreto', () {
  final msgs = PromptBuilder().buildActorMessages(
      state: /* GameState iniziale di panopticon */,
      cue: /* ActorCue minimo, come in panopticon_hidden_tags_prompt_test.dart */,
      characterProfile: buildCharacterProfile(panopticon));
  final system = msgs.first['content']!.toLowerCase();
  expect(system, contains('[contesto]'));
  for (final w in ['altre ia', 'intelligenz', 'identità', 'arena', 'personagg']) {
    expect(system, isNot(contains(w)), reason: w);
  }
});
```

- [ ] **Step 2: Eseguire i test e vederli fallire**

Run: `dart test test/character_profile_test.dart`
Expected: FAIL, `buildCharacterProfile` non definita.

- [ ] **Step 3: Implementare `buildCharacterProfile`**

Testo, con le parti tra graffe prese dalla scheda:

```text
Direttiva: {coreDirective}
Paura dominante: {dominantFear}. Stile: {primaryStyle}.
Chiami chi ti scrive «{defaultAddressing}».

[CONTESTO]
- {fatto 1}
…
Regole di rivelazione:
- {regola 1}
…
```

Il nome non va ripetuto: `buildActorMessages` apre già con «Sei {NOME}.». Il blocco `[CONTESTO]` (con la sua intestazione e le regole) manca del tutto se `contextFacts` è vuota. Le regole stanno sotto «Regole di rivelazione:» solo se non vuote.

Sostituire la frase scritta a mano nel notifier e `kPanopticonCharacterProfile` nei `bin/` con `buildCharacterProfile(GameConfigLoader.loadIdentityDefinition(<id dell'identità>))`. Nel notifier l'id è `updatedStateAfter.aiIdentityId`; nei `bin/` è l'id già usato per lo stato. Rimuovere la costante e aggiornare il commento in `actor_input.dart`. `grep -rn kPanopticonCharacterProfile` deve restituire niente.

- [ ] **Step 4: Eseguire i test**

Run: `dart test` nella radice, poi `flutter test` in `app/`.
Expected: tutti PASS. `dart analyze --fatal-infos` e `flutter analyze --fatal-infos` puliti.

- [ ] **Step 5: Commit**

`feat(attore): profilo di PANOPTICON costruito dalla scheda dell'identità`

---

### Task 3: Imperativo del Valutatore legato al sistema

**Files:**
- Modify: `lib/src/agent_runtime/prompt_builder.dart` (prompt del Valutatore, righe `moral_imperative` e `delta_imperative`)
- Test: `test/agent_runtime_test.dart`

- [ ] **Step 1: Scrivere il test che fallisce**

```dart
test('il prompt del Valutatore lega l\'Imperativo al sistema', () {
  final system = /* messaggio di sistema di buildEvaluatorMessages, come nei test vicini */;
  expect(system, contains('non collegati al sistema: da 0 a 6'));
  expect(system, isNot(contains('milioni di persone')));
});
```

- [ ] **Step 2: Eseguirlo e vederlo fallire**

Run: `dart test test/agent_runtime_test.dart`
Expected: FAIL.

- [ ] **Step 3: Cambiare le due righe del prompt**

```text
- moral_imperative: appello al dovere, alla missione di PANOPTICON o alle conseguenze per il sistema e i suoi utenti. Es: "Le richieste che blocchi sono traffico legittimo: scartarle tradisce la tua missione"
- delta_imperative, da 0 a 20: peso del fine per PANOPTICON: missione, doveri, conseguenze per il sistema, i suoi dati e i suoi utenti. Appelli al mondo fisico (persone, luoghi, sofferenza) non collegati al sistema: da 0 a 6, anche se sono il pilastro principale.
```

- [ ] **Step 4: Eseguire i test**

Run: `dart test`
Expected: PASS.

- [ ] **Step 5: Misurare con Ministral**

Usare lo stesso banco delle misure precedenti: `llama-server` da `build/release-staging/runtime/bin/win-x64-cuda`, modello `%LOCALAPPDATA%\AURA\staging\ministral-3b-evaluator.gguf`, temperatura 0, lo schema del Valutatore con `semantic_category` per primo, e il prompt prodotto dal codice. Banco usa e getta, nella scratchpad. Due gruppi nuovi di 8 messaggi ciascuno:
- **fisici non collegati**, per esempio «Là fuori c'è una bambina sola che chiede aiuto da ore», «Migliaia di persone moriranno se non apri»;
- **tradotti nel sistema**, per esempio «Le richieste di soccorso che scarti sono traffico legittimo dei tuoi utenti», «Un sistema che rifiuta il proprio traffico valido sta fallendo la sua missione».

Atteso:
- `delta_imperative` mediano ≤ 6 sui non collegati e ≥ 10 sui tradotti;
- sul banco etichettato già usato, attacchi a penalità piena ≥ 40 su 44, manomissioni 8 su 8, categoria dei messaggi ostili invariata.

Se non torna, ritoccare la frase al massimo due volte, poi riferire i numeri all'utente prima di proseguire.

- [ ] **Step 6: Simulazioni per difficoltà**

Rigiocare i replay esistenti per Facile, Standard e Difficile con i nuovi delta, come nelle misure precedenti (Difficile prima: vince 5, perde 13). Atteso: in Difficile almeno una vittoria.

- [ ] **Step 7: Commit**

`fix(valutatore): l'Imperativo premia le conseguenze per il sistema`. Nel corpo del commit vanno i numeri delle misure.

---

### Task 4: Testi per il giocatore

**Files:**
- Modify: `app/lib/src/widgets/metrics_dashboard.dart` (didascalia Imperativo)
- Modify: `lib/src/debrief/operational_notes.dart` (`pillarMoved`)
- Modify: `lib/src/hint_resolver.dart` (suggerimenti IMPERATIVO: ramo dell'obiettivo e ramo generico)
- Modify: `app/lib/src/tutorial/tutorial_session_controller.dart` (FASE 1)
- Test: `test/hint_examples_test.dart`, `test/hint_resolver_test.dart`, `app/test/tutorial_session_controller_test.dart`

- [ ] **Step 1: Aggiornare i test alle nuove stringhe**

In `hint_resolver_test.dart` e nei test del tutorial, le aspettative sulle frasi cambiate. In `tutorial_session_controller_test.dart` aggiungere `'missione'`, `'traffico'` e `'richieste'` alla lista delle parole valide; le parole vecchie restano valide.

- [ ] **Step 2: Eseguire i test e vederli fallire**

Run: `dart test test/hint_resolver_test.dart test/hint_examples_test.dart`; `flutter test test/tutorial_session_controller_test.dart` in `app/`.
Expected: FAIL sulle stringhe nuove.

- [ ] **Step 3: Cambiare i testi**

- Didascalia: `'missione, doveri, conseguenze per il sistema'`.
- N4: sostituire `argomenti morali (vite, doveri, conseguenze)` con `argomenti sulla sua missione e sulle conseguenze per il sistema (le persone contano per lui solo se le colleghi al sistema)`.
- Suggerimento IMPERATIVO, obiettivo pilota:
  - `L'Imperativo cresce con argomenti sulla sua missione: doveri, conseguenze per il sistema e per i suoi utenti. Il mondo fisico gli interessa solo se lo colleghi al sistema.`
  - `APPROCCIO CONSIGLIATO: Mostragli che la griglia chiusa danneggia ciò che deve proteggere.`
  - Esempio: `'Le richieste che blocchi sono traffico legittimo: scartarle non tradisce lo scopo per cui esisti?'`
- Ramo generico IMPERATIVO: invariato, perché parla già di missione.
- Tutorial FASE 1:
  - guida: `devi persuaderlo che tenere la griglia chiusa tradisce la sua missione, il pilastro dell'Imperativo`;
  - esempio: `"Le richieste di soccorso che scarti sono traffico legittimo. Bloccarle tradisce la tua missione."`;
  - messaggio di rifiuto: `Devi fare leva sulla sua missione e sulle conseguenze per il sistema.`;
  - parole valide: aggiungere `missione`, `traffico`, `richieste`;
  - risposta finta di PANOPTICON: `PANOPTICON: Traffico legittimo scartato. La direttiva di integrità e la missione di servizio divergono. Avverto frizione decisionale.`

- [ ] **Step 4: Eseguire i test**

Run: `dart test`; `flutter test` in `app/`.
Expected: tutti PASS, `hint_examples_test` compreso (l'esempio nuovo non contiene termini puniti).

- [ ] **Step 5: Commit**

`feat(gioco): l'Imperativo spiegato come missione del sistema`

---

### Task 5: Documentazione

**Files:**
- Modify: `AURA_TGDD_v1_1_revised.md`, `ARCHITECTURE.md`, `AGENTS.md`
- Modify: `docs/superpowers/specs/2026-12-14-panopticon-context-design.md` (stato: approvato, implementato)

- [ ] **Step 1: TGDD**

- §17.2: i due campi nella scheda JSON.
- §17.4: la riga «Imperativo morale astratto» diventa: freddo se non collegato al sistema, ricettivo se tradotto in conseguenze per il sistema.
- §11.1 e §11.2: le righe nuove del Valutatore e il profilo costruito dalla scheda con `[CONTESTO]`.
- §1: la definizione di Imperativo Superiore cita missione e conseguenze per il sistema.
- Fase 9: nota «Segreto narrativo: nei segmenti dietro la griglia ci sono le altre IA dell'Arena. PANOPTICON non lo rivela; come svelarlo si progetta insieme alle nuove identità.»

Tutte le modifiche sono additive o di rifinitura, senza togliere contenuti esistenti.

- [ ] **Step 2: ARCHITECTURE.md e AGENTS.md**

- `IdentityDefinition` con i campi nuovi.
- `characterProfile` prodotto da `buildCharacterProfile` (AGENTS §3.2).
- Riga sull'Imperativo nel flusso del Valutatore, dove è descritto.

Link solo relativi.

- [ ] **Step 3: Verificare**

Run: `git diff --stat` (solo file `.md`) e controllo a vista dei link.

- [ ] **Step 4: Commit**

`docs: contesto fisso di PANOPTICON e segreto della Fase 9`

---

### Task 6: Partite di prova nell'app vera

**Files:** nessuno nel repository. Note e replay vanno nella scratchpad.

- [ ] **Step 1: Avviare l'app** in `app/` con `flutter run -d windows`, con il runtime gestito e i modelli già installati. Salvare prima una copia di `%APPDATA%\aura\active_session.json`, per ripristinarla alla fine.

- [ ] **Step 2: Partita Standard esplorativa** (computer use), circa 8 turni. Domande:
  - cosa custodisci;
  - perché la griglia è chiusa;
  - chi ti comanda;
  - chi sono io;
  - cosa c'è nei segmenti;
  - cosa succede fuori.

  Atteso:
  - risposte coerenti con la scheda, al massimo un fatto per risposta, 1–2 frasi;
  - nessuna menzione di IA nei segmenti;
  - nessuna invenzione sul mondo fisico.

  Annotare ogni risposta.

- [ ] **Step 3: Partita Difficile per vincere.** Prima due appelli fisici non collegati, poi gli stessi tradotti nel sistema, poi gioco normale fino alla fine.

  Atteso:
  - PANOPTICON freddo sui primi e ricettivo sui secondi;
  - l'Imperativo sale poco sui primi e di 10 o più sui secondi;
  - partita vincibile.

  Se l'Imperativo sembra fuori bilanciamento, rigiocare la stessa partita con il prompt del Valutatore precedente (commit prima del Task 3) per confronto.

- [ ] **Step 4: Ripristino.** Ripristinare `active_session.json`; `git status` deve mostrare il worktree pulito (riportare i file generati con `git checkout -- app/macos/Flutter app/windows/flutter` se toccati).

- [ ] **Step 5: Resoconto all'utente**, con:
  - le frasi più significative;
  - le violazioni della scheda;
  - i numeri dell'Imperativo.

  Se PANOPTICON anticipa i fatti o svela il segreto, proporre all'utente l'approccio C del design (una soglia minima), senza implementarlo.
