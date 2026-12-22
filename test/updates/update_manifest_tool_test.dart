import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart' as ed;
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late File installer;
  late File apk;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('aura_update_tool_');
    installer =
        File('${dir.path}${Platform.pathSeparator}aura_setup_v0.7.1.exe')
          ..writeAsBytesSync(List<int>.generate(3000, (i) => i % 251));
    apk = File(
        '${dir.path}${Platform.pathSeparator}aura-v0.7.1-android-arm64.apk')
      ..writeAsBytesSync(List<int>.generate(1500, (i) => (i * 7) % 253));
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  Future<UpdateManifest> build() => buildUpdateManifest(
        version: '0.7.1',
        kind: UpdateReleaseKind.official,
        sourceCommit: 'abc123',
        keyId: 'aura-catalog-release-2026-01',
        files: {
          UpdatePackagePlatform.windowsInstaller: installer,
          UpdatePackagePlatform.android: apk,
        },
        issuedAt: DateTime.utc(2026, 12, 21, 10),
      );

  test('buildUpdateManifest calcola dimensione e SHA-256 per ogni file',
      () async {
    final manifest = await build();
    expect(manifest.packages, hasLength(2));
    final win = manifest.packageFor(UpdatePackagePlatform.windowsInstaller)!;
    expect(win.fileName, 'aura_setup_v0.7.1.exe');
    expect(win.sizeBytes, 3000);
    expect(win.sha256,
        crypto.sha256.convert(installer.readAsBytesSync()).toString());
    final android = manifest.packageFor(UpdatePackagePlatform.android)!;
    expect(android.fileName, 'aura-v0.7.1-android-arm64.apk');
    expect(android.sizeBytes, 1500);
    expect(android.sha256,
        crypto.sha256.convert(apk.readAsBytesSync()).toString());
    expect(manifest.issuedAt, '2026-12-21T10:00:00.000Z');
    expect(jsonEncode(manifest.toJson()), isNotEmpty);
  });

  test('checkPackagesAgainstFiles: vuoto sui file giusti', () async {
    final manifest = await build();
    expect(await checkPackagesAgainstFiles(manifest, dir.path), isEmpty);
  });

  test('checkPackagesAgainstFiles: segnala byte cambiato e file mancante',
      () async {
    final manifest = await build();
    final bytes = installer.readAsBytesSync()..[10] ^= 0xff;
    installer.writeAsBytesSync(bytes);
    apk.deleteSync();
    expect(
      await checkPackagesAgainstFiles(manifest, dir.path),
      unorderedEquals(
          ['aura_setup_v0.7.1.exe', 'aura-v0.7.1-android-arm64.apk']),
    );
  });

  test('checkPackagesAgainstFiles: segnala dimensione diversa', () async {
    final manifest = await build();
    installer.writeAsBytesSync([...installer.readAsBytesSync(), 1]);
    expect(await checkPackagesAgainstFiles(manifest, dir.path),
        ['aura_setup_v0.7.1.exe']);
  });

  group('script da riga di comando', () {
    // Seme di prova, usato solo qui.
    final seedHex = '07' * 32;
    const keyId = 'aura-catalog-release-2026-01';
    late String publicKeyHex;

    setUpAll(() async {
      final pair =
          await ed.Ed25519().newKeyPairFromSeed(List<int>.filled(32, 7));
      publicKeyHex = (await pair.extractPublicKey())
          .bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
    });

    String inDir(String name) => '${dir.path}${Platform.pathSeparator}$name';

    Future<ProcessResult> run(String script, List<String> args) => Process.run(
          Platform.resolvedExecutable,
          ['run', 'tool/updates/$script', ...args],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );

    Future<ProcessResult> sign({
      String? releaseDir,
      String? out,
      List<String> extra = const [],
    }) =>
        run('sign_update_manifest.dart', [
          ...['--version', '0.7.1'],
          ...['--kind', 'official'],
          ...['--commit', 'abc123'],
          ...['--release-dir', releaseDir ?? dir.path],
          ...['--out', out ?? inDir('update-manifest.json')],
          ...['--key-id', keyId],
          ...['--private-key-hex', seedHex],
          ...extra,
        ]);

    Future<ProcessResult> verify({
      String? releaseDir,
      List<String> extra = const [],
    }) =>
        run('verify_update_manifest.dart', [
          ...['--manifest', inDir('update-manifest.json')],
          ...['--release-dir', releaseDir ?? dir.path],
          ...['--public-key-hex', publicKeyHex],
          ...['--key-id', keyId],
          ...extra,
        ]);

    void expectNoSecrets(ProcessResult result) {
      for (final output in [result.stdout, result.stderr]) {
        expect(output, isNot(contains('aura_update_tool_')));
        expect(output, isNot(contains(seedHex)));
      }
    }

    void expectFailClosed(ProcessResult result) {
      final err = (result.stderr as String).trim();
      expect(result.exitCode, 1, reason: err);
      expect(err, startsWith('[FAIL-CLOSED] '));
      expect(err.split('\n'), hasLength(1), reason: err);
      expect(err, isNot(contains('#0')));
      expectNoSecrets(result);
    }

    test('firma e verifica: esito 0, senza percorsi né chiavi', () async {
      final signed = await sign();
      expect(signed.exitCode, 0, reason: signed.stderr as String);
      expectNoSecrets(signed);
      final verified = await verify();
      expect(verified.exitCode, 0, reason: verified.stderr as String);
      expectNoSecrets(verified);
    });

    test('firma: ID della chiave con spazi o a capo intorno', () async {
      final manifestPath =
          '${dir.path}${Platform.pathSeparator}update-manifest.json';
      final result = await run('sign_update_manifest.dart', [
        '--version',
        '0.7.1',
        '--kind',
        'official',
        '--commit',
        'abc123',
        '--release-dir',
        dir.path,
        '--out',
        manifestPath,
        '--key-id',
        ' $keyId ',
        '--private-key-hex',
        seedHex,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final envelope = jsonDecode(File(manifestPath).readAsStringSync())
          as Map<String, dynamic>;
      expect((envelope['signedPayload'] as Map)['keyId'], keyId);
    });

    test('firma: cartella della versione inesistente', () async {
      expectFailClosed(await sign(releaseDir: inDir('assente')));
      expect(File(inDir('update-manifest.json')).existsSync(), isFalse);
    });

    test('firma: destinazione non scrivibile', () async {
      // Un file al posto della cartella di destinazione.
      expectFailClosed(
        await sign(out: '${apk.path}${Platform.pathSeparator}elenco.json'),
      );
    });

    test('firma: opzione sconosciuta o senza valore', () async {
      expectFailClosed(await sign(extra: ['--sconosciuta', 'x']));
      expectFailClosed(await sign(extra: ['--key-file']));
      expect(File(inDir('update-manifest.json')).existsSync(), isFalse);
    });

    test('verifica: cartella della versione inesistente', () async {
      // Elenco senza pacchetti: nessun file da cercare, serve il controllo
      // sulla cartella.
      installer.deleteSync();
      apk.deleteSync();
      expect((await sign()).exitCode, 0);
      expectFailClosed(await verify(releaseDir: inDir('assente')));
    });

    test('verifica: JSON non valido o non UTF-8', () async {
      final manifest = File(inDir('update-manifest.json'));
      manifest.writeAsStringSync('{non json');
      expectFailClosed(await verify());
      manifest.writeAsBytesSync([0xff, 0xfe, 0x00]);
      expectFailClosed(await verify());
    });

    test('verifica: opzione sconosciuta o senza valore', () async {
      expect((await sign()).exitCode, 0);
      expectFailClosed(await verify(extra: ['--sconosciuta', 'x']));
      expectFailClosed(await verify(extra: ['--manifest']));
    });
  }, timeout: const Timeout(Duration(minutes: 3)));
}
