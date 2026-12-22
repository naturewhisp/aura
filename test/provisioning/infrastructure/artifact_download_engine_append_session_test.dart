import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_core/aura_offline.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../provisioning_test_helpers.dart';

/// Il file parziale resta aperto per tutto lo scaricamento: riaprirlo a ogni
/// blocco è quadratico quando l'antivirus riesamina un eseguibile.
void main() {
  // Chunk da 100 000 byte: non si allineano ai blocchi da 1 e 4 MB.
  const chunkSize = 100000;
  const size = 9 * 1024 * 1024 + 123;
  final bytes = Uint8List.fromList(List.generate(size, (i) => i % 251));

  Stream<List<int>> chunks(int from, int to) => Stream.fromIterable([
        for (var i = from; i < to; i += chunkSize)
          Uint8List.sublistView(
              bytes, i, i + chunkSize < to ? i + chunkSize : to),
      ]);

  /// Risponde 200 dall'inizio, o 206 se arriva `Range`, con il corpo dato.
  http.Client serve(Stream<List<int>> Function(int from) body) =>
      MockClient.streaming((request, _) async {
        final range = request.headers['Range'];
        final from =
            range == null ? 0 : int.parse(range.split('=')[1].split('-')[0]);
        return http.StreamedResponse(
          body(from),
          range == null ? 200 : 206,
          headers: {
            'etag': '"v1"',
            if (range != null) 'content-range': 'bytes $from-${size - 1}/$size',
          },
        );
      });

  group('Sessione di scrittura del motore di download', () {
    late MemoryProvisioningFileSystem fileSystem;
    late ProvisioningPathResolver paths;
    late _CheckedCheckpoints checkpoints;
    late String partPath;

    setUp(() {
      fileSystem = MemoryProvisioningFileSystem();
      paths = ProvisioningPathResolver(
        appManagedRoot: r'C:\AURA\app_managed',
        bundledRoot: r'C:\AURA\bundled',
      );
      partPath = paths.stagingPartPath('op').replaceAll('/', r'\');
      checkpoints = _CheckedCheckpoints(
        JsonDownloadCheckpointRepository(
          pathResolver: paths,
          lock: InMemoryProvisioningLock(),
          fileSystem: fileSystem,
        ),
        () => fileSystem.byteFiles[partPath]?.length ?? 0,
      );
    });

    Future<DownloadResult> run(
      http.Client client, {
      DownloadCancellationToken? token,
      Duration? timeout,
    }) =>
        DefaultArtifactDownloadEngine(
          httpClient: client,
          fileSystem: fileSystem,
          pathResolver: paths,
          checkpointRepository: checkpoints,
          concurrencyController: DownloadConcurrencyController(),
        ).downloadArtifact(
          request: DownloadRequest(
            operationId: 'op',
            artifactId: 'art',
            sourceUri: Uri.parse('https://example.test/file.bin'),
            expectedSizeBytes: size,
            timeout: timeout,
          ),
          cancellationToken: token,
        );

    void expectOneClosedSession() {
      expect(fileSystem.appendSessions, {partPath: 1});
      expect(fileSystem.openAppendSessions, 0);
      expect(fileSystem.appendCalls[partPath], isNull);
    }

    test('un solo file aperto per tutto lo scaricamento', () async {
      final result = await run(serve((from) => chunks(from, size)));

      expect(result.isSuccess, isTrue);
      expectOneClosedSession();
      expect(fileSystem.byteFiles[partPath], bytes);
      expect(checkpoints.saved, isNotEmpty);
      expect(checkpoints.overclaims, isEmpty);
    });

    test('la ripresa apre una sola volta e ricompone gli stessi byte',
        () async {
      // La prima risposta finisce a metà: il resto del buffer va scritto.
      final first = await run(serve((from) => chunks(from, 5000000)));
      expect(first.isFailure, isTrue);
      expect(fileSystem.openAppendSessions, 0);
      fileSystem.appendSessions.clear();

      final second = await run(serve((from) => chunks(from, size)));

      expect(second.isSuccess, isTrue);
      expectOneClosedSession();
      expect(fileSystem.byteFiles[partPath], bytes);
      expect(checkpoints.overclaims, isEmpty);
    });

    test('senza byte ricevuti non apre il file', () async {
      final result = await run(serve((_) => const Stream.empty()));

      expect(result.isFailure, isTrue);
      expect(fileSystem.appendSessions, isEmpty);
    });

    test('chiude dopo un annullamento', () async {
      final token = DownloadCancellationToken();
      Stream<List<int>> body(int from) async* {
        yield* chunks(0, 3000000);
        token.cancel();
        yield* chunks(3000000, size);
      }

      final result = await run(serve(body), token: token);

      expect(result.isCancelled, isTrue);
      expectOneClosedSession();
    });

    test('chiude dopo byte in eccesso', () async {
      Stream<List<int>> body(int from) async* {
        yield* chunks(0, size);
        yield [1];
      }

      final result = await run(serve(body));

      expect(result.failureReason, DownloadFailureReason.ioFailure);
      expect(result.isRetryable, isFalse);
      expectOneClosedSession();
    });

    test('chiude dopo un errore dello stream', () async {
      Stream<List<int>> body(int from) async* {
        yield* chunks(0, 3000000);
        throw http.ClientException('rete caduta');
      }

      final result = await run(serve(body));

      expect(result.failureReason, DownloadFailureReason.networkDisconnected);
      expect(result.isRetryable, isTrue);
      expectOneClosedSession();
    });

    test('chiude dopo un timeout di inattività', () async {
      final silent = StreamController<List<int>>();
      addTearDown(silent.close);
      Stream<List<int>> body(int from) async* {
        yield* chunks(0, 3000000);
        yield* silent.stream;
      }

      final result = await run(
        serve(body),
        timeout: const Duration(milliseconds: 100),
      );

      expect(result.failureReason, DownloadFailureReason.networkTimeout);
      expectOneClosedSession();
    });

    test('chiude dopo un errore di scrittura', () async {
      fileSystem.failSessionWrite = true;

      final result = await run(serve((from) => chunks(from, size)));

      expect(result.failureReason, DownloadFailureReason.networkDisconnected);
      expect(result.isRetryable, isTrue);
      expectOneClosedSession();
    });

    test('un errore di chiusura non passa per riuscito', () async {
      fileSystem.failSessionClose = true;

      final result = await run(serve((from) => chunks(from, size)));

      expect(result.isSuccess, isFalse);
      expect(result.failureReason, DownloadFailureReason.networkDisconnected);
      expect(result.isRetryable, isTrue);
    });
  });

  group('Sul disco vero', () {
    test('la parte interrotta si rinomina ed elimina subito e riprende',
        () async {
      final root = await Directory.systemTemp.createTemp('aura_append_');
      addTearDown(() => root.delete(recursive: true));
      final paths = ProvisioningPathResolver(
        appManagedRoot: root.path,
        bundledRoot: '${root.path}${Platform.pathSeparator}bundled',
      );
      const fileSystem = LocalProvisioningFileSystem();
      Future<DownloadResult> run(http.Client client) =>
          DefaultArtifactDownloadEngine(
            httpClient: client,
            fileSystem: fileSystem,
            pathResolver: paths,
            checkpointRepository: JsonDownloadCheckpointRepository(
              pathResolver: paths,
              lock: InMemoryProvisioningLock(),
              fileSystem: fileSystem,
            ),
            concurrencyController: DownloadConcurrencyController(),
          ).downloadArtifact(
            request: DownloadRequest(
              operationId: 'op',
              artifactId: 'art',
              sourceUri: Uri.parse('https://example.test/file.bin'),
              expectedSizeBytes: size,
            ),
          );
      final part = File(paths.stagingPartPath('op'));

      Stream<List<int>> interrupted(int from) async* {
        yield* chunks(0, 6000000);
        throw http.ClientException('rete caduta');
      }

      expect((await run(serve(interrupted))).isFailure, isTrue);
      // Un file ancora aperto su Windows non si lascia rinominare.
      final moved = await part.rename('${part.path}.moved');
      await moved.copy(part.path);
      await moved.delete();

      final result = await run(serve((from) {
        expect(from, greaterThan(0));
        return chunks(from, size);
      }));

      expect(result.isSuccess, isTrue);
      expect(await part.readAsBytes(), bytes);
      await part.delete();
    });
  });
}

/// Registra i checkpoint che dichiarano più byte di quelli scritti.
final class _CheckedCheckpoints implements DownloadCheckpointRepository {
  final DownloadCheckpointRepository _inner;
  final int Function() _written;
  final List<int> saved = [];
  final List<String> overclaims = [];

  _CheckedCheckpoints(this._inner, this._written);

  @override
  Future<void> saveCheckpoint(DownloadCheckpoint checkpoint) {
    saved.add(checkpoint.downloadedBytes);
    final written = _written();
    if (checkpoint.downloadedBytes > written) {
      overclaims.add('${checkpoint.downloadedBytes} > $written');
    }
    return _inner.saveCheckpoint(checkpoint);
  }

  @override
  Future<DownloadCheckpoint?> readCheckpoint(String operationId) =>
      _inner.readCheckpoint(operationId);

  @override
  Future<void> deleteCheckpoint(String operationId) =>
      _inner.deleteCheckpoint(operationId);
}
