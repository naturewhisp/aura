import 'package:aura_app/src/screens/first_run_model_setup_screen.dart';
import 'package:aura_core/aura_offline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final class FakeLocalInferenceFacade implements LocalInferenceFacade {
  @override
  Future<List<ProcessOwnershipRecord>> cleanupStaleProcesses() async =>
      const [];

  @override
  Future<List<ProcessOwnershipRecord>> listManagedProcesses() async => const [];

  @override
  Future<LlamaServerDetectionResult> detectRuntime() async =>
      const LlamaServerDetectionResult();

  @override
  Future<LocalInferenceSnapshot> getSnapshot() async =>
      const LocalInferenceSnapshot(
        runtimeConfiguration:
            LlamaServerConfiguration(executablePath: r'C:\llama.exe'),
        modelConfiguration: ModelRoleConfiguration(),
        isConsentValid: false,
        lastPreflightResult: LocalInferencePreflightResult.ready(),
      );

  @override
  Future<List<InstalledArtifactDescriptor>> listManagedModels() async => [
        InstalledArtifactDescriptor(
          installationId: 'managed-actor-01',
          artifactId: 'gemma-4-12b',
          displayName: 'Gemma 4 12B Actor',
          version: '1.0.0',
          buildId: 'b1',
          platform: 'windows',
          architecture: 'x64',
          relativeInstallPath: r'models\actor-v1',
          artifactType: CatalogArtifactType.model,
          sourceKind: CatalogArtifactSourceKind.remoteHttps,
          sizeBytes: 1024,
          sha256: 'abc1',
          status: InstallationStatus.verified,
          verifiedAt: '2026-01-01T00:00:00Z',
          installedAt: '2026-01-01T00:00:00Z',
        ),
        InstalledArtifactDescriptor(
          installationId: 'managed-eval-01',
          artifactId: 'ministral-3b',
          displayName: 'Ministral 3B Evaluator',
          version: '1.0.0',
          buildId: 'b1',
          platform: 'windows',
          architecture: 'x64',
          relativeInstallPath: r'models\eval-v1',
          artifactType: CatalogArtifactType.model,
          sourceKind: CatalogArtifactSourceKind.remoteHttps,
          sizeBytes: 1024,
          sha256: 'abc2',
          status: InstallationStatus.verified,
          verifiedAt: '2026-01-01T00:00:00Z',
          installedAt: '2026-01-01T00:00:00Z',
        ),
      ];

  @override
  Future<LocalInferencePreflightResult> runPreflight(
          {required PreflightDepth depth}) async =>
      const LocalInferencePreflightResult.ready();

  @override
  Future<List<ExternalModelCandidate>> scanExternalCandidates(
          {String? customPath}) async =>
      const [];
}

final class FakeFirstRunModelSetupFacade implements FirstRunModelSetupFacade {
  FirstRunSetupState currentState = const FirstRunSetupState(
    step: FirstRunSetupStep.runtimeSelection,
  );
  bool failProbe = false;
  bool consentAccepted = false;
  String? configuredRuntimePath;

  @override
  Future<FirstRunSetupState> acceptConsentAndBindActor(
      ExternalModelReference reference) async {
    consentAccepted = true;
    currentState = const FirstRunSetupState(
      step: FirstRunSetupStep.evaluatorSelection,
    );
    return currentState;
  }

  @override
  Future<FirstRunSetupState> acceptConsentAndBindEvaluator(
      ExternalModelReference reference) async {
    consentAccepted = true;
    currentState = const FirstRunSetupState(
      step: FirstRunSetupStep.complete,
    );
    return currentState;
  }

  @override
  Future<FirstRunSetupState> acceptConsentAndRetry({
    required ModelActivationRole role,
    required ExternalModelReference reference,
  }) async {
    if (role == ModelActivationRole.actor) {
      return acceptConsentAndBindActor(reference);
    } else {
      return acceptConsentAndBindEvaluator(reference);
    }
  }

  @override
  Future<FirstRunSetupState> downloadAndProvisionCatalogArtifact({
    required CatalogArtifact artifact,
    required ModelActivationRole role,
    ProvisioningCancellationToken? cancellationToken,
    void Function(DownloadProgress progress)? onProgress,
  }) async {
    if (role == ModelActivationRole.actor) {
      currentState = const FirstRunSetupState(
        step: FirstRunSetupStep.evaluatorSelection,
      );
    } else {
      currentState = const FirstRunSetupState(
        step: FirstRunSetupStep.preflightCheck,
      );
    }
    return currentState;
  }

