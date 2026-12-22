import 'dart:async';
import 'dart:io';

import 'package:aura_core/aura_offline.dart';
import 'package:aura_core/aura_testing.dart';
import 'package:test/test.dart';

void main() {
  group('DefaultApplicationBootstrap - Dual Managed Mode', () {
    test(
        'bootstrap con managedInferenceTopology avvia due supervisor e produce DualModelInferenceBridge',
        () async {
      const topology = ManagedInferenceTopology(
        actor: ManagedRoleRuntimeConfiguration(
          role: InferenceModelRole.actor,
          modelId: 'aura.actor.primary',
          serverConfiguration: ManagedLlamaServerConfiguration(
            executablePath: 'llama-server.exe',
            modelPath: 'actor.gguf',
            modelAlias: 'aura.actor.primary',
          ),
        ),
        evaluator: ManagedRoleRuntimeConfiguration(
          role: InferenceModelRole.evaluator,
          modelId: 'aura.evaluator.primary',
          serverConfiguration: ManagedLlamaServerConfiguration(
            executablePath: 'llama-server.exe',
            modelPath: 'evaluator.gguf',
            modelAlias: 'aura.evaluator.primary',
          ),
        ),
      );

      final bootstrap = DefaultApplicationBootstrap();
      final launcher = FakeProcessLauncher();
      final portAllocator = const FakePortAllocator(allocatedPort: 30200);
      final healthProbe = FakeLlamaServerHealthProbe(
        isResponsive: true,
        modelVisible: true,
      );

      final request = ApplicationBootstrapRequest(
        appManagedRoot: r'C:\TestAura\store',
        bundledRoot: r'C:\TestAura\bundled',
        configuration: const ApplicationRuntimeConfiguration(
          runtimeMode: ApplicationRuntimeMode.managedLlamaServer,
          managedInferenceTopology: topology,
          actorModelId: 'aura.actor.primary',
          evaluatorModelId: 'aura.evaluator.primary',
          skipHealthCheck: true,
        ),
        customProcessLauncher: launcher,
        customPortAllocator: portAllocator,
        customHealthProbe: healthProbe,
        customFileSystem: const FakeFileSystem(
          existingFiles: {'llama-server.exe', 'actor.gguf', 'evaluator.gguf'},
        ),
        customDelegateFactory: (clientConfig) => ExternalOpenAiRuntime(
          configuration: clientConfig,
          client: FakeExternalOpenAiClient(
            healthy: true,
            availableModels: const [
              'aura.actor.primary',
              'aura.evaluator.primary'
            ],
          ),
          bindings: const [
            ExternalOpenAiModelBinding(
              logicalModelId: 'aura.actor.primary',
              serverModelId: 'aura.actor.primary',
              roles: {ModelRole.actor},
            ),
            ExternalOpenAiModelBinding(
              logicalModelId: 'aura.evaluator.primary',
              serverModelId: 'aura.evaluator.primary',
              roles: {ModelRole.evaluator},
            ),
          ],
        ),
      );

      try {
        final result = await bootstrap.bootstrap(request);

        expect(result.runtimeMode,
            equals(ApplicationRuntimeMode.managedLlamaServer));
        expect(result.activeBridge, isA<DualModelInferenceBridge>());
        expect(result.status.isHealthy, isTrue);
        expect(result.status.diagnostics['dualProcess'], isTrue);

        // Cleanup
        await result.dispose();
      } catch (e) {
        if (e is ApplicationBootstrapException) {
          print('BOOTSTRAP CAUSE: ${e.cause}');
        }
        rethrow;
      }
    });

    test(
        'stesso file per Actor ed Evaluator avvia un solo processo servito a entrambi i ruoli',
        () async {
      const sharedServer = ManagedLlamaServerConfiguration(
        executablePath: 'llama-server.exe',
        modelPath: 'gemma.gguf',
        modelAlias: 'aura.actor.primary',
        contextSize: 24576,
        parallelSlots: 2,
      );
      const topology = ManagedInferenceTopology(
        actor: ManagedRoleRuntimeConfiguration(
          role: InferenceModelRole.actor,
          modelId: 'aura.actor.primary',
          serverConfiguration: sharedServer,
        ),
        evaluator: ManagedRoleRuntimeConfiguration(
          role: InferenceModelRole.evaluator,
          modelId: 'aura.evaluator.primary',
          serverConfiguration: ManagedLlamaServerConfiguration(
            executablePath: 'llama-server.exe',
            modelPath: 'gemma.gguf',
            modelAlias: 'aura.evaluator.primary',
          ),
        ),
      );

      var launches = 0;
      final launcher = FakeProcessLauncher(
        processFactory: () {
          launches++;
          return FakeManagedProcess();
        },
      );

      final result = await DefaultApplicationBootstrap().bootstrap(
        ApplicationBootstrapRequest(
          appManagedRoot: r'C:\TestAura\store',
          bundledRoot: r'C:\TestAura\bundled',
          configuration: const ApplicationRuntimeConfiguration(
            runtimeMode: ApplicationRuntimeMode.managedLlamaServer,
            managedInferenceTopology: topology,
            actorModelId: 'aura.actor.primary',
            evaluatorModelId: 'aura.evaluator.primary',
            skipHealthCheck: true,
          ),
          customProcessLauncher: launcher,
          customPortAllocator: const FakePortAllocator(allocatedPort: 30210),
          customHealthProbe: FakeLlamaServerHealthProbe(
            isResponsive: true,
            modelVisible: true,
          ),
          customFileSystem: const FakeFileSystem(
            existingFiles: {'llama-server.exe', 'gemma.gguf'},
          ),
          customDelegateFactory: (clientConfig) => ExternalOpenAiRuntime(
            configuration: clientConfig,
            client: FakeExternalOpenAiClient(
              healthy: true,
              availableModels: const ['aura.actor.primary'],
            ),
            bindings: const [
              ExternalOpenAiModelBinding(
                logicalModelId: 'aura.actor.primary',
                serverModelId: 'aura.actor.primary',
                roles: {ModelRole.actor, ModelRole.evaluator},
              ),
            ],
          ),
        ),
      );

      try {
        expect(launches, equals(1));
        expect(result.activeBridge, isA<DualModelInferenceBridge>());
        expect(result.status.diagnostics['sharedModel'], isTrue);
        expect(result.status.diagnostics['dualProcess'], isFalse);
      } finally {
        await result.dispose();
      }
    });
  });

  group('DefaultApplicationBootstrap - dispose durante l\'avvio', () {
    late Directory store;

    setUp(() async {
      store = await Directory.systemTemp.createTemp('aura_bootstrap_dispose_');
    });
    tearDown(() => store.delete(recursive: true));

    ApplicationBootstrapRequest request(
      FakeProcessLauncher launcher,
      HealthProbe probe,
    ) {
      ManagedRoleRuntimeConfiguration role(
              InferenceModelRole role, String name) =>
          ManagedRoleRuntimeConfiguration(
            role: role,
            modelId: name,
            serverConfiguration: ManagedLlamaServerConfiguration(
              executablePath: 'llama-server.exe',
              modelPath: '$name.gguf',
              modelAlias: name,
              startupTimeout: const Duration(minutes: 5),
            ),
          );
      return ApplicationBootstrapRequest(
        appManagedRoot: store.path,
        bundledRoot: '${store.path}${Platform.pathSeparator}bundled',
        configuration: ApplicationRuntimeConfiguration(
          runtimeMode: ApplicationRuntimeMode.managedLlamaServer,
          managedInferenceTopology: ManagedInferenceTopology(
            actor: role(InferenceModelRole.actor, 'actor'),
            evaluator: role(InferenceModelRole.evaluator, 'evaluator'),
          ),
        ),
        customProcessLauncher: launcher,
        customPortAllocator: const FakePortAllocator(),
        customHealthProbe: probe,
        customFileSystem: const FakeFileSystem(
          existingFiles: {'llama-server.exe', 'actor.gguf', 'evaluator.gguf'},
        ),
      );
    }

    test('mentre si carica l\'Actor: lo ferma e non avvia l\'Evaluator',
        () async {
      final launched = <FakeManagedProcess>[];
      final launcher = FakeProcessLauncher(processFactory: () {
        launched.add(FakeManagedProcess());
        return launched.last;
      });
      final probe = _LoadingHealthProbe();
      final bootstrap = DefaultApplicationBootstrap();
      final outcome = expectLater(
          bootstrap.bootstrap(request(launcher, probe)), throwsException);
      await probe.asked.future;

      await bootstrap.dispose();

      expect(launched.single.isExited, isTrue);
      await outcome;
      expect(launched, hasLength(1));
    });

    test('prima dell\'avvio dei processi: non ne parte nessuno', () async {
      var launches = 0;
      final launcher = FakeProcessLauncher(processFactory: () {
        launches++;
        return FakeManagedProcess();
      });
      final bootstrap = DefaultApplicationBootstrap();
      final outcome = expectLater(
          bootstrap.bootstrap(request(launcher, _LoadingHealthProbe())),
          throwsA(isA<ApplicationBootstrapException>().having(
              (e) => e.failure.code,
              'code',
              ApplicationBootstrapFailureCode.alreadyDisposed)));

      await bootstrap.dispose();

      await outcome;
      expect(launches, 0);
    });
  });
}

/// Probe di un server che sta ancora caricando il modello.
class _LoadingHealthProbe extends FakeLlamaServerHealthProbe {
  _LoadingHealthProbe() : super(isResponsive: false);

  final asked = Completer<void>();

  @override
  Future<HealthProbeResult> probe({
    required Uri baseUri,
    String? expectedModelAlias,
    Duration timeout = const Duration(seconds: 2),
  }) {
    if (!asked.isCompleted) asked.complete();
    return super.probe(baseUri: baseUri);
  }
}
