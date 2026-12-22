import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_core/aura_offline.dart';
import 'package:cryptography/cryptography.dart' as crypto;
import 'package:test/test.dart';

const _releaseKeyId = 'aura-catalog-release-2026-01';
const _developmentKeyId = 'aura-catalog-development-2026-01';
final _feedUri = Uri.parse(UpdateChecker.feedUrl);

class _FakeTransport implements UpdateHttpTransport {
  final Map<Uri, Object> responses;
  final List<Uri> calls = [];

  _FakeTransport(this.responses);

  @override
  Future<List<int>> get(Uri uri, {required int maxBytes}) async {
    calls.add(uri);
    final response = responses[uri];
    if (response == null) {
      throw const UpdateCheckException(UpdateCheckFailure.network);
    }
    if (response is Exception) throw response;
    final bytes = response is List<int> ? response : utf8.encode('$response');
    if (bytes.length > maxBytes) {
      throw const UpdateCheckException(UpdateCheckFailure.network);
    }
    return bytes;
  }

  @override
  Future<void> close() async {}
}

PublishedRelease _rel(String version,
    {bool pre = false, bool manifest = true}) {
  return PublishedRelease(
    version: version,
    isPrerelease: pre,
    pageUrl: 'https://github.com/naturewhisp/aura/releases/tag/v$version',
    manifestUrl: manifest
        ? Uri.parse(
            'https://github.com/naturewhisp/aura/releases/download/v$version/update-manifest.json',
          )
        : null,
  );
}

Map<String, Object?> _feedItem(String version, {bool pre = false}) => {
      'tag_name': 'v$version',
      'draft': false,
      'prerelease': pre,
      'html_url': 'https://github.com/naturewhisp/aura/releases/tag/v$version',
      'assets': [
        {
          'name': 'update-manifest.json',
          'size': 100,
          'browser_download_url':
              'https://github.com/naturewhisp/aura/releases/download/v$version/update-manifest.json',
        },
      ],
    };

Uri _manifestUri(String version) => Uri.parse(
      'https://github.com/naturewhisp/aura/releases/download/v$version/update-manifest.json',
    );

/// Server grezzo su 127.0.0.1: invia una risposta fissa e poi lascia la
/// connessione aperta, così si vede se è il client a interromperla.
class _StallingServer {
  final ServerSocket _server;
  final Completer<void> clientGone = Completer<void>();
  final Completer<void> requestSeen = Completer<void>();
  int connections = 0;

  _StallingServer._(this._server);

  static Future<_StallingServer> start(String reply) async {
    final server = _StallingServer._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    );
    server._server.listen((socket) {
      server.connections++;
      void gone() {
        if (!server.clientGone.isCompleted) server.clientGone.complete();
        socket.destroy();
      }

      socket.done.ignore();
      socket.listen(
        (_) {
          if (server.requestSeen.isCompleted) return;
          server.requestSeen.complete();
          socket.write(reply);
        },
        onError: (_) => gone(),
        onDone: gone,
      );
    });
    return server;
  }

  Future<Socket> connect() =>
      Socket.connect(InternetAddress.loopbackIPv4, _server.port);

  Future<void> close() => _server.close();
}

/// Client che porta ogni indirizzo `https` al server locale, in chiaro.
HttpClient _clientTo(Future<Socket> Function() connect) => HttpClient()
  ..connectionFactory = (uri, proxyHost, proxyPort) =>
      Future.value(ConnectionTask.fromSocket(connect(), () {}));

