import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../provisioning/domain/download_cancellation_token.dart';
import '../provisioning/domain/download_request.dart';
import '../provisioning/infrastructure/artifact_download_engine.dart';
import '../provisioning/infrastructure/download_checkpoint_repository.dart';
import '../provisioning/infrastructure/download_concurrency_controller.dart';
import '../provisioning/infrastructure/provisioning_file_system.dart';
import '../provisioning/infrastructure/provisioning_lock.dart';
import '../provisioning/infrastructure/provisioning_path_resolver.dart';
import 'free_disk_space.dart';
import 'release_feed.dart';
import 'update_manifest.dart';

/// Fase in cui si trova un pacchetto nel magazzino.
enum UpdatePackageState {
  absent,
  waiting,
  downloading,
  verifying,
  ready,
  failed,
}

/// Perché l'ultimo download di un pacchetto si è fermato.
enum UpdatePackageFailure { download, corrupt, noSpace }

/// Fotografia di un pacchetto: fase, byte presenti e spazio che manca.
final class UpdatePackageStatus {
  final UpdatePackageState state;
  final int bytes;
  final UpdatePackageFailure? failure;

  /// Byte da liberare; `0` se lo spazio basta o non è noto.
  final int missingBytes;

  const UpdatePackageStatus({
    required this.state,
    required this.bytes,
    this.failure,
    this.missingBytes = 0,
  });
}

/// Magazzino dell'installer di aggiornamento: lo scarica con ripresa, lo
/// verifica e solo allora gli dà il nome definitivo.
///
/// Tutto sta in [directory]; la parte scaricata in `<directory>/staging`.
/// Nessun metodo lancia eccezioni: i fallimenti si leggono da [status].
final class UpdatePackageStore {
  /// Spazio da lasciare per installare: la copia installata è circa 2,7 GB.
  static const int installReserveBytes = 3000000000;

  /// Attesa prima di ritentare dopo un errore di rete.
  static const Duration retryDelay = Duration(seconds: 30);

  static const Duration _inactivityTimeout = Duration(seconds: 30);
  static const LocalProvisioningFileSystem _files =
      LocalProvisioningFileSystem();

  final String directory;
  final http.Client _client;
  final bool _ownsClient;
  final int? Function(String) _freeSpace;
  final Future<void> Function(Duration)? _wait;
  final Map<String, UpdatePackageFailure> _failures = {};

  _Job? _job;
  Future<void> _commands = Future<void>.value();
  bool _closed = false;

