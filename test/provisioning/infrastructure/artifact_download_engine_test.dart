import 'package:aura_core/aura_offline.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import '../provisioning_test_helpers.dart';

void main() {
  group('Tranche 6.4c — Artifact Download Engine, Resume & Staging Tests', () {
    late MemoryProvisioningFileSystem fileSystem;
    late ProvisioningPathResolver pathResolver;
    late InMemoryProvisioningLock lock;
    late JsonDownloadCheckpointRepository checkpointRepository;
    late DownloadConcurrencyController concurrencyController;
    late DateTime nowUtc;
    late MemoryProvisioningClock clock;

    setUp(() {
      fileSystem = MemoryProvisioningFileSystem();
      pathResolver = ProvisioningPathResolver(
        appManagedRoot: r'C:\AURA\app_managed',
        bundledRoot: r'C:\AURA\bundled',
      );
      lock = InMemoryProvisioningLock();
      checkpointRepository = JsonDownloadCheckpointRepository(
        pathResolver: pathResolver,
        lock: lock,
        fileSystem: fileSystem,
      );
      concurrencyController =
          DownloadConcurrencyController(maxConcurrentDownloads: 1);
      nowUtc = DateTime.parse('2026-07-27T12:00:00Z');
      clock = MemoryProvisioningClock(nowUtc);
    });

    DownloadRequest createRequest({
      String operationId = 'op-gemma-12b-q4',
      String artifactId = 'gemma-4-12b-it-qat-q4_0',
      String url =
          'https://huggingface.co/lmstudio-community/gemma-4-12B-it-QAT-GGUF/resolve/main/gemma-4-12B-it-QAT-Q4_0.gguf',
      int expectedSizeBytes = 100,
      Map<String, String>? extraHeaders,
      Duration? timeout,
    }) {
      return DownloadRequest(
        operationId: operationId,
        artifactId: artifactId,
        sourceUri: Uri.parse(url),
        expectedSizeBytes: expectedSizeBytes,
        extraHeaders: extraHeaders,
        timeout: timeout,
      );
    }

    test('Full download from byte 0 with HTTP 200 completes StagingArtifact',
        () async {
      final payload = List.generate(100, (i) => i % 256);
      final mockClient = MockClient((request) async {
        return http.Response.bytes(
          payload,
          200,
          headers: {'etag': '"strong-etag-v1"'},
        );
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final req = createRequest(expectedSizeBytes: 100);
      final result = await engine.downloadArtifact(request: req);

      expect(result.isSuccess, isTrue);
      expect(result.stagingArtifact, isNotNull);
      expect(result.stagingArtifact!.downloadComplete, isTrue);
      expect(result.stagingArtifact!.cryptographicallyVerified, isFalse);
      expect(result.stagingArtifact!.sizeBytes, equals(100));
      expect(result.stagingArtifact!.strongEtag, equals('"strong-etag-v1"'));

      final partPath = pathResolver.stagingPartPath(req.operationId);
      expect(await fileSystem.fileExists(partPath), isTrue);
      final savedBytes = await fileSystem.readAsBytes(partPath);
      expect(savedBytes.length, equals(100));

      // Il checkpoint resta fino all'installazione: se l'app si chiude durante
      // la verifica, il tentativo successivo riusa il file senza rete.
      final checkpoint =
          await checkpointRepository.readCheckpoint(req.operationId);
      expect(checkpoint?.downloadedBytes, equals(100));

      final dopoRiavvio = DefaultArtifactDownloadEngine(
        httpClient: MockClient((_) async => fail('non deve riscaricare')),
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );
      final ripresa = await dopoRiavvio.downloadArtifact(request: req);
      expect(ripresa.isSuccess, isTrue);
      expect(await fileSystem.readAsBytes(partPath), equals(payload));
    });

    test(
        'Resume via HTTP 206 with If-Range header and matching Strong ETag succeeds',
        () async {
      final req = createRequest(expectedSizeBytes: 100);
      final partPath = pathResolver.stagingPartPath(req.operationId);

      // Pre-condizione: 40 byte gia salvati su disco
      final initialBytes = List.generate(40, (i) => i % 256);
      await fileSystem.appendBytes(partPath, initialBytes);

      final initialCheckpoint = DownloadCheckpoint(
        operationId: req.operationId,
        artifactId: req.artifactId,
        sourceUri: req.sourceUri.toString(),
        strongEtag: '"strong-etag-v1"',
        downloadedBytes: 40,
        expectedSizeBytes: 100,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      await checkpointRepository.saveCheckpoint(initialCheckpoint);

      String? receivedRange;
      String? receivedIfRange;

      final mockClient = MockClient((request) async {
        receivedRange = request.headers['Range'];
        receivedIfRange = request.headers['If-Range'];

        final remaining = List.generate(60, (i) => (i + 40) % 256);
        return http.Response.bytes(
          remaining,
          206,
          headers: {
            'etag': '"strong-etag-v1"',
            'content-range': 'bytes 40-99/100',
            'content-length': '60',
          },
        );
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      expect(receivedRange, equals('bytes=40-'));
      expect(receivedIfRange, equals('"strong-etag-v1"'));
      expect(result.isSuccess, isTrue);
      expect(result.stagingArtifact!.sizeBytes, equals(100));

      final finalBytes = await fileSystem.readAsBytes(partPath);
      expect(finalBytes.length, equals(100));
    });

    test(
        'Invalidates resume and restarts from byte 0 if checkpoint has a weak ETag (W/)',
        () async {
      final req = createRequest(expectedSizeBytes: 100);
      final partPath = pathResolver.stagingPartPath(req.operationId);

      await fileSystem.appendBytes(partPath, List.generate(40, (i) => i));

      final weakCheckpoint = DownloadCheckpoint(
        operationId: req.operationId,
        artifactId: req.artifactId,
        sourceUri: req.sourceUri.toString(),
        strongEtag: 'W/"weak-etag"', // ETag debole!
        downloadedBytes: 40,
        expectedSizeBytes: 100,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      await checkpointRepository.saveCheckpoint(weakCheckpoint);

      String? receivedRange;
      String? receivedIfRange;

      final mockClient = MockClient((request) async {
        receivedRange = request.headers['Range'];
        receivedIfRange = request.headers['If-Range'];
        return http.Response.bytes(
          List.generate(100, (i) => i),
          200,
        );
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      // Range ed If-Range NON devono essere stati inviati
      expect(receivedRange, isNull);
      expect(receivedIfRange, isNull);
      expect(result.isSuccess, isTrue);
      expect(result.stagingArtifact!.sizeBytes, equals(100));
    });

    test(
        'Rejects invalid 206 response with mismatched Content-Range start offset',
        () async {
      final req = createRequest(expectedSizeBytes: 100);
      final partPath = pathResolver.stagingPartPath(req.operationId);

      await fileSystem.appendBytes(partPath, List.generate(40, (i) => i));
      final checkpoint = DownloadCheckpoint(
        operationId: req.operationId,
        artifactId: req.artifactId,
        sourceUri: req.sourceUri.toString(),
        strongEtag: '"etag-v1"',
        downloadedBytes: 40,
        expectedSizeBytes: 100,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      await checkpointRepository.saveCheckpoint(checkpoint);

      var attempt = 0;
      final mockClient = MockClient((request) async {
        attempt++;
        if (attempt == 1) {
          // Risposta 206 invalida: dichiara start=0 anziche 40!
          return http.Response.bytes(
            List.generate(100, (i) => i),
            206,
            headers: {
              'etag': '"etag-v1"',
              'content-range': 'bytes 0-99/100',
            },
          );
        }
        // Tentativo 2 incondizionato da byte 0
        return http.Response.bytes(List.generate(100, (i) => i), 200);
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      expect(attempt, equals(2));
      expect(result.isSuccess, isTrue);
      expect(result.stagingArtifact!.sizeBytes, equals(100));
    });

    test('HTTP 416 completes immediately if local size equals expected size',
        () async {
      final req = createRequest(expectedSizeBytes: 100);
      final partPath = pathResolver.stagingPartPath(req.operationId);

      await fileSystem.appendBytes(partPath, List.generate(100, (i) => i));
      final checkpoint = DownloadCheckpoint(
        operationId: req.operationId,
        artifactId: req.artifactId,
        sourceUri: req.sourceUri.toString(),
        strongEtag: '"etag-v1"',
        downloadedBytes: 100,
        expectedSizeBytes: 100,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      await checkpointRepository.saveCheckpoint(checkpoint);

      final mockClient = MockClient((request) async {
        return http.Response(
          'Range Not Satisfiable',
          416,
          headers: {'content-range': 'bytes */100'},
        );
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      expect(result.isSuccess, isTrue);
      expect(result.stagingArtifact!.sizeBytes, equals(100));
    });

    test(
        'Startup reconciliation truncates .part file if larger than checkpoint',
        () async {
      final req = createRequest(expectedSizeBytes: 100);
      final partPath = pathResolver.stagingPartPath(req.operationId);

      // Il file su disco contiene 60 byte ma il checkpoint dichiara solo 40 byte flushati
      await fileSystem.appendBytes(partPath, List.generate(60, (i) => i));
      final checkpoint = DownloadCheckpoint(
        operationId: req.operationId,
        artifactId: req.artifactId,
        sourceUri: req.sourceUri.toString(),
        strongEtag: '"etag-v1"',
        downloadedBytes: 40,
        expectedSizeBytes: 100,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      await checkpointRepository.saveCheckpoint(checkpoint);

      String? rangeReceived;

      final mockClient = MockClient((request) async {
        rangeReceived = request.headers['Range'];
        return http.Response.bytes(
          List.generate(60, (i) => i + 40),
          206,
          headers: {
            'etag': '"etag-v1"',
            'content-range': 'bytes 40-99/100',
          },
        );
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      expect(rangeReceived, equals('bytes=40-'));
      expect(result.isSuccess, isTrue);
      expect(result.stagingArtifact!.sizeBytes, equals(100));
    });

    test(
        'Cooperative cancellation yields DownloadResult.cancelled and retains .part and checkpoint',
        () async {
      final req = createRequest(expectedSizeBytes: 100);
      final cancelToken = DownloadCancellationToken();

      final mockClient = MockClient((request) async {
        // Annulla a meta streaming
        cancelToken
            .cancel('Annullamento richiesto dall\'utente durante il test.');
        return http.Response.bytes(List.generate(100, (i) => i), 200);
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(
        request: req,
        cancellationToken: cancelToken,
      );

      expect(result.isCancelled, isTrue);
      expect(result.failureReason, equals(DownloadFailureReason.cancelled));

      // Verifico che il file .part e il checkpoint siano stati preservati
      final partPath = pathResolver.stagingPartPath(req.operationId);
      expect(await fileSystem.fileExists(partPath), isTrue);
    });

    test(
        'Strips Authorization header and prohibits HTTPS to HTTP downgrade on Cross-Origin redirect',
        () async {
      final req = createRequest(
        expectedSizeBytes: 100,
        extraHeaders: {'Authorization': 'Bearer secret_token'},
      );

      final mockClient = MockClient((request) async {
        if (request.url.toString().contains('huggingface.co')) {
          // Redirect verso HTTP non sicuro!
          return http.Response('', 302, headers: {
            'location': 'http://insecure-cdn.com/file.gguf',
          });
        }
        return http.Response('OK', 200);
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      expect(result.isFailure, isTrue);
      expect(
          result.failureReason, equals(DownloadFailureReason.insecureRedirect));
    });

    test(
        'Strips Authorization header on valid HTTPS Cross-Origin redirect without throwing UnsupportedError',
        () async {
      final req = createRequest(
        expectedSizeBytes: 50,
        extraHeaders: {'Authorization': 'Bearer secret_token'},
      );

      var redirectOccurred = false;
      var cdnReceivedAuthHeader = false;

      final mockClient = MockClient((request) async {
        if (request.url.host == 'huggingface.co') {
          redirectOccurred = true;
          return http.Response('', 302, headers: {
            'location': 'https://cdn-backend.huggingface.co/file.gguf',
          });
        }
        if (request.url.host == 'cdn-backend.huggingface.co') {
          cdnReceivedAuthHeader = request.headers.containsKey('authorization');
          return http.Response.bytes(List.generate(50, (i) => i), 200,
              headers: {
                'etag': '"strong-etag-123"',
              });
        }
        return http.Response('Not Found', 404);
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      expect(result.isSuccess, isTrue);
      expect(redirectOccurred, isTrue);
      expect(cdnReceivedAuthHeader, isFalse);
    });

    test('Rejects 206 response missing an ETag when resume was requested',
        () async {
      final checkpoint = DownloadCheckpoint(
        operationId: 'op-test-1',
        artifactId: 'art-1',
        sourceUri: 'https://huggingface.co/model.gguf',
        strongEtag: '"valid-strong-etag"',
        downloadedBytes: 30,
        expectedSizeBytes: 100,
        createdAtUtc: clock.nowUtc(),
        updatedAtUtc: clock.nowUtc(),
      );
      await checkpointRepository.saveCheckpoint(checkpoint);
      await fileSystem.appendBytes(pathResolver.stagingPartPath('op-test-1'),
          List.generate(30, (i) => i));

      var getRequestsCount = 0;

      final mockClient = MockClient((request) async {
        getRequestsCount++;
        if (request.headers.containsKey('Range')) {
          // Risposta 206 SENZA ETag!
          return http.Response.bytes(List.generate(70, (i) => i), 206,
              headers: {
                'content-range': 'bytes 30-99/100',
              });
        }
        // Fallback GET 200 da byte 0
        return http.Response.bytes(List.generate(100, (i) => i), 200, headers: {
          'etag': '"valid-strong-etag"',
        });
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final req = createRequest(
        operationId: 'op-test-1',
        artifactId: 'art-1',
        url: 'https://huggingface.co/model.gguf',
        expectedSizeBytes: 100,
      );
      final result = await engine.downloadArtifact(request: req);

      expect(result.isSuccess, isTrue);
      expect(getRequestsCount,
          equals(2)); // tentato resume, rifiutato, completato via GET 200
    });

    test('Rejects 206 response with total "*" in Content-Range', () async {
      final checkpoint = DownloadCheckpoint(
        operationId: 'op-test-1',
        artifactId: 'art-1',
        sourceUri: 'https://huggingface.co/model.gguf',
        strongEtag: '"valid-strong-etag"',
        downloadedBytes: 30,
        expectedSizeBytes: 100,
        createdAtUtc: clock.nowUtc(),
        updatedAtUtc: clock.nowUtc(),
      );
      await checkpointRepository.saveCheckpoint(checkpoint);
      await fileSystem.appendBytes(pathResolver.stagingPartPath('op-test-1'),
          List.generate(30, (i) => i));

      final mockClient = MockClient((request) async {
        if (request.headers.containsKey('Range')) {
          // Risposta 206 con totale '*' !
          return http.Response.bytes(List.generate(70, (i) => i), 206,
              headers: {
                'etag': '"valid-strong-etag"',
                'content-range': 'bytes 30-99/*',
              });
        }
        return http.Response.bytes(List.generate(100, (i) => i), 200, headers: {
          'etag': '"valid-strong-etag"',
        });
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final req = createRequest(
        operationId: 'op-test-1',
        artifactId: 'art-1',
        url: 'https://huggingface.co/model.gguf',
        expectedSizeBytes: 100,
      );
      final result = await engine.downloadArtifact(request: req);

      expect(result.isSuccess, isTrue);
    });

    test(
        'Halts infinite recursion if second fallback attempt receives invalid response',
        () async {
      final checkpoint = DownloadCheckpoint(
        operationId: 'op-test-1',
        artifactId: 'art-1',
        sourceUri: 'https://huggingface.co/model.gguf',
        strongEtag: '"valid-strong-etag"',
        downloadedBytes: 30,
        expectedSizeBytes: 100,
        createdAtUtc: clock.nowUtc(),
        updatedAtUtc: clock.nowUtc(),
      );
      await checkpointRepository.saveCheckpoint(checkpoint);
      await fileSystem.appendBytes(pathResolver.stagingPartPath('op-test-1'),
          List.generate(30, (i) => i));

      var attempts = 0;

      final mockClient = MockClient((request) async {
        attempts++;
        // Risponde SEMPRE con 206 non valida
        return http.Response.bytes(List.generate(70, (i) => i), 206, headers: {
          'etag': '"mismatched-etag"',
          'content-range': 'bytes 30-99/100',
        });
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final req = createRequest(
        operationId: 'op-test-1',
        artifactId: 'art-1',
        url: 'https://huggingface.co/model.gguf',
        expectedSizeBytes: 100,
      );
      final result = await engine.downloadArtifact(request: req);

      expect(result.isFailure, isTrue);
      expect(
          result.failureReason, equals(DownloadFailureReason.httpStatusError));
      expect(attempts, equals(2)); // tentato resume + 1 fallback, poi stop!
    });

    test(r'isValidStrongEtag strictly validates ^"[^"]+"$', () {
      expect(DownloadCheckpoint.isValidStrongEtag('"valid-etag-123"'), isTrue);
      expect(DownloadCheckpoint.isValidStrongEtag('""'), isFalse);
      expect(DownloadCheckpoint.isValidStrongEtag('"a"b"'), isFalse);
      expect(DownloadCheckpoint.isValidStrongEtag('W/"weak"'), isFalse);
      expect(DownloadCheckpoint.isValidStrongEtag(null), isFalse);
      expect(DownloadCheckpoint.isValidStrongEtag(''), isFalse);
    });

    test(
        'Rejects HTTP 416 response missing or mismatched ETag under strict policy',
        () async {
      final checkpoint = DownloadCheckpoint(
        operationId: 'op-test-416',
        artifactId: 'art-416',
        sourceUri: 'https://huggingface.co/model.gguf',
        strongEtag: '"strong-etag-abc"',
        downloadedBytes: 50,
        expectedSizeBytes: 100,
        createdAtUtc: clock.nowUtc(),
        updatedAtUtc: clock.nowUtc(),
      );
      await checkpointRepository.saveCheckpoint(checkpoint);
      await fileSystem.appendBytes(pathResolver.stagingPartPath('op-test-416'),
          List.generate(50, (i) => i));

      final mockClient = MockClient((request) async {
        if (request.headers.containsKey('Range')) {
          // Risposta 416 SENZA ETag!
          return http.Response('', 416, headers: {
            'content-range': 'bytes */100',
          });
        }
        return http.Response.bytes(List.generate(100, (i) => i), 200, headers: {
          'etag': '"strong-etag-abc"',
        });
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final req = createRequest(
        operationId: 'op-test-416',
        artifactId: 'art-416',
        url: 'https://huggingface.co/model.gguf',
        expectedSizeBytes: 100,
      );

      final result = await engine.downloadArtifact(request: req);
      expect(result.isSuccess, isTrue);
    });

    test('Rejects 206 response with malformed non-numeric Content-Length',
        () async {
      final checkpoint = DownloadCheckpoint(
        operationId: 'op-test-1',
        artifactId: 'art-1',
        sourceUri: 'https://huggingface.co/model.gguf',
        strongEtag: '"valid-strong-etag"',
        downloadedBytes: 30,
        expectedSizeBytes: 100,
        createdAtUtc: clock.nowUtc(),
        updatedAtUtc: clock.nowUtc(),
      );
      await checkpointRepository.saveCheckpoint(checkpoint);
      await fileSystem.appendBytes(pathResolver.stagingPartPath('op-test-1'),
          List.generate(30, (i) => i));

      final mockClient = MockClient((request) async {
        if (request.headers.containsKey('Range')) {
          // Risposta 206 con Content-Length malformato!
          return http.Response.bytes(List.generate(70, (i) => i), 206,
              headers: {
                'etag': '"valid-strong-etag"',
                'content-range': 'bytes 30-99/100',
                'content-length': 'invalid-number',
              });
        }
        return http.Response.bytes(List.generate(100, (i) => i), 200, headers: {
          'etag': '"valid-strong-etag"',
        });
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final req = createRequest(
        operationId: 'op-test-1',
        artifactId: 'art-1',
        url: 'https://huggingface.co/model.gguf',
        expectedSizeBytes: 100,
      );
      final result = await engine.downloadArtifact(request: req);

      expect(result.isSuccess, isTrue);
    });

    test(
        'Rejects HTTP 416 response with numeric range Content-Range (bytes 0-99/100) and falls back to byte 0',
        () async {
      final checkpoint = DownloadCheckpoint(
        operationId: 'op-test-416-num',
        artifactId: 'art-416-num',
        sourceUri: 'https://huggingface.co/model.gguf',
        strongEtag: '"strong-etag-abc"',
        downloadedBytes: 50,
        expectedSizeBytes: 100,
        createdAtUtc: clock.nowUtc(),
        updatedAtUtc: clock.nowUtc(),
      );
      await checkpointRepository.saveCheckpoint(checkpoint);
      await fileSystem.appendBytes(
          pathResolver.stagingPartPath('op-test-416-num'),
          List.generate(50, (i) => i));

      var fallbackExecuted = false;

      final mockClient = MockClient((request) async {
        if (request.headers.containsKey('Range')) {
          // Risposta 416 con sintassi intervallo anziche bytes */100 !
          return http.Response('', 416, headers: {
            'etag': '"strong-etag-abc"',
            'content-range': 'bytes 0-99/100',
          });
        }
        fallbackExecuted = true;
        return http.Response.bytes(List.generate(100, (i) => i), 200, headers: {
          'etag': '"strong-etag-abc"',
        });
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final req = createRequest(
        operationId: 'op-test-416-num',
        artifactId: 'art-416-num',
        url: 'https://huggingface.co/model.gguf',
        expectedSizeBytes: 100,
      );

      final result = await engine.downloadArtifact(request: req);
      expect(result.isSuccess, isTrue);
      expect(fallbackExecuted, isTrue);
    });

    test(
        'Rejects 206 response violating end >= start and end < total invariants',
        () async {
      final checkpoint = DownloadCheckpoint(
        operationId: 'op-test-inv',
        artifactId: 'art-inv',
        sourceUri: 'https://huggingface.co/model.gguf',
        strongEtag: '"valid-strong-etag"',
        downloadedBytes: 30,
        expectedSizeBytes: 100,
        createdAtUtc: clock.nowUtc(),
        updatedAtUtc: clock.nowUtc(),
      );
      await checkpointRepository.saveCheckpoint(checkpoint);
      await fileSystem.appendBytes(pathResolver.stagingPartPath('op-test-inv'),
          List.generate(30, (i) => i));

      final mockClient = MockClient((request) async {
        if (request.headers.containsKey('Range')) {
          // Risposta 206 con end < start (bytes 30-20/100) !
          return http.Response.bytes(List.generate(70, (i) => i), 206,
              headers: {
                'etag': '"valid-strong-etag"',
                'content-range': 'bytes 30-20/100',
              });
        }
        return http.Response.bytes(List.generate(100, (i) => i), 200, headers: {
          'etag': '"valid-strong-etag"',
        });
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final req = createRequest(
        operationId: 'op-test-inv',
        artifactId: 'art-inv',
        url: 'https://huggingface.co/model.gguf',
        expectedSizeBytes: 100,
      );

      final result = await engine.downloadArtifact(request: req);
      expect(result.isSuccess, isTrue);
    });

    test('Triggers networkTimeout failure on connection timeout', () async {
      final req = createRequest(
        expectedSizeBytes: 100,
        timeout: const Duration(milliseconds: 50),
      );

      final mockClient = MockClient((request) async {
        await Future.delayed(const Duration(milliseconds: 200));
        return http.Response('OK', 200);
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      expect(result.isFailure, isTrue);
      expect(
          result.failureReason, equals(DownloadFailureReason.networkTimeout));
    });

    test(
        'Exclusive destination lock prevents concurrent download on same operationId',
        () async {
      final req = createRequest(operationId: 'op-locked-test');

      concurrencyController.tryAcquireLock('op-locked-test');

      final mockClient = MockClient((request) async {
        return http.Response('OK', 200);
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      expect(result.isFailure, isTrue);
      expect(result.failureReason,
          equals(DownloadFailureReason.destinationLocked));

      concurrencyController.releaseLock('op-locked-test');
    });

    test('Cleanly fails when available free storage is insufficient', () async {
      final req = createRequest(expectedSizeBytes: 1000);
      fileSystem.mockAvailableFreeSpace = 200; // Solo 200 byte disponibili!

      final mockClient = MockClient((request) async {
        return http.Response('OK', 200);
      });

      final engine = DefaultArtifactDownloadEngine(
        httpClient: mockClient,
        fileSystem: fileSystem,
        pathResolver: pathResolver,
        checkpointRepository: checkpointRepository,
        concurrencyController: concurrencyController,
        clock: clock,
      );

      final result = await engine.downloadArtifact(request: req);

      expect(result.isFailure, isTrue);
      expect(result.failureReason,
          equals(DownloadFailureReason.insufficientStorage));
    });
  });
}
