import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_app/src/platform/windows/windows_update_installer.dart';
import 'package:aura_app/src/updates/update_installer.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _mutex = 'AURA_UPDATE_IN_PROGRESS_MUTEX';
const _installDirectory = r'C:\Program Files\A.U.R.A. di prova';
final _sep = Platform.pathSeparator;
final _url = Uri.parse('https://github.com/naturewhisp/aura/x.exe');

/// Il contenuto del file è `abc`, di cui l'impronta è nota.
final _package = UpdatePackage(
  platform: UpdatePackagePlatform.windowsInstaller,
  fileName: 'aura_setup_v0.8.0.exe',
  sizeBytes: 3,
  sha256: 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
);

/// Nessuna richiesta esce davvero: si contano tutte, e risponde solo se il
/// test ha preparato un [body].
final class _FakeNetwork implements HttpClient {
  int requests = 0;

  /// Completato alla prima richiesta.
  final Completer<void> used = Completer<void>();

  Stream<List<int>> Function()? body;
  int length = 0;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    _count();
    final response = body;
    if (response == null) throw const SocketException('rete vietata');
    return _Request(_Response(response(), length));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    _count();
    throw const SocketException('rete vietata nei test');
  }

  void _count() {
    requests++;
    if (!used.isCompleted) used.complete();
  }
}

final class _Headers implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final class _Request implements HttpClientRequest {
  final HttpClientResponse response;

  _Request(this.response);

  @override
  final HttpHeaders headers = _Headers();

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();

  @override
  Future<HttpClientResponse> close() async => response;

