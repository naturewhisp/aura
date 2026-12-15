import 'package:aura_core/aura_offline.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../provisioning_test_helpers.dart';

void main() {
  group('Ripresa dopo interruzione della verifica', () {
    const operationId = 'op-ripresa';
    final payload = List.generate(300, (i) => i % 251);

    late MemoryProvisioningFileSystem fileSystem;
    late ProvisioningPathResolver pathResolver;
    late JsonDownloadCheckpointRepository checkpoints;
    late ModelProvisioningService service;
    late List<int> served;
    late int requests;

    final artifact = CatalogArtifact(
      artifactId: 'model-ripresa',
      artifactType: CatalogArtifactType.model,
      displayName: 'Modello di prova',
      version: '1.0.0',
      buildId: 'v1',
      platform: 'all',
      architecture: 'gguf',
      fileName: 'model-ripresa.gguf',
      sourceKind: CatalogArtifactSourceKind.remoteHttps,
      downloadUri: 'https://example.com/model-ripresa.gguf',
      sizeBytes: payload.length,
      sha256: sha256.convert(payload).toString(),
      license: 'apache-2.0',
    );
    final candidate = ValidatedCatalogCandidate(
      envelope: CatalogEnvelope(
        signedPayload: CatalogSignedPayload(
          schemaVersion: '1.0',
          signatureAlgorithm: 'ed25519-v1',
          keyId: 'test-key',
          catalogId: 'aura-test',
          catalogVersion: '1.0.0',
          catalogRevision: 1,
          issuedAt: '2026-07-27T16:40:48.339506Z',
          expiresAt: '2026-10-25T16:40:48.339506Z',
          manifest: CatalogManifest(
            schemaVersion: '1.0',
            catalogId: 'aura-test',
            generatedAt: '2026-07-27T16:40:48.339506Z',
            artifacts: [artifact],
          ),
        ),
        signature: 'firma-di-prova',
      ),
      source: CatalogSource.remoteSigned,
      trustLevel: CatalogTrustLevel.signatureVerified,
      compatibility: const CatalogCompatibilityResult(
        status: CatalogCompatibilityStatus.compatible,
        message: 'OK',
      ),
      canonicalPayloadDigest: 'digest',
    );

    setUp(() {
      fileSystem = MemoryProvisioningFileSystem();
      pathResolver = ProvisioningPathResolver(
        appManagedRoot: r'C:\AURA\app_managed',
        bundledRoot: r'C:\AURA\bundled',
      );
      final lock = InMemoryProvisioningLock();
      final clock =
          MemoryProvisioningClock(DateTime.parse('2026-07-27T20:00:00Z'));
      checkpoints = JsonDownloadCheckpointRepository(
        pathResolver: pathResolver,
        lock: lock,
        fileSystem: fileSystem,
      );
      served = payload;
      requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response.bytes(served, 200, headers: {'etag': '"v1"'});
      });
      service = ModelProvisioningService(
        environment: ProvisioningEnvironment(
          downloadEngine: DefaultArtifactDownloadEngine(
            httpClient: client,
            fileSystem: fileSystem,
            pathResolver: pathResolver,
            checkpointRepository: checkpoints,
            concurrencyController:
                DownloadConcurrencyController(maxConcurrentDownloads: 1),
            clock: clock,
          ),
          coordinator: ProvisioningCoordinator(
            lock: lock,
            recordRepository: JsonInstallationRecordRepository(
              fileSystem: fileSystem,
              pathResolver: pathResolver,
              lock: lock,
              clock: clock,
            ),
            activationRepository: JsonActivationStateRepository(
              fileSystem: fileSystem,
              pathResolver: pathResolver,
              lock: lock,
              clock: clock,
            ),
            ingestionEngine: ArtifactIngestionEngine(
              pathResolver: pathResolver,
              httpClient: HttpProvisioningHttpClient(client: client),
              fileSystem: fileSystem,
            ),
            pathResolver: pathResolver,
            fileSystem: fileSystem,
            clock: clock,
          ),
          checkpointRepository: checkpoints,
          pathResolver: pathResolver,
          fileSystem: fileSystem,
          clock: clock,
        ),
      );
    });

    Future<ProvisioningResult> provision({
      ProvisioningCancellationToken? token,
      void Function(DownloadProgress)? onProgress,
    }) =>
        service.provisionRemoteModel(
          request: ProvisioningRequest(
            operationId: operationId,
            catalogId: 'aura-test',
            artifactId: artifact.artifactId,
            expectedPlatform: 'all',
            expectedArchitecture: 'gguf',
            downloadPolicy: ProvisioningDownloadPolicy.explicitConsent,
            consent: DownloadConsent.grantedFor(
              artifactId: artifact.artifactId,
              sourceUri: artifact.downloadUri!,
              expectedSizeBytes: artifact.sizeBytes,
              operationId: operationId,
            ),
          ),
          candidate: candidate,
          artifact: artifact,
          cancellationToken: token,
          onProgressDetails: onProgress,
        );

    test('verifica interrotta: il secondo tentativo non riscarica il file',
        () async {
      final token = DefaultProvisioningCancellationToken();
      final interrotto = await provision(
        token: token,
        onProgress: (p) {
          if (p.isIngesting) token.cancel();
        },
      );
      expect(interrotto.isSuccess, isFalse);
      expect(requests, equals(1));

      final ripreso = await provision();
      expect(ripreso.isSuccess, isTrue);
      expect(requests, equals(1));

      // A installazione riuscita non restano file temporanei.
      expect(await checkpoints.readCheckpoint(operationId), isNull);
      expect(
          await fileSystem
              .fileExists(pathResolver.stagingPartPath(operationId)),
          isFalse);
    });

    test('file corrotto: il secondo tentativo lo riscarica', () async {
      served = List.filled(payload.length, 7);
      final corrotto = await provision();
      expect(corrotto.failureReason,
          equals(ProvisioningFailureReason.hashMismatch));
      expect(await checkpoints.readCheckpoint(operationId), isNull);

      served = payload;
      final riparato = await provision();
      expect(riparato.isSuccess, isTrue);
      expect(requests, equals(2));
    });
  });
}