  @override
  Future<FirstRunSetupState> configureRuntime(String executablePath) async {
    configuredRuntimePath = executablePath;
    currentState = const FirstRunSetupState(
      step: FirstRunSetupStep.actorSelection,
    );
    return currentState;
  }

  @override
  Future<FirstRunSetupState> evaluateInitialState() async {
    return currentState;
  }

  @override
  Future<FirstRunSetupState> runFinalPreflight() async {
    if (failProbe) {
      currentState = const FirstRunSetupState(
        step: FirstRunSetupStep.failed,
        errorMessage:
            'Il probe processuale di llama-server è fallito: CUDA error.',
      );
    } else {
      currentState = const FirstRunSetupState(
        step: FirstRunSetupStep.complete,
      );
    }
    return currentState;
  }

  @override
  Future<FirstRunSetupState> selectActorModel(
      ConfiguredModelReference ref) async {
    if (ref is ExternalModelReference && !consentAccepted) {
      currentState = const FirstRunSetupState(
        step: FirstRunSetupStep.consentRequired,
      );
    } else {
      currentState = const FirstRunSetupState(
        step: FirstRunSetupStep.evaluatorSelection,
      );
    }
    return currentState;
  }

  @override
  Future<FirstRunSetupState> selectEvaluatorModel(
      ConfiguredModelReference ref) async {
    currentState = const FirstRunSetupState(
      step: FirstRunSetupStep.complete,
    );
    return currentState;
  }
}

