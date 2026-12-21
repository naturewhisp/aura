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