  UpdatePackageStore({
    required this.directory,
    http.Client? client,
    int? Function(String) freeSpace = freeDiskSpace,
    Future<void> Function(Duration)? wait,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _freeSpace = freeSpace,
        _wait = wait;

  late final ProvisioningPathResolver _paths = ProvisioningPathResolver(
    appManagedRoot: Directory(directory).absolute.path,
    bundledRoot:
        '${Directory(directory).absolute.path}${Platform.pathSeparator}bundled',
  );

  /// Percorso definitivo del pacchetto, presente solo dopo la verifica.
  String pathOf(UpdatePackage package) => _pathOfName(package.fileName);

  /// Non calcola mai impronte: si può chiamare di continuo.
  Future<UpdatePackageStatus> status(UpdatePackage package) async {
    // Fotografati prima di leggere il disco: un download che finisce nel
    // frattempo non deve far apparire il pacchetto assente.
    final key = _keyOf(package);
    final job = _job?.key == key ? _job : null;
    final failure = _failures[key];
    if (await _sizeOf(pathOf(package)) == package.sizeBytes) {
      return UpdatePackageStatus(
        state: UpdatePackageState.ready,
        bytes: package.sizeBytes,
      );
    }
    final bytes = await _partBytes(package);
    final missing = _missingBytes(package, bytes);
    if (job != null) {
      return UpdatePackageStatus(
        state: job.state,
        bytes: bytes,
        missingBytes: missing,
      );
    }
    return UpdatePackageStatus(
      state: failure == null
          ? UpdatePackageState.absent
          : UpdatePackageState.failed,
      bytes: bytes,
      failure: failure,
      missingBytes: missing,
    );
  }

  /// Avvia il download e ritorna. Non fa nulla se è già in corso o pronto;
  /// il download di un altro pacchetto viene prima annullato.
  Future<void> download(Uri url, UpdatePackage package) => _serialize(() async {
        final key = _keyOf(package);
        if (_closed || _job?.key == key) return;
        if (await _sizeOf(pathOf(package)) == package.sizeBytes) return;
        await _stop();
        _failures.remove(key);
        if (!isAllowedUpdateUri(url)) {
          _failures[key] = UpdatePackageFailure.download;
          return;
        }
        if (_missingBytes(package, await _partBytes(package)) > 0) {
          _failures[key] = UpdatePackageFailure.noSpace;
          return;
        }
        final job = _Job(key);
        _job = job;
        job.done = _run(job, url, package);
      });

  /// Ferma il download, aspetta che si arresti e conserva la parte scaricata.
  Future<void> cancel() => _serialize(_stop);

  /// Ricalcola dimensione e impronta del file pronto; se non coincidono lo
  /// elimina. Da chiamare subito prima di avviarlo.
  Future<bool> verify(UpdatePackage package) async {
    final path = pathOf(package);
    try {
      final size = await _sizeOf(path);
      if (size == null) return false;
      if (size == package.sizeBytes &&
          await _sha256Of(path) == package.sha256) {
        return true;
      }
      await _files.deleteFileBestEffort(path);
      return false;
    } catch (_) {
      // Illeggibile (per esempio bloccato): non si avvia e non si elimina.
      return false;
    }
  }

  /// Svuota il magazzino, salvo [keepFileName] e la sua parte scaricata.
  /// Non esce mai da [directory] e non segue i collegamenti.
  Future<void> discard({String? keepFileName}) => _serialize(() async {
        final job = _job;
        if (job != null &&
            (keepFileName == null || !job.key.startsWith('$keepFileName|'))) {
          await _stop();
        }
        _failures.removeWhere(
          (key, _) => keepFileName == null || !key.startsWith('$keepFileName|'),
        );
        final keptPart = keepFileName == null
            ? null
            : '${_paths.sanitizeOperationId(keepFileName)}.';
        try {
          await for (final entry
              in Directory(directory).list(followLinks: false)) {
            final name = _nameOf(entry);
            if (name == keepFileName) continue;
            if (keptPart != null && name == 'staging' && entry is Directory) {
              await for (final part in entry.list(followLinks: false)) {
                if (!_nameOf(part).startsWith(keptPart)) await _delete(part);
              }
              continue;
            }
            await _delete(entry);
          }
        } on FileSystemException {
          // Cartella assente o non leggibile: si ritenterà la prossima volta.
        }
      });

  /// Ferma il download e rilascia la rete.
  Future<void> close() {
    _closed = true;
    return _serialize(() async {
      await _stop();
      if (_ownsClient) _client.close();
    });
  }

  /// Un comando alla volta: avvio, arresto e pulizia non si accavallano.
  /// Nessuna eccezione esce: può contenere percorsi.
  Future<void> _serialize(Future<void> Function() command) =>
      _commands = _commands.then((_) => command()).catchError((Object _) {});

  Future<void> _stop() async {
    final job = _job;
    if (job == null) return;
    job.abort.cancel();
    await job.done;
  }

  Future<void> _run(_Job job, Uri url, UpdatePackage package) async {
    try {
      UpdatePackageFailure? failure;
      try {
        failure = await _fetch(job, url, package);
      } catch (_) {
        failure = await _spaceOr(UpdatePackageFailure.download, package);
      }
      if (failure != null && !job.abort.isCancelled) {
        _failures[job.key] = failure;
      }
    } finally {
      // Il magazzino non deve restare occupato, qualunque cosa succeda.
      if (identical(_job, job)) _job = null;
    }
  }

  /// Scarica e verifica; `null` se è riuscito o è stato annullato.
  Future<UpdatePackageFailure?> _fetch(
    _Job job,
    Uri url,
    UpdatePackage package,
  ) async {
    final checkpoints = JsonDownloadCheckpointRepository(
      pathResolver: _paths,
      lock: InMemoryProvisioningLock(),
    );
    final request = DownloadRequest(
      operationId: package.fileName,
      artifactId: package.fileName,
      sourceUri: url,
      expectedSizeBytes: package.sizeBytes,
      timeout: _inactivityTimeout,
    );
    while (!job.abort.isCancelled) {
      job.state = UpdatePackageState.downloading;
      // Il disco può essersi riempito durante l'attesa.
      if (_missingBytes(package, await _partBytes(package)) > 0) {
        return UpdatePackageFailure.noSpace;
      }
      final attemptEnded = Completer<void>();
      final client = _AbortableClient(
        _client,
        Future.any([job.abort.whenCancelled, attemptEnded.future]),
      );
      final engine = DefaultArtifactDownloadEngine(
        httpClient: client,
        fileSystem: _files,
        pathResolver: _paths,
        checkpointRepository: checkpoints,
        concurrencyController: DownloadConcurrencyController(),
      );
      try {
        final result = await engine.downloadArtifact(
          request: request,
          cancellationToken: job.abort,
        );
        if (job.abort.isCancelled) return null;
        final artifact = result.stagingArtifact;
        if (artifact != null) {
          job.state = UpdatePackageState.verifying;
          return await _promote(
            artifact.stagingPath,
            package,
            checkpoints,
            job.abort,
          );
        }
        if (!result.isRetryable || client.refused) {
          return await _spaceOr(UpdatePackageFailure.download, package);
        }
      } finally {
        attemptEnded.complete();
      }
      if (_missingBytes(package, await _partBytes(package)) > 0) {
        return UpdatePackageFailure.noSpace;
      }
      job.state = UpdatePackageState.waiting;
      await _pause(job.abort);
    }
    return null;
  }

  /// Dà il nome definitivo alla parte scaricata, solo se l'impronta coincide.
  /// Se la verifica viene annullata, parte e checkpoint restano per la prossima.
  Future<UpdatePackageFailure?> _promote(
    String partPath,
    UpdatePackage package,
    DownloadCheckpointRepository checkpoints,
    DownloadCancellationToken abort,
  ) async {
    var matches = await _sizeOf(partPath) == package.sizeBytes;
    if (matches) {
      final digest = await _abortableSha256Of(partPath, abort);
      if (digest == null) return null;
      matches = digest == package.sha256;
    }
    if (matches) {
      await _files.renameFile(partPath, pathOf(package));
    } else {
      await _files.deleteFileBestEffort(partPath);
    }
    await checkpoints.deleteCheckpoint(package.fileName);
    await _files.deleteFileBestEffort(
      '${_paths.stagingCheckpointPath(package.fileName)}.bak',
    );
    return matches ? null : UpdatePackageFailure.corrupt;
  }

  /// Attende [retryDelay], o meno se arriva l'annullamento.
  Future<void> _pause(DownloadCancellationToken abort) async {
    final wait = _wait;
    if (wait != null) {
      await Future.any([wait(retryDelay), abort.whenCancelled]);
      return;
    }
    final elapsed = Completer<void>();
    final timer = Timer(retryDelay, elapsed.complete);
    await Future.any([elapsed.future, abort.whenCancelled]);
    timer.cancel();
  }

  Future<UpdatePackageFailure> _spaceOr(
    UpdatePackageFailure other,
    UpdatePackage package,
  ) async =>
      _missingBytes(package, await _partBytes(package)) > 0
          ? UpdatePackageFailure.noSpace
          : other;

  int _missingBytes(UpdatePackage package, int downloaded) {
    try {
      // La cartella può non esistere ancora: si interroga il primo antenato.
      var folder = Directory(directory).absolute;
      while (!folder.existsSync() && folder.parent.path != folder.path) {
        folder = folder.parent;
      }
      final free = _freeSpace(folder.path);
      if (free == null) return 0;
      return max(
        0,
        package.sizeBytes - downloaded + installReserveBytes - free,
      );
    } catch (_) {
      // Spazio non interrogabile (per esempio rete assente): non è noto.
      return 0;
    }
  }

  Future<int> _partBytes(UpdatePackage package) async {
    try {
      final size = await _sizeOf(_paths.stagingPartPath(package.fileName));
      return min(size ?? 0, package.sizeBytes);
    } catch (_) {
      return 0;
    }
  }

  /// Dimensione del file, o `null` se non c'è o non si può leggere.
  Future<int?> _sizeOf(String path) async {
    try {
      return await File(path).length();
    } on FileSystemException {
      return null;
    }
  }

  String _pathOfName(String name) => '$directory${Platform.pathSeparator}$name';

  String _keyOf(UpdatePackage package) =>
      '${package.fileName}|${package.sizeBytes}|${package.sha256}';

  String _nameOf(FileSystemEntity entry) =>
      entry.path.substring(entry.parent.path.length + 1);

  Future<void> _delete(FileSystemEntity entry) async {
    try {
      await entry.delete(recursive: true);
    } on FileSystemException {
      // In uso: resta per la prossima pulizia.
    }
  }
}

/// L'impronta di 1 GB si calcola fuori dall'isolate della grafica.
Future<String> _sha256Of(String path) => Isolate.run(
      () async => (await sha256.bind(File(path).openRead()).first).toString(),
    );

/// Come [_sha256Of], ma si ferma quando [abort] viene annullato e allora
/// restituisce `null`. Ritorna solo a isolate uscito, cioè a file chiuso.
Future<String?> _abortableSha256Of(
  String path,
  DownloadCancellationToken abort,
) async {
  final messages = ReceivePort();
  SendPort? stop;
  unawaited(abort.whenCancelled.then((_) => stop?.send(null)));
  String? digest;
  try {
    await Isolate.spawn(
      _hashWorker,
      (path, messages.sendPort),
      onExit: messages.sendPort,
    );
    await for (final message in messages) {
      if (message == null) break; // Isolate uscito.
      if (message is SendPort) {
        stop = message;
        if (abort.isCancelled) message.send(null);
      } else {
        digest = message as String;
      }
    }
  } finally {
    messages.close();
  }
  if (abort.isCancelled) return null;
  // Senza impronta non si sa nulla del file: non è un'impronta diversa.
  if (digest == null) throw StateError('Impronta non calcolata.');
  return digest;
}

/// Legge a blocchi; tra un blocco e l'altro riceve la richiesta di fermarsi.
/// Uscire dal ciclo chiude il file, cosa che uccidere l'isolate non assicura.
Future<void> _hashWorker((String, SendPort) arguments) async {
  final (path, reply) = arguments;
  var stopped = false;
  final control = ReceivePort()..listen((_) => stopped = true);
  reply.send(control.sendPort);
  try {
    Digest? digest;
    final input = sha256.startChunkedConversion(
      ChunkedConversionSink.withCallback((all) => digest = all.single),
    );
    await for (final chunk in File(path).openRead()) {
      if (stopped) break;
      input.add(chunk);
    }
    if (!stopped) {
      input.close();
      reply.send(digest.toString());
    }
  } catch (_) {
    // Niente impronta: chi aspetta lo capisce dall'uscita. L'errore non va
    // stampato, contiene il percorso.
  } finally {
    control.close();
  }
}

/// Download in corso.
final class _Job {
  final String key;
  final DownloadCancellationToken abort = DownloadCancellationToken();
  UpdatePackageState state = UpdatePackageState.downloading;
  late final Future<void> done;

  _Job(this.key);
}

/// Client di un solo tentativo: non segue i redirect, ammette solo indirizzi
/// `https` e, quando [_stop] si completa, chiude richieste e risposte aperte.
/// Il motore guarda l'annullamento solo all'arrivo di un blocco: senza questo,
/// con un server muto non si fermerebbe.
final class _AbortableClient extends http.BaseClient {
  final http.Client _inner;
  final Future<void> _stop;

  /// Vero se un indirizzo è stato rifiutato: ritentare non serve.
  bool refused = false;

  _AbortableClient(this._inner, this._stop);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!isAllowedUpdateUri(request.url)) {
      refused = true;
      throw http.ClientException('Indirizzo non ammesso.');
    }
    request.followRedirects = false;
    final pending = _inner.send(request);
    final response = await Future.any<http.StreamedResponse?>(
      [pending, _stop.then((_) => null)],
    );
    if (response == null) {
      // Se la risposta arriva dopo, va chiusa subito.
      unawaited(
        pending.then<void>(
          (late) => late.stream.listen(null).cancel(),
          onError: (Object _) {},
        ),
      );
      throw http.ClientException('Richiesta interrotta.');
    }
    return http.StreamedResponse(
      _interruptible(response.stream),
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
    );
  }

  Stream<List<int>> _interruptible(Stream<List<int>> source) {
    StreamSubscription<List<int>>? subscription;
    late final StreamController<List<int>> controller;
    controller = StreamController<List<int>>(
      onListen: () {
        subscription = source.listen(
          controller.add,
          onError: controller.addError,
          onDone: controller.close,
        );
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () => subscription?.cancel(),
    );
    _stop.then((_) {
      if (controller.isClosed) return;
      final open = subscription;
      if (open == null) {
        // Redirect o errore: il motore non legge il corpo.
        unawaited(source.listen(null, onError: (Object _) {}).cancel());
      } else {
        controller.addError(http.ClientException('Risposta interrotta.'));
        unawaited(open.cancel());
      }
      unawaited(controller.close());
    });
    return controller.stream;
  }
}
