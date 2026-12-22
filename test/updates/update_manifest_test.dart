import 'dart:typed_data';

import 'package:aura_core/aura_offline.dart';
import 'package:cryptography/cryptography.dart' as crypto;
import 'package:test/test.dart';

const _releaseKeyId = 'aura-catalog-release-2026-01';
const _developmentKeyId = 'aura-catalog-development-2026-01';
final _sha = 'ab' * 32;

UpdateManifest _manifest({
  String keyId = _releaseKeyId,
  String version = '0.7.1',
  UpdateReleaseKind kind = UpdateReleaseKind.official,
}) {
  return UpdateManifest(
    keyId: keyId,
    version: version,
    releaseKind: kind,
    sourceCommit: 'unknown',
    issuedAt: '2026-12-21T10:00:00Z',
    packages: [
      UpdatePackage(
        platform: UpdatePackagePlatform.windowsInstaller,
        fileName: 'AURA-Setup-$version.exe',
        sizeBytes: 123456,
        sha256: _sha,
      ),
      UpdatePackage(
        platform: UpdatePackagePlatform.android,
        fileName: 'aura-$version.apk',
        sizeBytes: 654321,
        sha256: _sha,
      ),
    ],
  );
}

void main() {
  late List<int> seed;
  late Uint8List publicKey;

  setUpAll(() async {
    seed = List<int>.generate(32, (i) => i + 1);
    final pair = await crypto.Ed25519().newKeyPairFromSeed(seed);
    publicKey = Uint8List.fromList((await pair.extractPublicKey()).bytes);
  });

  UpdateManifestVerifier verifierWith(String registeredAs) {
    return UpdateManifestVerifier(
      trustStore: InMemoryCatalogTrustStore.fromKeys([
        CatalogPublicKey(
          keyId: registeredAs,
          algorithm: 'ed25519-v1',
          rawKeyBytes: publicKey,
        ),
      ]),
    );
  }

  Future<void> expectFailure(
    Future<Object?> Function() action,
    UpdateCheckFailure reason,
  ) async {
    await expectLater(
      action(),
      throwsA(
        isA<UpdateCheckException>().having((e) => e.reason, 'reason', reason),
      ),
    );
  }

  group('UpdateManifestVerifier', () {
    test("firma e verifica: l'elenco torna identico", () async {
      final manifest = _manifest();
      final envelope = await signUpdateManifest(manifest, seed);
      final verified = await verifierWith(_releaseKeyId).verify(envelope);
      expect(verified.toJson(), manifest.toJson());
      expect(verified.packages, hasLength(2));
      expect(
        verified.packageFor(UpdatePackagePlatform.android)?.fileName,
        'aura-0.7.1.apk',
      );
    });

    test('firma alterata: sizeBytes cambiato dopo la firma', () async {
      final envelope = await signUpdateManifest(_manifest(), seed);
      final payload = envelope['signedPayload'] as Map<String, dynamic>;
      (payload['packages'] as List).first['sizeBytes'] = 999;
      await expectFailure(
        () => verifierWith(_releaseKeyId).verify(envelope),
        UpdateCheckFailure.badSignature,
      );
    });

    test('firma non base64 o di lunghezza errata', () async {
      final envelope = await signUpdateManifest(_manifest(), seed);
      for (final bad in ['!!!non-base64!!!', 'AAAA']) {
        await expectFailure(
          () => verifierWith(_releaseKeyId)
              .verify({...envelope, 'signature': bad}),
          UpdateCheckFailure.badSignature,
        );
      }
    });

    test('keyId sconosciuto', () async {
      final envelope = await signUpdateManifest(_manifest(), seed);
      await expectFailure(
        () => verifierWith('altra-chiave').verify(envelope),
        UpdateCheckFailure.unknownKey,
      );
    });

    test('official firmato con chiave non di rilascio', () async {
      final envelope = await signUpdateManifest(
        _manifest(keyId: _developmentKeyId),
        seed,
      );
      await expectFailure(
        () => verifierWith(_developmentKeyId).verify(envelope),
        UpdateCheckFailure.keyNotAllowedForKind,
      );
    });

    test('candidate con chiave di sviluppo è valido', () async {
      final manifest = _manifest(
        keyId: _developmentKeyId,
        version: '0.7.1-rc.1',
        kind: UpdateReleaseKind.candidate,
      );
      final envelope = await signUpdateManifest(manifest, seed);
      final verified = await verifierWith(_developmentKeyId).verify(envelope);
      expect(verified.releaseKind, UpdateReleaseKind.candidate);
      expect(verified.version, '0.7.1-rc.1');
    });

    test('tipo incoerente con la versione', () async {
      final official = await signUpdateManifest(
        _manifest(version: '0.7.1-rc.1'),
        seed,
      );
      await expectFailure(
        () => verifierWith(_releaseKeyId).verify(official),
        UpdateCheckFailure.malformedManifest,
      );
      final candidate = await signUpdateManifest(
        _manifest(kind: UpdateReleaseKind.candidate),
        seed,
      );
      await expectFailure(
        () => verifierWith(_releaseKeyId).verify(candidate),
        UpdateCheckFailure.malformedManifest,
      );
    });

    test('fileName con separatori, .. o vuoto', () async {
      for (final name in ['..\\x.exe', 'a/b.apk', '', '..', 'C:x.exe']) {
        final envelope = await signUpdateManifest(_manifest(), seed);
        final payload = envelope['signedPayload'] as Map<String, dynamic>;
        (payload['packages'] as List).first['fileName'] = name;
        await expectFailure(
          () => verifierWith(_releaseKeyId).verify(envelope),
          UpdateCheckFailure.malformedManifest,
        );
      }
    });

    test('sha256 non valido', () async {
      for (final sha in ['abc', 'AB' * 32, 'zz' * 32, 'ab' * 33]) {
        final envelope = await signUpdateManifest(_manifest(), seed);
        final payload = envelope['signedPayload'] as Map<String, dynamic>;
        (payload['packages'] as List).first['sha256'] = sha;
        await expectFailure(
          () => verifierWith(_releaseKeyId).verify(envelope),
          UpdateCheckFailure.malformedManifest,
        );
      }
    });

    test('sizeBytes zero, negativo o decimale', () async {
      for (final size in [0, -5, 12.5, '10']) {
        final envelope = await signUpdateManifest(_manifest(), seed);
        final payload = envelope['signedPayload'] as Map<String, dynamic>;
        (payload['packages'] as List).first['sizeBytes'] = size;
        await expectFailure(
          () => verifierWith(_releaseKeyId).verify(envelope),
          UpdateCheckFailure.malformedManifest,
        );
      }
    });

    test('campi mancanti o piattaforme duplicate', () async {
      final envelope = await signUpdateManifest(_manifest(), seed);
      final payload = envelope['signedPayload'] as Map<String, dynamic>;
      payload.remove('issuedAt');
      await expectFailure(
        () => verifierWith(_releaseKeyId).verify(envelope),
        UpdateCheckFailure.malformedManifest,
      );

      final duplicated = await signUpdateManifest(_manifest(), seed);
      final dupPayload = duplicated['signedPayload'] as Map<String, dynamic>;
      (dupPayload['packages'] as List)[1]['platform'] = 'windows-installer';
      await expectFailure(
        () => verifierWith(_releaseKeyId).verify(duplicated),
        UpdateCheckFailure.malformedManifest,
      );
    });

    test('envelope non JSON-oggetto', () async {
      for (final bad in <Object?>[null, <Object?>[], 'testo', 42, {}]) {
        await expectFailure(
          () => verifierWith(_releaseKeyId).verify(bad),
          UpdateCheckFailure.malformedManifest,
        );
      }
    });

    test('toString dell\'eccezione non espone cause', () {
      const e = UpdateCheckException(UpdateCheckFailure.network);
      expect(e.toString(), 'UpdateCheckException(network)');
    });
  });

  group('UpdateManifestVerifier: rifiuti aggiuntivi', () {
    Future<void> expectMalformedPatch(
      void Function(Map<String, dynamic> payload) patch,
    ) async {
      final envelope = await signUpdateManifest(_manifest(), seed);
      patch(envelope['signedPayload'] as Map<String, dynamic>);
      await expectFailure(
        () => verifierWith(_releaseKeyId).verify(envelope),
        UpdateCheckFailure.malformedManifest,
      );
    }

    test('nomi riservati di Windows, con o senza estensione', () async {
      for (final name in ['CON', 'con.exe', 'Nul.apk', 'COM1.txt', 'lpt9']) {
        await expectMalformedPatch(
          (p) => (p['packages'] as List).first['fileName'] = name,
        );
      }
    });

    test('nomi che finiscono con punto o spazio o iniziano con spazio',
        () async {
      for (final name in ['a.exe.', 'a.exe ', ' a.exe']) {
        await expectMalformedPatch(
          (p) => (p['packages'] as List).first['fileName'] = name,
        );
      }
    });

    test('nomi con caratteri non validi su Windows', () async {
      for (final name in [
        'a<b.exe',
        'a>b.exe',
        'a"b.exe',
        'a|b.exe',
        'a?b.exe',
        'a*b.exe'
      ]) {
        await expectMalformedPatch(
          (p) => (p['packages'] as List).first['fileName'] = name,
        );
      }
    });

    test('nomi con caratteri fuori da lettere, cifre e . _ + -', () async {
      for (final name in [
        'aura v0.8.0.apk',
        'aura%2fx.apk',
        'aura#x.apk',
        'aurà.apk',
        'aura\u202egpj.apk',
        '-aura.apk',
        '.aura.apk',
        '${'a' * 252}.apk',
      ]) {
        await expectMalformedPatch(
          (p) => (p['packages'] as List).first['fileName'] = name,
        );
      }
    });

    test('version con spazi ai margini', () async {
      for (final v in [' 0.7.1', '0.7.1 ']) {
        await expectMalformedPatch((p) => p['version'] = v);
      }
    });

    test('schemaVersion diversa da 1.0', () async {
      await expectMalformedPatch((p) => p['schemaVersion'] = '2.0');
    });

    test('versione firmata correttamente ma non SemVer valida', () async {
      final envelope = await signUpdateManifest(
        _manifest(version: 'v0.7.1'),
        seed,
      );
      await expectFailure(
        () => verifierWith(_releaseKeyId).verify(envelope),
        UpdateCheckFailure.malformedManifest,
      );
    });

    test("signatureAlgorithm diverso da ed25519-v1", () async {
      final envelope = await signUpdateManifest(
        UpdateManifest(
          signatureAlgorithm: 'rsa-v1',
          keyId: _releaseKeyId,
          version: '0.7.1',
          releaseKind: UpdateReleaseKind.official,
          sourceCommit: 'unknown',
          issuedAt: '2026-12-21T10:00:00Z',
          packages: const [],
        ),
        seed,
      );
      await expectFailure(
        () => verifierWith(_releaseKeyId).verify(envelope),
        UpdateCheckFailure.badSignature,
      );
    });

    test("chiave fidata con algoritmo diverso", () async {
      final envelope = await signUpdateManifest(_manifest(), seed);
      final verifier = UpdateManifestVerifier(
        trustStore: InMemoryCatalogTrustStore.fromKeys([
          CatalogPublicKey(
            keyId: _releaseKeyId,
            algorithm: 'altro-algoritmo',
            rawKeyBytes: publicKey,
          ),
        ]),
      );
      await expectFailure(
        () => verifier.verify(envelope),
        UpdateCheckFailure.badSignature,
      );
    });

    test('candidate firmato con chiave fidata né di rilascio né di sviluppo',
        () async {
      final envelope = await signUpdateManifest(
        _manifest(
          keyId: 'chiave-terza',
          version: '0.7.1-rc.1',
          kind: UpdateReleaseKind.candidate,
        ),
        seed,
      );
      await expectFailure(
        () => verifierWith('chiave-terza').verify(envelope),
        UpdateCheckFailure.keyNotAllowedForKind,
      );
    });
  });

  group('ReleaseVersionComparer.compareVersionStrings', () {
    test('ordine SemVer con pre-release', () {
      expect(
          ReleaseVersionComparer.compareVersionStrings('0.7.0', '0.7.0-rc.1'),
          greaterThan(0));
      expect(
          ReleaseVersionComparer.compareVersionStrings(
              '0.7.0-rc.2', '0.7.0-rc.1'),
          greaterThan(0));
      expect(ReleaseVersionComparer.compareVersionStrings('0.7.1', '0.7.0'),
          greaterThan(0));
      expect(ReleaseVersionComparer.compareVersionStrings('0.7.0', '0.7.0'), 0);
      expect(ReleaseVersionComparer.compareVersionStrings('0.7.0', '0.7.1'),
          lessThan(0));
    });

    test('versione non valida lancia', () {
      expect(
        () => ReleaseVersionComparer.compareVersionStrings('v0.7.0', '0.7.0'),
        throwsA(isA<ProvisioningException>()),
      );
    });
  });
}
