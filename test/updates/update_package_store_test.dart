import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

const _mega = 1024 * 1024;
const _etag = '"etag-prova"';
final _url = Uri.parse('https://example.test/aura_setup_v9.0.0.exe');
final _sep = Platform.pathSeparator;

Uint8List _bytes(int length, [int seed = 1]) {
  final random = Random(seed);
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

UpdatePackage _package(
  List<int> content, {
  String name = 'aura_setup_v9.0.0.exe',
}) =>
    UpdatePackage(
      platform: UpdatePackagePlatform.windowsInstaller,
      fileName: name,
      sizeBytes: content.length,
      sha256: sha256.convert(content).toString(),
    );

/// Risposta 200 o, se la richiesta ha `Range`, 206 dal punto chiesto.
http.StreamedResponse _serve(http.BaseRequest request, List<int> content) {
  final range = request.headers['Range'];
  var start = 0;
  if (range != null) {
    start = int.parse(range.substring('bytes='.length, range.length - 1));
  }
  return http.StreamedResponse(
    Stream<List<int>>.value(content.sublist(start)),
    range == null ? 200 : 206,
    headers: {
      'etag': _etag,
      if (range != null)
        'content-range': 'bytes $start-${content.length - 1}/${content.length}',
    },
  );
}

/// I primi [count] blocchi da 1 MB di [content].
Iterable<List<int>> _blocks(List<int> content, int count) sync* {
  for (var i = 0; i < count; i++) {
    yield content.sublist(i * _mega, (i + 1) * _mega);
  }
}

/// Risposta che invia [count] MB e poi cade.
http.StreamedResponse _drop(List<int> content, int count) {
  Stream<List<int>> body() async* {
    yield* Stream.fromIterable(_blocks(content, count));
    throw const SocketException('rete caduta');
  }

  return http.StreamedResponse(body(), 200, headers: {'etag': _etag});
}

/// Risposta che invia [count] MB e poi resta muta.
http.StreamedResponse _stall(
  List<int> content,
  int count, {
  void Function()? onCancel,
}) {
  final controller = StreamController<List<int>>(onCancel: onCancel);
  for (final block in _blocks(content, count)) {
    controller.add(block);
  }
  return http.StreamedResponse(controller.stream, 200,
      headers: {'etag': _etag});
}

void main() {
  late Directory root;
  late String directory;
  late List<http.BaseRequest> requests;
  late List<Duration> waits;
  final stores = <UpdatePackageStore>[];

  setUp(() {
    root = Directory.systemTemp.createTempSync('aura_update_store_');
    directory = '${root.path}${_sep}AURA${_sep}updates${_sep}package';
    requests = [];
    waits = [];
  });

  tearDown(() async {
    for (final store in stores) {
      await store.close();
    }
    stores.clear();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  UpdatePackageStore newStore(
    Future<http.StreamedResponse> Function(http.BaseRequest) handler, {
    int? Function(String)? freeSpace,
    Future<void> Function(Duration)? wait,
  }) {
    final store = UpdatePackageStore(
      directory: directory,
      client: MockClient.streaming((request, _) {
        requests.add(request);
        return handler(request);
      }),
      freeSpace: freeSpace ?? (_) => null,
      wait: (duration) {
        waits.add(duration);
        return wait == null ? Future<void>.value() : wait(duration);
      },
    );
    stores.add(store);
    return store;
  }

  Future<UpdatePackageStatus> until(
    UpdatePackageStore store,
    UpdatePackage package,
    bool Function(UpdatePackageStatus) test,
  ) async {
    while (true) {
      final status = await store.status(package);
      if (test(status)) return status;
      await pumpEventQueue();
    }
  }

  Future<UpdatePackageStatus> settled(
    UpdatePackageStore store,
    UpdatePackage package,
  ) =>
      until(
        store,
        package,
        (s) =>
            s.state == UpdatePackageState.ready ||
            s.state == UpdatePackageState.failed,
      );

  File partFile() => Directory('$directory${_sep}staging')
      .listSync()
      .whereType<File>()
      .singleWhere((f) => f.path.endsWith('.part'));

  test('scarica, verifica e diventa pronto', () async {
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore((r) async => _serve(r, content));

    expect((await store.status(package)).state, UpdatePackageState.absent);
    await store.download(_url, package);
    final status = await settled(store, package);

    expect(status.state, UpdatePackageState.ready);
    expect(status.bytes, package.sizeBytes);
    expect(status.failure, isNull);
    expect(status.missingBytes, 0);
    expect(File(store.pathOf(package)).readAsBytesSync(), content);
    expect(requests.single.followRedirects, isFalse);

    await store.download(_url, package);
    expect(requests, hasLength(1), reason: 'gia pronto: nessuna richiesta');
  });

  test('un file finale di dimensione diversa non è pronto', () async {
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore((r) async => _serve(r, content));
    File(store.pathOf(package))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);

    expect((await store.status(package)).state, UpdatePackageState.absent);
    await store.download(_url, package);
    await settled(store, package);
    expect(File(store.pathOf(package)).readAsBytesSync(), content);
  });

  test('rete caduta a metà: aspetta 30 secondi e riprende dal punto raggiunto',
      () async {
    final content = _bytes(6 * _mega);
    final package = _package(content);
    final resume = Completer<void>();
    final store = newStore(
      (r) async =>
          requests.length == 1 ? _drop(content, 5) : _serve(r, content),
      wait: (_) => resume.future,
    );

    await store.download(_url, package);
    final waiting = await until(
      store,
      package,
      (s) => s.state == UpdatePackageState.waiting,
    );
    expect(waiting.failure, isNull);
    expect(waiting.bytes, greaterThanOrEqualTo(4 * _mega));
    expect(waits, [const Duration(seconds: 30)]);
    expect(UpdatePackageStore.retryDelay, const Duration(seconds: 30));

    resume.complete();
    final status = await settled(store, package);

    expect(status.state, UpdatePackageState.ready);
    expect(requests[1].headers['Range'], 'bytes=${4 * _mega}-');
    expect(requests[1].headers['If-Range'], _etag);
  });

  test('errore del server: riprova finché riesce', () async {
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore(
      (r) async => requests.length < 4
          ? http.StreamedResponse(const Stream.empty(), 503)
          : _serve(r, content),
    );

    await store.download(_url, package);
    final status = await settled(store, package);

    expect(status.state, UpdatePackageState.ready);
    expect(waits, hasLength(3));
  });

  test('riprende dopo la chiusura dell\'app', () async {
    final content = _bytes(6 * _mega);
    final package = _package(content);
    final first = newStore((_) async => _stall(content, 5));
    await first.download(_url, package);
    await until(first, package, (s) => s.bytes >= 5 * _mega);
    await first.close();

    final second = newStore((r) async => _serve(r, content));
    await second.download(_url, package);
    final status = await settled(second, package);

    expect(status.state, UpdatePackageState.ready);
    expect(requests.last.headers['Range'], 'bytes=${4 * _mega}-');
    expect(requests.last.headers['If-Range'], _etag);
  });

  test('404: fallisce senza riprovare, un nuovo download riparte', () async {
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore(
      (r) async => requests.length == 1
          ? http.StreamedResponse(const Stream.empty(), 404)
          : _serve(r, content),
    );

    await store.download(_url, package);
    final failed = await settled(store, package);
    expect(failed.failure, UpdatePackageFailure.download);
    expect(waits, isEmpty);

    final other = _package(content, name: 'altro.exe');
    expect((await store.status(other)).state, UpdatePackageState.absent);
    expect((await store.status(other)).failure, isNull);

    await store.download(_url, package);
    expect((await settled(store, package)).state, UpdatePackageState.ready);
  });

  test('impronta diversa: file eliminato', () async {
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore((r) async => _serve(r, _bytes(3000, 2)));

    await store.download(_url, package);
    final status = await settled(store, package);

    expect(status.failure, UpdatePackageFailure.corrupt);
    expect(status.bytes, 0);
    expect(File(store.pathOf(package)).existsSync(), isFalse);
    expect(
      Directory(directory).listSync(recursive: true).whereType<File>(),
      isEmpty,
    );
  });

  test('spazio insufficiente: nessuna richiesta di rete', () async {
    final package = _package(_bytes(3000));
    const free = 1000000;
    final store = newStore(
      (r) async => throw StateError('rete non ammessa'),
      freeSpace: (_) => free,
    );
    const missing = 3000 + 3000000000 - free;
    expect(UpdatePackageStore.installReserveBytes, 3000000000);
    expect((await store.status(package)).missingBytes, missing);

    await store.download(_url, package);
    final status = await store.status(package);

    expect(status.state, UpdatePackageState.failed);
    expect(status.failure, UpdatePackageFailure.noSpace);
    expect(status.missingBytes, missing);
    expect(requests, isEmpty);
  });

  test('disco pieno a metà download: noSpace senza riprovare', () async {
    final content = _bytes(6 * _mega);
    final package = _package(content);
    var free = 4000000000;
    final store = newStore(
      (r) async {
        free = 1000;
        return _drop(content, 5);
      },
      freeSpace: (_) => free,
    );

    await store.download(_url, package);
    final status = await settled(store, package);

    expect(status.failure, UpdatePackageFailure.noSpace);
    expect(status.missingBytes, greaterThan(0));
    expect(waits, isEmpty);
    expect(requests, hasLength(1));
  });

  test('spazio sconosciuto: scarica comunque', () async {
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore((r) async => _serve(r, content));

    expect((await store.status(package)).missingBytes, 0);
    await store.download(_url, package);
    expect((await settled(store, package)).state, UpdatePackageState.ready);
  });

  test('redirect https seguito', () async {
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore(
      (r) async => r.url == _url
          ? http.StreamedResponse(const Stream.empty(), 302,
              headers: {'location': 'https://cdn.example.test/file'})
          : _serve(r, content),
    );

    await store.download(_url, package);

    expect((await settled(store, package)).state, UpdatePackageState.ready);
    expect(requests.map((r) => r.followRedirects), [false, false]);
  });

  for (final location in [
    'http://cdn.example.test/file',
    'https://utente:segreto@cdn.example.test/file',
  ]) {
    test('redirect verso ${Uri.parse(location).scheme} non ammesso rifiutato',
        () async {
      final package = _package(_bytes(3000));
      final store = newStore(
        (r) async => http.StreamedResponse(const Stream.empty(), 302,
            headers: {'location': location}),
      );

      await store.download(_url, package);
      final status = await settled(store, package);

      expect(status.failure, UpdatePackageFailure.download);
      expect(requests, hasLength(1));
      expect(waits, isEmpty);
    });
  }

  test('indirizzo non https rifiutato', () async {
    final package = _package(_bytes(3000));
    final store = newStore((r) async => throw StateError('rete non ammessa'));

    await store.download(Uri.parse('http://example.test/a.exe'), package);
    final status = await store.status(package);

    expect(status.failure, UpdatePackageFailure.download);
    expect(requests, isEmpty);
  });

  test('cancel con server muto si completa e conserva la parte scaricata',
      () async {
    final content = _bytes(6 * _mega);
    final package = _package(content);
    var released = false;
    final store = newStore(
      (_) async => _stall(content, 5, onCancel: () => released = true),
    );
    await store.download(_url, package);
    await until(store, package, (s) => s.bytes >= 5 * _mega);
    await store.download(_url, package);
    expect(requests, hasLength(1), reason: 'gia in corso');

    await store.cancel();

    final status = await store.status(package);
    expect(status.state, UpdatePackageState.absent);
    expect(status.failure, isNull);
    expect(partFile().lengthSync(), 5 * _mega);
    expect(released, isTrue);
    expect(waits, isEmpty);
  });

  test('cancel mentre il server non risponde si completa', () async {
    final package = _package(_bytes(3000));
    final sent = Completer<void>();
    final store = newStore((_) {
      sent.complete();
      return Completer<http.StreamedResponse>().future;
    });
    await store.download(_url, package);
    await sent.future;

    await store.cancel();

    expect((await store.status(package)).state, UpdatePackageState.absent);
  });

  test('cancel interrompe l\'attesa', () async {
    final package = _package(_bytes(3000));
    final store = newStore(
      (_) async => http.StreamedResponse(const Stream.empty(), 500),
      wait: (_) => Completer<void>().future,
    );
    await store.download(_url, package);
    await until(store, package, (s) => s.state == UpdatePackageState.waiting);

    await store.cancel();

    expect((await store.status(package)).state, UpdatePackageState.absent);
    expect(requests, hasLength(1));
  });

  test('un pacchetto diverso annulla il primo e parte', () async {
    final content = _bytes(6 * _mega);
    final first = _package(content);
    final other = _bytes(3000, 3);
    final second = _package(other, name: 'aura_setup_v9.1.0.exe');
    final store = newStore(
      (r) async => requests.length == 1 ? _stall(content, 5) : _serve(r, other),
    );
    await store.download(_url, first);
    await until(store, first, (s) => s.bytes >= 5 * _mega);

    await store.download(_url, second);

    expect((await settled(store, second)).state, UpdatePackageState.ready);
    expect((await store.status(first)).state, UpdatePackageState.absent);
  });

  test('verify falso ed elimina se un byte cambia dopo la verifica', () async {
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore((r) async => _serve(r, content));
    expect(await store.verify(package), isFalse);
    await store.download(_url, package);
    await settled(store, package);
    expect(await store.verify(package), isTrue);

    final file = File(store.pathOf(package));
    file.writeAsBytesSync([...content.sublist(1), content.first]);

    expect(await store.verify(package), isFalse);
    expect(file.existsSync(), isFalse);
    expect((await store.status(package)).state, UpdatePackageState.absent);
  });

  test('discard conserva solo il file indicato e la sua parte', () async {
    final content = _bytes(3000);
    final kept = _package(content);
    final store = newStore((r) async => _serve(r, content));
    await store.download(_url, kept);
    await settled(store, kept);
    File put(String name) => File('$directory$_sep$name')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    final old = put('aura_setup_v8.0.0.exe');
    final oldPart = put('staging${_sep}aura_setup_v8_0_0_exe.part');
    final keptPart = put('staging${_sep}aura_setup_v9_0_0_exe.part');

    await store.discard(keepFileName: kept.fileName);

    expect(File(store.pathOf(kept)).existsSync(), isTrue);
    expect(keptPart.existsSync(), isTrue);
    expect(old.existsSync(), isFalse);
    expect(oldPart.existsSync(), isFalse);

    await store.discard();
    expect(Directory(directory).listSync(), isEmpty);
  });

  test('discard non tocca le cartelle vicine', () async {
    final aura = '${root.path}${_sep}AURA';
    final model = File('$aura${_sep}staging${_sep}modello.gguf')
      ..createSync(recursive: true)
      ..writeAsStringSync('pesi');
    final beside = File('$aura${_sep}updates${_sep}stato.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore((r) async => _serve(r, content));
    await store.download(_url, package);
    await settled(store, package);

    await store.discard();

    expect(model.readAsStringSync(), 'pesi');
    expect(beside.existsSync(), isTrue);
    expect(File(store.pathOf(package)).existsSync(), isFalse);
  });

  test('cancel durante la verifica: parte conservata, poi pronto senza rete',
      () async {
    // Parte completa e checkpoint già sul disco: il download va dritto alla
    // verifica, abbastanza lunga da poterla interrompere.
    final content = Uint8List(64 * _mega);
    final package = _package(content);
    final staging = '$directory${_sep}staging$_sep';
    final part = File('${staging}aura_setup_v9_0_0_exe.part')
      ..createSync(recursive: true)
      ..writeAsBytesSync(content);
    final checkpoint = File('${staging}aura_setup_v9_0_0_exe.checkpoint.json')
      ..writeAsStringSync(jsonEncode(DownloadCheckpoint(
        operationId: package.fileName,
        artifactId: package.fileName,
        sourceUri: _url.toString(),
        strongEtag: _etag,
        downloadedBytes: content.length,
        expectedSizeBytes: content.length,
        createdAtUtc: DateTime.utc(2026),
        updatedAtUtc: DateTime.utc(2026),
      ).toJson()));
    final saved = checkpoint.readAsStringSync();
    final store = newStore((r) async => throw StateError('rete non ammessa'));

    Future<void> cancelWhileVerifying() async {
      await store.download(_url, package);
      await until(
        store,
        package,
        (s) => s.state == UpdatePackageState.verifying,
      );
      await store.cancel();
    }

    await cancelWhileVerifying();

    final status = await store.status(package);
    expect(status.state, UpdatePackageState.absent);
    expect(status.failure, isNull);
    expect(status.bytes, package.sizeBytes);
    expect(part.existsSync(), isTrue);
    expect(checkpoint.existsSync(), isTrue);

    await store.download(_url, package);
    expect((await settled(store, package)).state, UpdatePackageState.ready);
    expect(requests, isEmpty);

    // Il file interrotto non resta aperto: si può eliminare subito.
    File(store.pathOf(package)).renameSync(part.path);
    checkpoint.writeAsStringSync(saved);
    await cancelWhileVerifying();
    await store.discard();
    expect(Directory(directory).listSync(), isEmpty);
  });

  test('spazio non interrogabile: nessuna eccezione e magazzino usabile',
      () async {
    final content = _bytes(3000);
    final package = _package(content);
    final store = newStore(
      (r) async => requests.length == 1
          ? http.StreamedResponse(const Stream.empty(), 404)
          : _serve(r, content),
      freeSpace: (path) => throw FileSystemException('illeggibile', path),
    );

    expect((await store.status(package)).missingBytes, 0);
    await store.download(_url, package);
    final failed = await settled(store, package);
    expect(failed.failure, UpdatePackageFailure.download);

    await store.download(_url, package);
    expect((await settled(store, package)).state, UpdatePackageState.ready);
  });

  test('freeDiskSpace: positivo per la cartella temporanea, null altrove', () {
    expect(freeDiskSpace(root.path), greaterThan(0));
    final missingDrive = 'ZYXWVUTSRQPONMLKJIHGFED'
        .split('')
        .firstWhere((d) => !Directory('$d:\\').existsSync());
    expect(freeDiskSpace('$missingDrive:\\'), isNull);
  }, testOn: 'windows');
}
