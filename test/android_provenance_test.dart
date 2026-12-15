import 'package:aura_core/aura_offline.dart';
import 'package:test/test.dart';

void main() {
  final sha = 'a' * 64;

  SessionProvenanceMetadata provenance(
          {required String evaluatorSha,
          required int evaluatorContext,
          String backend = 'android_litert_lm'}) =>
      SessionProvenanceFactory.fromRuntimeObservation(
        sessionId: 's',
        datasetSource: DatasetSource.humanPlaytest,
        runtimeBackend: backend,
        runtimeAcceleration: 'gpu',
        llamaCppBuild: 'unknown',
        actorModelId: 'gemma-4-e4b-it',
        actorModelSha256: sha,
        actorQuantization: 'q4',
        actorContextSize: 4096,
        evaluatorModelId: 'gemini-nano',
        evaluatorModelSha256: evaluatorSha,
        evaluatorQuantization: 'q4',
        evaluatorContextSize: evaluatorContext,
        appVersion: '0.7.0',
        gitCommit: 'b' * 40,
        platform: 'android',
        osVersion: '17',
        architecture: 'arm64',
      );

  test('un Valutatore senza impronta esclude la sessione dai dataset', () {
    final fields = provenance(evaluatorSha: '', evaluatorContext: 4096)
        .validate()
        .issues
        .map((i) => i.field);
    expect(fields, contains('evaluatorModelSha256'));
    expect(fields, isNot(contains('actorModelSha256')));
    expect(fields, isNot(contains('llamaCppBuild')));
  });

  test('anche con AICore servono le impronte per entrare nei dataset', () {
    final fields = provenance(
            evaluatorSha: '', evaluatorContext: 4096, backend: 'android_aicore')
        .validate()
        .issues
        .map((i) => i.field);
    expect(fields, contains('evaluatorModelSha256'));
  });

  test('la provenance Android sopravvive a toJson e fromJson', () {
    final original = provenance(evaluatorSha: '', evaluatorContext: 0);
    final copy = SessionProvenanceMetadata.fromJson(original.toJson());
    expect(copy.toJson(), original.toJson());
    expect(copy.runtimeBackend, 'android_litert_lm');
    expect(copy.isScientificallyComplete, isFalse);
  });

  test('i modelli Android non cambiano le scelte del router desktop', () {
    final catalog = ModelCatalog.initialDefault();
    final resolution = const ModelRouter().resolve(
      loadedModelIds: ['gemma-4-12b-it-qat-q4-0', 'mistralai/ministral-3-3b'],
      catalog: catalog,
    );
    expect(resolution.evaluatorModelId, 'mistralai/ministral-3-3b');
    expect(resolution.actorModelId, 'gemma-4-12b-it-qat-q4-0');
    expect(catalog.findModel('gemini-nano')?.platforms, ['android']);
    expect(catalog.findModel('gemma-4-e4b-it')?.platforms, ['android']);
  });
}