  // Le impostazioni della richiesta non interessano.
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final class _Response extends Stream<List<int>> implements HttpClientResponse {
  final Stream<List<int>> content;

  @override
  final int contentLength;

  _Response(this.content, this.contentLength);

  @override
  int get statusCode => 200;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => 'OK';

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  final HttpHeaders headers = _Headers();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      content.listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final class _Harness {
  final Directory root;
  final _FakeNetwork network = _FakeNetwork();

  final List<(String, List<String>)> launches = [];
  int exits = 0;
  int waits = 0;
  bool Function()? mutex;
  Future<void> Function()? onWait;
  Object? launchError;
  Object? exitError;
  bool closing = false;
  void Function()? onFreeSpace;
  int? installFree = 10 * UpdatePackageStore.installReserveBytes;
  int? storeFree;

  _Harness(this.root);

  String get updates => '${root.path}${_sep}updates';
  File get marker => File('$updates${_sep}installing.json');
  File get file => File('$updates${_sep}package$_sep${_package.fileName}');

  /// Un installatore nuovo è un nuovo avvio dell'app.
  WindowsUpdateInstaller installer() => HttpOverrides.runZoned(
        () => WindowsUpdateInstaller(
          store: UpdatePackageStore(
            directory: '$updates${_sep}package',
            freeSpace: (_) => storeFree,
          ),
          updatesDirectory: updates,
          installDirectory: _installDirectory,
          requestExit: () async {
            exits++;
            if (exitError case final error?) throw error;
          },
          launch: (executable, arguments) async {
            // Il segnaposto è già su disco quando l'installer parte.
            expect(marker.existsSync(), isTrue);
            launches.add((executable, arguments));
            if (launchError case final error?) throw error;
          },
          mutexExists: (name) {
            expect(name, _mutex);
            return mutex?.call() ?? true;
          },
          wait: (duration) async {
            expect(duration, const Duration(milliseconds: 200));
            waits++;
            await onWait?.call();
          },
          isClosing: () => closing,
          freeSpace: (directory) {
            expect(directory, _installDirectory);
            onFreeSpace?.call();
            return installFree;
          },
        ),
        createHttpClient: (_) => network,
      );

  void download([String content = 'abc']) {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  void mark({String? fileName, String? raw}) {
    marker.parent.createSync(recursive: true);
    marker.writeAsStringSync(raw ??
        jsonEncode({
          'fileName': fileName ?? _package.fileName,
          'sha256': _package.sha256,
        }));
  }
}

/// Apre [path] senza condividerlo, come fa un antivirus che lo sta esaminando:
/// gli altri ne leggono la dimensione ma non il contenuto. Restituisce la
/// funzione che lo rilascia.
void Function() _openExclusively(String path) {
  final kernel = DynamicLibrary.open('kernel32.dll');
  final alloc = kernel.lookupFunction<Pointer<Uint16> Function(Uint32, IntPtr),
      Pointer<Uint16> Function(int, int)>('LocalAlloc');
  final free = kernel.lookupFunction<Pointer<Void> Function(Pointer<Uint16>),
      Pointer<Void> Function(Pointer<Uint16>)>('LocalFree');
  final create = kernel.lookupFunction<
      IntPtr Function(Pointer<Uint16>, Uint32, Uint32, Pointer<Void>, Uint32,
          Uint32, IntPtr),
      int Function(Pointer<Uint16>, int, int, Pointer<Void>, int, int,
          int)>('CreateFileW');
  final close = kernel
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

  const genericRead = 0x80000000;
  const openExisting = 3;
  final units = path.codeUnits;
  final text = alloc(0x40, (units.length + 1) * 2);
  for (var i = 0; i < units.length; i++) {
    text[i] = units[i];
  }
  final handle = create(text, genericRead, 0, nullptr, openExisting, 0x80, 0);
  free(text);
  expect(handle, isNot(-1));
  return () => close(handle);
}

Matcher _refused(String code) => throwsA(isA<UpdateInstallerException>()
    .having((error) => error.code, 'code', code));

void main() {
  late _Harness h;

  setUp(() async {
    h = _Harness(await Directory.systemTemp.createTemp('aura_win_update_'));
  });

  tearDown(() async {
    expect(h.network.requests, 0);
    await h.root.delete(recursive: true);
  });

  test('piattaforma Windows, sempre installabile', () async {
    final installer = h.installer();
    expect(installer.platform, UpdatePackagePlatform.windowsInstaller);
    expect(await installer.canInstall(), isTrue);
    await installer.requestPermission();
    expect(WindowsUpdateInstaller.startTimeout, const Duration(minutes: 2));
  });

  test("avvia l'installer con i parametri del contratto", () async {
    h.download();
    await h.installer().install(_package);
    final (executable, arguments) = h.launches.single;
    expect(executable, h.file.path);
    expect(arguments, [
      '/SILENT',
      '/SUPPRESSMSGBOXES',
      '/NOCANCEL',
      '/NORESTART',
      '/SP-',
      '/AURAUPDATE=1',
      '/DIR=$_installDirectory',
      '/LOG=${h.updates}${_sep}install.log',
    ]);
    expect(jsonDecode(h.marker.readAsStringSync()),
        {'fileName': _package.fileName, 'sha256': _package.sha256});
  });

  test("chiude l'app solo quando l'installer è partito", () async {
    h.download();
    final installer = h.installer();
    var started = false;
    h.mutex = () => started;
    h.onWait = () async {
      expect(h.exits, 0);
      expect((await installer.status(_package)).phase,
          UpdateInstallPhase.installing);
      started = h.waits == 3;
    };
    await installer.install(_package);
    expect(h.waits, 3);
    expect(h.exits, 1);
    expect((await installer.status(_package)).phase,
        UpdateInstallPhase.installing);
  });

  test("installer eliminato o fermato dall'antivirus: l'app resta aperta",
      () async {
    h.download();
    h.mutex = () => false;
    final installer = h.installer();
    await expectLater(
        installer.install(_package), _refused(UpdateInstallError.blocked));
    expect(h.waits, 600);
    expect(h.exits, 0);
    expect(h.marker.existsSync(), isFalse);
    expect((await installer.status(_package)).phase, UpdateInstallPhase.ready);
  });

  test("app in chiusura durante la verifica: l'installer non si avvia",
      () async {
    h.download();
    // Dopo l'impronta e subito prima dell'avvio.
    h.onFreeSpace = () => h.closing = true;
    await expectLater(h.installer().install(_package),
        throwsA(isA<UpdateInstallerException>()));
    expect(h.launches, isEmpty);
    expect(h.exits, 0);
    expect(h.marker.existsSync(), isFalse);
  });

  test('avvio rifiutato da Windows', () async {
    h.download();
    h.launchError = const ProcessException('x', []);
    await expectLater(
        h.installer().install(_package), _refused(UpdateInstallError.blocked));
    expect(h.waits, 0);
    expect(h.exits, 0);
    expect(h.marker.existsSync(), isFalse);
  });

  test('file alterato dopo il download: non si avvia', () async {
    h.download('abd');
    await expectLater(h.installer().install(_package),
        _refused(UpdateInstallError.modelCorrupt));
    expect(h.launches, isEmpty);
    expect(h.marker.existsSync(), isFalse);
    expect(h.exits, 0);
  });

  test(
    'file intatto ma illeggibile: blocked, e resta dov\'è',
    () async {
      h.download();
      final installer = h.installer();
      final release = _openExclusively(h.file.path);
      try {
        await expectLater(
            installer.install(_package), _refused(UpdateInstallError.blocked));
      } finally {
        release();
      }
      expect(h.launches, isEmpty);
      expect(h.marker.existsSync(), isFalse);
      expect(h.file.readAsStringSync(), 'abc');
      expect(
          (await installer.status(_package)).phase, UpdateInstallPhase.ready);
    },
    // La condivisione esclusiva esiste solo su Windows.
    skip: !Platform.isWindows,
  );

  test('file pronto sparito: blocked, senza riscaricare da solo', () async {
    h.download();
    final installer = h.installer();
    expect((await installer.status(_package)).phase, UpdateInstallPhase.ready);
    h.file.deleteSync();

    for (var i = 0; i < 2; i++) {
      final status = await installer.status(_package);
      expect(status.phase, UpdateInstallPhase.failed);
      expect(status.error, UpdateInstallError.blocked);
    }
    await expectLater(
        installer.install(_package), _refused(UpdateInstallError.blocked));
    expect(h.launches, isEmpty);
    expect(h.marker.existsSync(), isFalse);

    // Un altro pacchetto non ne risente.
    final other = UpdatePackage(
      platform: _package.platform,
      fileName: _package.fileName,
      sizeBytes: _package.sizeBytes,
      sha256: 'ab' * 32,
    );
    expect((await installer.status(other)).phase, UpdateInstallPhase.idle);

    // Solo una richiesta di download lo riscarica.
    expect(h.network.requests, 0);
    await installer.download(_url, _package);
    await h.network.used.future;
    expect((await installer.status(_package)).phase,
        isNot(UpdateInstallPhase.failed));
    await installer.cancelDownload();
    h.network.requests = 0;
  });

  test('scaricato e tolto prima di qualunque lettura: blocked', () async {
    h.network
      ..body = (() => Stream.value(utf8.encode('abc')))
      ..length = 3;
    final installer = h.installer();
    await installer.download(_url, _package);
    while (!h.file.existsSync()) {
      await pumpEventQueue();
    }
    h.file.deleteSync();

    var status = await installer.status(_package);
    while (status.phase == UpdateInstallPhase.downloading ||
        status.phase == UpdateInstallPhase.verifying) {
      await pumpEventQueue();
      status = await installer.status(_package);
    }
    expect(status.phase, UpdateInstallPhase.failed);
    expect(status.error, UpdateInstallError.blocked);
    expect(h.network.requests, 1);
    h.network.requests = 0;
  });

  test('download annullato a metà: idle con la parte, non blocked', () async {
    final big = UpdatePackage(
      platform: _package.platform,
      fileName: _package.fileName,
      sizeBytes: 3 * 1024 * 1024,
      sha256: 'ab' * 32,
    );
    // Arrivano 2 MB, poi il server tace.
    final server = StreamController<List<int>>()
      ..add(Uint8List(2 * 1024 * 1024));
    h.network
      ..body = (() => server.stream)
      ..length = big.sizeBytes;
    final installer = h.installer();
    await installer.download(_url, big);
    while ((await installer.status(big)).bytes == 0) {
      await pumpEventQueue();
    }
    await installer.cancelDownload();

    final status = await installer.status(big);
    expect(status.phase, UpdateInstallPhase.idle);
    expect(status.bytes, 2 * 1024 * 1024);
    expect(h.network.requests, 1);
    h.network.requests = 0;
  });

  test('installare un file già sparito: blocked', () async {
    await expectLater(
        h.installer().install(_package), _refused(UpdateInstallError.blocked));
    expect(h.launches, isEmpty);
  });

  test('pacchetto eliminato con discard: non risulta bloccato', () async {
    h.download();
    final installer = h.installer();
    await installer.status(_package);
    await installer.discard(keepFileName: 'altro.exe');
    expect((await installer.status(_package)).phase, UpdateInstallPhase.idle);
  });

  test('file alterato e rimosso dalla verifica: non risulta bloccato',
      () async {
    h.download('abd');
    final installer = h.installer();
    await installer.status(_package);
    await expectLater(
        installer.install(_package), _refused(UpdateInstallError.modelCorrupt));
    expect((await installer.status(_package)).phase, UpdateInstallPhase.idle);
  });

  test('spazio finito prima di installare', () async {
    h.download();
    h.installFree = UpdatePackageStore.installReserveBytes - 1;
    final installer = h.installer();
    await expectLater(
        installer.install(_package), _refused(UpdateInstallError.noSpace));
    expect(h.launches, isEmpty);
    expect(h.marker.existsSync(), isFalse);
    expect((await installer.status(_package)).phase, UpdateInstallPhase.ready);
  });

  test('spazio non noto: si installa', () async {
    h.download();
    h.installFree = null;
    await h.installer().install(_package);
    expect(h.launches, hasLength(1));
  });

  test('segnaposto non scrivibile: non si avvia', () async {
    h.download();
    Directory(h.marker.path).createSync(recursive: true);
    await expectLater(
        h.installer().install(_package), _refused(UpdateInstallError.unknown));
    expect(h.launches, isEmpty);
    expect(h.exits, 0);
  });

  for (final throws in [false, true]) {
    test(
        "l'installer rinuncia e l'app è ancora aperta "
        '(${throws ? 'chiusura fallita' : 'chiusura tornata'}): notInstalled',
        () async {
      h.download();
      if (throws) h.exitError = StateError('guasto');
      var alive = true;
      h.mutex = () => alive;
      final installer = h.installer();
      await installer.install(_package);
      expect((await installer.status(_package)).phase,
          UpdateInstallPhase.installing);
      alive = false;
      final status = await installer.status(_package);
      expect(status.phase, UpdateInstallPhase.failed);
      expect(status.error, UpdateInstallError.notInstalled);
      // Anche se il mutex ricompare, quel tentativo è finito.
      alive = true;
      expect((await installer.status(_package)).error,
          UpdateInstallError.notInstalled);
    });
  }

  test('segnaposto di un avvio precedente: notInstalled', () async {
    h.download();
    h.mark();
    final installer = h.installer();
    final status = await installer.status(_package);
    expect(status.phase, UpdateInstallPhase.failed);
    expect(status.error, UpdateInstallError.notInstalled);
    expect(status.bytes, 3);

    await installer.download(_url, _package);
    expect((await installer.status(_package)).phase, UpdateInstallPhase.ready);
    expect(h.marker.existsSync(), isFalse);
  });

  test('install rimuove il segnaposto vecchio e ne scrive uno nuovo', () async {
    h.download();
    h.mark(fileName: 'vecchio.exe');
    await h.installer().install(_package);
    expect(h.marker.readAsStringSync(), contains(_package.fileName));
  });

  test('discard conserva il segnaposto solo se è del file tenuto', () async {
    h.download();
    h.mark();
    final installer = h.installer();
    await installer.discard(keepFileName: _package.fileName);
    expect(h.marker.existsSync(), isTrue);
    expect(h.file.existsSync(), isTrue);
    await installer.discard(keepFileName: 'altro.exe');
    expect(h.marker.existsSync(), isFalse);
    expect(h.file.existsSync(), isFalse);
    h.mark();
    await installer.discard();
    expect(h.marker.existsSync(), isFalse);
  });

  for (final raw in ['{', '[]', '{"fileName": 3}']) {
    test('segnaposto illeggibile ignorato: $raw', () async {
      h.download();
      h.mark(raw: raw);
      expect((await h.installer().status(_package)).phase,
          UpdateInstallPhase.ready);
      expect(h.marker.existsSync(), isFalse);
    });
  }

  test('niente di scaricato: idle, con lo spazio che manca', () async {
    h.storeFree = UpdatePackageStore.installReserveBytes;
    expect(
      await h.installer().status(_package),
      const UpdateInstallStatus(
          phase: UpdateInstallPhase.idle, missingBytes: 3),
    );
  });

  test('download rifiutato subito: lancia il codice', () async {
    h.storeFree = 0;
    final installer = h.installer();
    await expectLater(installer.download(_url, _package),
        _refused(UpdateInstallError.noSpace));
    final status = await installer.status(_package);
    expect(status.phase, UpdateInstallPhase.failed);
    expect(status.error, UpdateInstallError.noSpace);

    h.storeFree = null;
    await expectLater(
      installer.download(Uri.parse('http://example.test/x.exe'), _package),
      _refused(UpdateInstallError.download),
    );
  });

  test('copia portatile riconosciuta', () {
    expect(WindowsUpdateInstaller.isInstalledCopy(h.root.path), isFalse);
    File('${h.root.path}${_sep}unins000.exe').createSync();
    expect(WindowsUpdateInstaller.isInstalledCopy(h.root.path), isTrue);
  });
}