void main() {
  testWidgets(
      'FirstRunModelSetupScreen guida lo stepper ed espone il consenso distinto quando richiesto',
      (tester) async {
    final fakeFirstRunFacade = FakeFirstRunModelSetupFacade();
    final fakeInferenceFacade = FakeLocalInferenceFacade();
    var isCompleted = false;

    await tester.pumpWidget(
      MaterialApp(
        home: FirstRunModelSetupScreen(
          firstRunFacade: fakeFirstRunFacade,
          inferenceFacade: fakeInferenceFacade,
          onComplete: () => isCompleted = true,
          disableBackgroundAnimation: true,
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    // 1. Passo Runtime Selection
    expect(find.text('PASSAGGIO 1: SELEZIONE RUNTIME LLAMA-SERVER'),
        findsOneWidget);
    await tester.enterText(
        find.byType(TextField), r'C:\llama.cpp\llama-server.exe');
    final confirmRuntimeBtn = find.textContaining('CONFERMA RUNTIME');
    await tester.ensureVisible(confirmRuntimeBtn);
    await tester.tap(confirmRuntimeBtn);
    await tester.pump();
    await tester.pump();

    // 2. Passo Actor Selection
    expect(
        find.text('PASSAGGIO 2: MODELLO ACTOR (PANOPTICON)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), r'C:\Models\actor.gguf');
    final setActorBtn = find.textContaining('CONFERMA MODELLO ACTOR');
    await tester.ensureVisible(setActorBtn);
    await tester.tap(setActorBtn);
    await tester.pump();
    await tester.pump();

    // 3. Passo consentRequired separato con UI dedicata e pulsante ACCETTA E RITENTA BINDING
    expect(find.text('CONSENSO INFORMATO RICHIESTO'), findsOneWidget);
    expect(find.textContaining('actor.gguf'), findsOneWidget);
    final acceptConsentBtn = find.text('ACCETTA E RITENTA BINDING');
    await tester.ensureVisible(acceptConsentBtn);
    await tester.tap(acceptConsentBtn);
    await tester.pump();
    await tester.pump();

    // 4. Passo Evaluator Selection
    expect(find.text('PASSAGGIO 3: MODELLO EVALUATOR (VALUTATORE)'),
        findsOneWidget);
    await tester.enterText(find.byType(TextField), r'C:\Models\evaluator.gguf');
    final setEvalBtn = find.textContaining('CONFERMA MODELLO EVALUATOR');
    await tester.ensureVisible(setEvalBtn);
    await tester.tap(setEvalBtn);
    await tester.pump();
    await tester.pump();

    // 5. Passo Preflight Check
    final probeBtn = find.text('AVVIA VERIFICA PROBE');
    await tester.ensureVisible(probeBtn);
    await tester.tap(probeBtn);
    await tester.pump();
    await tester.pump();

    // 6. Passo Complete
    expect(find.text('CONFIGURAZIONE INFERENZA COMPLETA'), findsOneWidget);
    final proceedBtn = find.text('TORNA ALLE OPZIONI / PROSEGUI');
    await tester.ensureVisible(proceedBtn);
    await tester.tap(proceedBtn);
    await tester.pump();
    await tester.pump();

    expect(isCompleted, isTrue);
  });

  testWidgets(
      'FirstRunModelSetupScreen gestisce la selezione di modelli managed',
      (tester) async {
    final fakeFirstRunFacade = FakeFirstRunModelSetupFacade();
    fakeFirstRunFacade.currentState = const FirstRunSetupState(
      step: FirstRunSetupStep.actorSelection,
    );
    final fakeInferenceFacade = FakeLocalInferenceFacade();

    await tester.pumpWidget(
      MaterialApp(
        home: FirstRunModelSetupScreen(
          firstRunFacade: fakeFirstRunFacade,
          inferenceFacade: fakeInferenceFacade,
          onComplete: () {},
          disableBackgroundAnimation: true,
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    // Seleziona Managed
    final managedBtn = find.text('CATALOGO').first;
    await tester.ensureVisible(managedBtn);
    await tester.tap(managedBtn);
    await tester.pump();
    await tester.pump();

    // Apre Dropdown
    final dropdown = find.byType(DropdownButtonFormField<String>);
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();

    // Seleziona la prima voce managed
    await tester.tap(find.text('Gemma 4 12B Actor (1.0.0)').last);
    await tester.pumpAndSettle();

    // Imposta modello Actor
    final setActorBtn = find.textContaining('CONFERMA MODELLO ACTOR');
    await tester.ensureVisible(setActorBtn);
    await tester.tap(setActorBtn);
    await tester.pump();
    await tester.pump();

    expect(fakeFirstRunFacade.currentState.step,
        FirstRunSetupStep.evaluatorSelection);
  });

  testWidgets(
      'FirstRunModelSetupScreen gestisce il fallimento del probe finale',
      (tester) async {
    final fakeFirstRunFacade = FakeFirstRunModelSetupFacade();
    fakeFirstRunFacade.currentState = const FirstRunSetupState(
      step: FirstRunSetupStep.preflightCheck,
    );
    fakeFirstRunFacade.failProbe = true;
    final fakeInferenceFacade = FakeLocalInferenceFacade();

    await tester.pumpWidget(
      MaterialApp(
        home: FirstRunModelSetupScreen(
          firstRunFacade: fakeFirstRunFacade,
          inferenceFacade: fakeInferenceFacade,
          onComplete: () {},
          disableBackgroundAnimation: true,
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    expect(find.text('VERIFICA FINALE RUNTIME'), findsOneWidget);
    final probeBtn = find.text('AVVIA VERIFICA PROBE');
    await tester.ensureVisible(probeBtn);
    await tester.tap(probeBtn);
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('CUDA error'), findsOneWidget);
    expect(find.text('RITENTA CONFIGURAZIONE'), findsOneWidget);
  });

  testWidgets(
      'runtime incluso rilevato: un clic lo conferma e mostra il consiglio hardware',
      (tester) async {
    final fakeFirstRunFacade = FakeFirstRunModelSetupFacade()
      ..currentState = const FirstRunSetupState(
        step: FirstRunSetupStep.runtimeSelection,
        runtimeDetectionResult: LlamaServerDetectionResult(
          effectiveCandidate:
              r'C:\AURA\runtime\bin\win-x64-cuda\llama-server.exe',
          variantId: 'win-x64-cuda',
          acceleration: RuntimeAcceleration.cuda,
          gpuDeviceName: 'NVIDIA GeForce RTX 3060',
          gpuMemoryTotalMiB: 12287,
          gpuMemoryFreeMiB: 11253,
        ),
      );

    await tester.pumpWidget(
      MaterialApp(
        home: FirstRunModelSetupScreen(
          firstRunFacade: fakeFirstRunFacade,
          inferenceFacade: FakeLocalInferenceFacade(),
          onComplete: () {},
          disableBackgroundAnimation: true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('recommended_runtime_card')), findsOneWidget);
    expect(find.textContaining('RTX 3060'), findsOneWidget);
    // Il form manuale resta nascosto finché non si sceglie la configurazione avanzata.
    expect(find.byType(TextField), findsNothing);

    final useBundled = find.byKey(const Key('use_bundled_runtime'));
    await tester.ensureVisible(useBundled);
    await tester.tap(useBundled);
    await tester.pump();
    await tester.pump();

    expect(fakeFirstRunFacade.configuredRuntimePath,
        r'C:\AURA\runtime\bin\win-x64-cuda\llama-server.exe');
  });

  testWidgets(
      'configurazione avanzata mostra il form manuale e permette il ritorno',
      (tester) async {
    final fakeFirstRunFacade = FakeFirstRunModelSetupFacade()
      ..currentState = const FirstRunSetupState(
        step: FirstRunSetupStep.runtimeSelection,
        runtimeDetectionResult: LlamaServerDetectionResult(
          effectiveCandidate: r'C:\AURA\llama-server.exe',
          acceleration: RuntimeAcceleration.cpu,
        ),
      );

    await tester.pumpWidget(
      MaterialApp(
        home: FirstRunModelSetupScreen(
          firstRunFacade: fakeFirstRunFacade,
          inferenceFacade: FakeLocalInferenceFacade(),
          onComplete: () {},
          disableBackgroundAnimation: true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('Nessuna GPU compatibile'), findsOneWidget);
    await tester.tap(find.textContaining('Configurazione avanzata'));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.textContaining('Torna al runtime incluso'));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets(
      'passo Attore con GPU da 10 GB: consiglia un solo modello per entrambi i ruoli',
      (tester) async {
    final fakeFirstRunFacade = FakeFirstRunModelSetupFacade()
      ..currentState = const FirstRunSetupState(
        step: FirstRunSetupStep.actorSelection,
        runtimeDetectionResult: LlamaServerDetectionResult(
          effectiveCandidate: r'C:\AURA\llama-server.exe',
          acceleration: RuntimeAcceleration.cuda,
          gpuMemoryTotalMiB: 10240,
          gpuMemoryFreeMiB: 9200,
        ),
      );

    await tester.pumpWidget(
      MaterialApp(
        home: FirstRunModelSetupScreen(
          firstRunFacade: fakeFirstRunFacade,
          inferenceFacade: FakeLocalInferenceFacade(),
          onComplete: () {},
          disableBackgroundAnimation: true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('hardware_advice')), findsOneWidget);
    expect(find.textContaining('UN SOLO MODELLO PER ENTRAMBI I RUOLI'),
        findsOneWidget);
    // Al passo Attore il consiglio è informativo: l'azione compare al passo 3.
    expect(
        find.byKey(const Key('use_actor_model_for_evaluator')), findsNothing);
  });

  Future<void> pumpCatalogStep(
    WidgetTester tester, {
    required FirstRunSetupStep step,
    required int gpuTotalMiB,
  }) async {
    final fakeFirstRunFacade = FakeFirstRunModelSetupFacade()
      ..currentState = FirstRunSetupState(
        step: step,
        runtimeDetectionResult: LlamaServerDetectionResult(
          effectiveCandidate: r'C:\AURA\llama-server.exe',
          acceleration: RuntimeAcceleration.cuda,
          gpuMemoryTotalMiB: gpuTotalMiB,
        ),
      );
    await tester.pumpWidget(
      MaterialApp(
        home: FirstRunModelSetupScreen(
          firstRunFacade: fakeFirstRunFacade,
          inferenceFacade: FakeLocalInferenceFacade(),
          onComplete: () {},
          disableBackgroundAnimation: true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    final catalogTab = find.text('CATALOGO');
    await tester.ensureVisible(catalogTab);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(catalogTab);
    await tester.pump(const Duration(milliseconds: 200));
  }

  /// Nome del modello nella riga che porta la stella RACCOMANDATO.
  void expectOnlyRecommended(String displayName) {
    final star = find.text('★ RACCOMANDATO');
    expect(star, findsOneWidget);
    final row = find.ancestor(of: star, matching: find.byType(Row)).first;
    expect(find.descendant(of: row, matching: find.text(displayName)),
        findsOneWidget);
  }

  testWidgets('GPU da 8 GB: consiglia E4B in entrambi i passi', (tester) async {
    for (final step in [
      FirstRunSetupStep.actorSelection,
      FirstRunSetupStep.evaluatorSelection,
    ]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpCatalogStep(tester, step: step, gpuTotalMiB: 8192);

      expect(find.textContaining('UN SOLO MODELLO LEGGERO'), findsOneWidget);
      expectOnlyRecommended('Gemma 4 E4B IT (Q6_K)');
      expect(
          find.byKey(const Key('use_actor_model_for_evaluator')),
          step == FirstRunSetupStep.evaluatorSelection
              ? findsOneWidget
              : findsNothing);
    }
  });

  testWidgets('GPU da 12 GB: E4B è in elenco ma resta consigliato il 12B',
      (tester) async {
    await pumpCatalogStep(tester,
        step: FirstRunSetupStep.actorSelection, gpuTotalMiB: 12287);

    expect(find.text('Gemma 4 E4B IT (Q6_K)'), findsOneWidget);
    expectOnlyRecommended('Gemma 4 12B IT QAT (Q4_0)');
  });
}