void main() {
  group('updatePackageUri', () {
    UpdatePackage package(String fileName) => UpdatePackage(
          platform: UpdatePackagePlatform.android,
          fileName: fileName,
          sizeBytes: 1000,
          sha256: 'ab' * 32,
        );

    UpdateManifest manifest(String version, UpdatePackage package) =>
        UpdateManifest(
          keyId: _releaseKeyId,
          version: version,
          releaseKind: UpdateReleaseKind.official,
          sourceCommit: 'unknown',
          issuedAt: '2026-12-22T10:00:00Z',
          packages: [package],
        );

    test('indirizzo derivato da versione e nome del pacchetto', () {
      final apk = package('aura-v0.8.0-android-arm64.apk');
      final uri = updatePackageUri(manifest('0.8.0', apk), apk);
      expect(
        uri.toString(),
        'https://github.com/naturewhisp/aura/releases/download/v0.8.0/aura-v0.8.0-android-arm64.apk',
      );
      expect(isAllowedUpdateUri(uri), isTrue);
    });

    test('segmenti codificati: nessuno può aggiungere un percorso', () {
      final apk = package('a.apk');
      final uri = updatePackageUri(manifest('0.8.0/../x?y#z', apk), apk);
      expect(uri.pathSegments, [
        'naturewhisp',
        'aura',
        'releases',
        'download',
        'v0.8.0/../x?y#z',
        'a.apk',
      ]);
      expect(uri.hasQuery, isFalse);
      expect(uri.hasFragment, isFalse);
    });
  });

  group('IoUpdateHttpTransport: interruzione', () {
    const shortTimeout = Duration(milliseconds: 200);
    // Troppo lungo per scattare: qui deve bastare il limite di dimensione.
    const longTimeout = Duration(minutes: 5);
    final uri = Uri.parse('https://aggiornamenti.test/elenco.json');
    final throwsNetwork = throwsA(
      isA<UpdateCheckException>()
          .having((e) => e.reason, 'reason', UpdateCheckFailure.network),
    );

    Future<void> expectInterrupted(String reply, Duration timeout) async {
      final server = await _StallingServer.start(reply);
      final transport = IoUpdateHttpTransport(
        client: _clientTo(server.connect),
        timeout: timeout,
      );
      addTearDown(server.close);
      addTearDown(transport.close);
      await expectLater(transport.get(uri, maxBytes: 100), throwsNetwork);
      // Il trasporto è ancora aperto: la connessione l'ha chiusa la richiesta.
      await server.clientGone.future;
      expect(server.connections, 1);
    }

    test('scaduto in attesa della risposta', () async {
      await expectInterrupted('', shortTimeout);
    });

    test('scaduto a metà del corpo', () async {
      await expectInterrupted(
        'HTTP/1.1 200 OK\r\nContent-Length: 50\r\n\r\nmeta',
        shortTimeout,
      );
    });

    test('scaduto a metà del corpo di un rinvio', () async {
      await expectInterrupted(
        'HTTP/1.1 302 Found\r\nLocation: /altro\r\n'
        'Content-Length: 50\r\n\r\nmeta',
        shortTimeout,
      );
    });

    test('dimensione dichiarata oltre il limite: non aspetta il corpo',
        () async {
      await expectInterrupted(
        'HTTP/1.1 200 OK\r\nContent-Length: 5000\r\n\r\nmeta',
        longTimeout,
      );
    });

    test('corpo oltre il limite senza dimensione dichiarata', () async {
      await expectInterrupted(
        'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n'
        '65\r\n${'a' * 101}\r\n',
        longTimeout,
      );
    });

    test('stato di errore: non aspetta il corpo', () async {
      await expectInterrupted(
        'HTTP/1.1 500 Errore\r\nContent-Length: 50\r\n\r\nmeta',
        longTimeout,
      );
    });

    test('scaduto prima della connessione: nessuna richiesta parte dopo',
        () async {
      final server = await _StallingServer.start('');
      final connected = Completer<Socket>();
      final transport = IoUpdateHttpTransport(
        client: _clientTo(() => connected.future),
        timeout: shortTimeout,
      );
      addTearDown(server.close);
      addTearDown(transport.close);
      await expectLater(transport.get(uri, maxBytes: 100), throwsNetwork);

      connected.complete(await server.connect());
      await server.clientGone.future;
      expect(server.requestSeen.isCompleted, isFalse);
    });

    test('risposta entro i limiti: byte restituiti', () async {
      final server = await _StallingServer.start(
        'HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nmeta',
      );
      final transport =
          IoUpdateHttpTransport(client: _clientTo(server.connect));
      addTearDown(server.close);
      addTearDown(transport.close);
      expect(utf8.decode(await transport.get(uri, maxBytes: 100)), 'meta');
    });
  });

  group('pickUpdateTarget', () {
    String? pick(String installed, List<PublishedRelease> releases) =>
        pickUpdateTarget(installedVersion: installed, releases: releases)
            ?.version;

    test('ufficiale: ignora le pre-release', () {
      expect(
        pick('0.7.0', [_rel('0.7.1-rc.1', pre: true), _rel('0.7.1')]),
        '0.7.1',
      );
      expect(pick('0.7.0', [_rel('0.7.1-rc.1', pre: true)]), isNull);
    });

    test('candidate: vede candidate e ufficiali', () {
      expect(
        pick('0.7.0-rc.1', [_rel('0.7.0-rc.2', pre: true), _rel('0.7.0')]),
        '0.7.0',
      );
      expect(
        pick('0.7.0-rc.1', [_rel('0.7.0-rc.2', pre: true)]),
        '0.7.0-rc.2',
      );
    });

    test('versione piu vecchia o non SemVer: nessun bersaglio', () {
      expect(pick('0.7.1', [_rel('0.7.0')]), isNull);
      expect(pick('unknown', [_rel('0.7.0')]), isNull);
    });

    test('ufficiale: un tag RC con flag prerelease falso non e proposto', () {
      expect(pick('0.7.0', [_rel('0.8.0-rc.1')]), isNull);
      expect(pick('0.7.0', [_rel('0.8.0-rc.1'), _rel('0.7.1')]), '0.7.1');
      expect(pick('0.7.0', [_rel('0.8.0-rc.1+b5')]), isNull);
    });

    test('salta la piu recente senza elenco (Review Focus 1)', () {
      expect(
        pick('0.6.0', [_rel('0.7.1', manifest: false), _rel('0.7.0')]),
        '0.7.0',
      );
      expect(pick('0.6.0', [_rel('0.7.1', manifest: false)]), isNull);
    });
  });

  group('isUpdateAllowed', () {
    bool allowed(String installed, String version, {bool pre = false}) =>
        isUpdateAllowed(
            installedVersion: installed, version: version, isPrerelease: pre);

    test('serve una versione più nuova', () {
      expect(allowed('0.7.0', '0.7.1'), isTrue);
      expect(allowed('0.7.1', '0.7.1'), isFalse);
      expect(allowed('0.7.1', '0.7.0'), isFalse);
    });

    test('canale: ufficiale non vede candidate, candidate vede entrambe', () {
      expect(allowed('0.7.0', '0.8.0-rc.1'), isFalse);
      expect(allowed('0.7.0', '0.8.0', pre: true), isFalse);
      expect(allowed('0.8.0-rc.1', '0.8.0-rc.2'), isTrue);
      expect(allowed('0.8.0-rc.1', '0.8.0'), isTrue);
    });

    test('versioni non valide: mai ammesse', () {
      expect(allowed('unknown', '0.7.1'), isFalse);
      expect(allowed('0.7.0', 'x'), isFalse);
    });
  });

  group('parseReleaseFeed', () {
    late Object? fixture;

    setUpAll(() {
      fixture = jsonDecode(
        File('test/fixtures/github_releases_sample.json').readAsStringSync(),
      );
    });

    test('esclude le bozze e conserva pageUrl e canale', () {
      final releases = parseReleaseFeed(fixture);
      expect(releases.map((r) => r.version), [
        '0.7.0',
        '0.6.14-rc.3',
        '0.6.13',
        '0.6.13-rc.1',
      ]);
      expect(
        releases.first.pageUrl,
        'https://github.com/naturewhisp/aura/releases/tag/v0.7.0',
      );
      expect(releases.first.isPrerelease, isFalse);
      expect(releases[1].isPrerelease, isTrue);
      expect(releases.every((r) => r.manifestUrl == null), isTrue);
    });

    test('scarta tag non SemVer e pagine fuori dal repository', () {
      final releases = parseReleaseFeed([
        _feedItem('0.8.0'),
        {..._feedItem('0.8.1'), 'tag_name': 'release-0.8.1'},
        {..._feedItem('0.8.2'), 'html_url': 'https://evil.example/releases/x'},
        'non una mappa',
      ]);
      expect(releases.map((r) => r.version), ['0.8.0']);
      expect(releases.single.manifestUrl, _manifestUri('0.8.0'));
    });

    test("l'elenco solo https", () {
      final item = _feedItem('0.8.0');
      final insecure = {
        ...item,
        'assets': [
          {
            'name': 'update-manifest.json',
            'browser_download_url': 'http://github.com/x/update-manifest.json',
          },
        ],
      };
      expect(parseReleaseFeed([insecure]).single.manifestUrl, isNull);
    });

    test("l'elenco rifiuta indirizzi con credenziali", () {
      final item = _feedItem('0.8.0');
      final withCredentials = {
        ...item,
        'assets': [
          {
            'name': 'update-manifest.json',
            'browser_download_url':
                'https://user:pass@github.com/x/update-manifest.json',
          },
        ],
      };
      expect(parseReleaseFeed([withCredentials]).single.manifestUrl, isNull);
    });

    test('isAllowedUpdateUri: assoluto, https, host, senza credenziali', () {
      expect(isAllowedUpdateUri(Uri.parse('https://github.com/a')), isTrue);
      expect(isAllowedUpdateUri(Uri.parse('http://github.com/a')), isFalse);
      expect(
          isAllowedUpdateUri(Uri.parse('https://u:p@github.com/a')), isFalse);
      expect(isAllowedUpdateUri(Uri.parse('https://u@github.com/a')), isFalse);
      expect(isAllowedUpdateUri(Uri.parse('/relativo')), isFalse);
      expect(isAllowedUpdateUri(Uri.parse('https:///a')), isFalse);
    });

    test('JSON che non e una lista: malformedFeed', () {
      expect(
        () => parseReleaseFeed({'message': 'API rate limit'}),
        throwsA(
          isA<UpdateCheckException>().having(
            (e) => e.reason,
            'reason',
            UpdateCheckFailure.malformedFeed,
          ),
        ),
      );
    });
  });

  group('UpdateChecker.check', () {
    late List<int> seed;
    late Uint8List publicKey;

    setUpAll(() async {
      seed = List<int>.generate(32, (i) => i + 7);
      final pair = await crypto.Ed25519().newKeyPairFromSeed(seed);
      publicKey = Uint8List.fromList((await pair.extractPublicKey()).bytes);
    });

    UpdateManifestVerifier verifier() => UpdateManifestVerifier(
          trustStore: InMemoryCatalogTrustStore.fromKeys([
            CatalogPublicKey(
              keyId: _releaseKeyId,
              algorithm: 'ed25519-v1',
              rawKeyBytes: publicKey,
            ),
            CatalogPublicKey(
              keyId: _developmentKeyId,
              algorithm: 'ed25519-v1',
              rawKeyBytes: publicKey,
            ),
          ]),
        );

    Future<Map<String, dynamic>> signed(
      String version, {
      String keyId = _releaseKeyId,
      UpdateReleaseKind kind = UpdateReleaseKind.official,
    }) {
      return signUpdateManifest(
        UpdateManifest(
          keyId: keyId,
          version: version,
          releaseKind: kind,
          sourceCommit: 'unknown',
          issuedAt: '2026-12-21T10:00:00Z',
          packages: [
            UpdatePackage(
              platform: UpdatePackagePlatform.windowsInstaller,
              fileName: 'AURA-Setup-$version.exe',
              sizeBytes: 1000,
              sha256: 'ab' * 32,
            ),
          ],
        ),
        seed,
      );
    }

    Future<UpdateCheckResult> run(
      _FakeTransport transport, {
      String installed = '0.7.0',
    }) {
      return UpdateChecker(transport: transport, verifier: verifier())
          .check(installedVersion: installed);
    }

    void expectFailed(UpdateCheckResult r, UpdateCheckFailure reason) {
      expect(r, isA<UpdateCheckFailed>());
      expect((r as UpdateCheckFailed).reason, reason);
    }

    test('elenco valido: UpdateAvailable con la pagina del tag', () async {
      final transport = _FakeTransport({
        _feedUri: jsonEncode([_feedItem('0.7.1')]),
        _manifestUri('0.7.1'): jsonEncode(await signed('0.7.1')),
      });
      final result = await run(transport);
      expect(result, isA<UpdateAvailable>());
      final available = result as UpdateAvailable;
      expect(available.manifest.version, '0.7.1');
      expect(
        available.pageUrl,
        'https://github.com/naturewhisp/aura/releases/tag/v0.7.1',
      );
      expect(available.envelope['signature'], isA<String>());
      expect(available.envelope['signedPayload'], isA<Map>());
    });

    test('nessuna versione con elenco: UpToDate e una sola richiesta',
        () async {
      final fixture =
          File('test/fixtures/github_releases_sample.json').readAsStringSync();
      final transport = _FakeTransport({_feedUri: fixture});
      expect(await run(transport), isA<UpToDate>());
      expect(transport.calls, [_feedUri]);
    });

    test('versione dell\'elenco diversa dal tag: malformedManifest', () async {
      final transport = _FakeTransport({
        _feedUri: jsonEncode([_feedItem('0.7.1')]),
        _manifestUri('0.7.1'): jsonEncode(await signed('0.7.2')),
      });
      expectFailed(await run(transport), UpdateCheckFailure.malformedManifest);
    });

    test('ufficiale firmato con la chiave di sviluppo: rifiutato', () async {
      final transport = _FakeTransport({
        _feedUri: jsonEncode([_feedItem('0.7.1')]),
        _manifestUri('0.7.1'):
            jsonEncode(await signed('0.7.1', keyId: _developmentKeyId)),
      });
      expectFailed(
          await run(transport), UpdateCheckFailure.keyNotAllowedForKind);
    });

    test('ufficiale: RC con flag falso non produce mai UpdateAvailable',
        () async {
      final transport = _FakeTransport({
        _feedUri: jsonEncode([_feedItem('0.8.0-rc.1')]),
        _manifestUri('0.8.0-rc.1'): jsonEncode(
          await signed('0.8.0-rc.1', kind: UpdateReleaseKind.candidate),
        ),
      });
      expect(await run(transport), isA<UpToDate>());
    });

    test('candidate installata: riceve una candidate', () async {
      final transport = _FakeTransport({
        _feedUri: jsonEncode([_feedItem('0.8.0-rc.2', pre: true)]),
        _manifestUri('0.8.0-rc.2'): jsonEncode(
          await signed('0.8.0-rc.2', kind: UpdateReleaseKind.candidate),
        ),
      });
      expect(
        await run(transport, installed: '0.8.0-rc.1'),
        isA<UpdateAvailable>(),
      );
    });

    test('elenco non JSON: malformedManifest', () async {
      final transport = _FakeTransport({
        _feedUri: jsonEncode([_feedItem('0.7.1')]),
        _manifestUri('0.7.1'): '<html>',
      });
      expectFailed(await run(transport), UpdateCheckFailure.malformedManifest);
    });

    test('trasporto che fallisce: network', () async {
      final transport = _FakeTransport({
        _feedUri: const UpdateCheckException(UpdateCheckFailure.network),
      });
      expectFailed(await run(transport), UpdateCheckFailure.network);
    });

    test('eccezione generica del trasporto: network, mai propagata', () async {
      final transport =
          _FakeTransport({_feedUri: const FormatException('boom')});
      expectFailed(await run(transport), UpdateCheckFailure.network);
    });

    test('feed "<html>": malformedFeed', () async {
      final transport = _FakeTransport({_feedUri: '<html>'});
      expectFailed(await run(transport), UpdateCheckFailure.malformedFeed);
    });

    test('feed oggetto (limite di richieste): malformedFeed', () async {
      final transport = _FakeTransport({
        _feedUri: jsonEncode({'message': 'rate limit'})
      });
      expectFailed(await run(transport), UpdateCheckFailure.malformedFeed);
    });

    test('feed oltre il limite: network', () async {
      final transport =
          _FakeTransport({_feedUri: List<int>.filled(1024 * 1024 + 1, 32)});
      expectFailed(await run(transport), UpdateCheckFailure.network);
    });
  });
}
