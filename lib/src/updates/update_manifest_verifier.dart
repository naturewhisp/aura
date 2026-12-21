import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as crypto;

import '../provisioning/crypto/catalog_trust_store.dart';
import '../provisioning/crypto/rfc8785_jcs_canonicalizer.dart';
import '../provisioning/domain/release_version_comparer.dart';
import 'update_manifest.dart';

/// Verifica la busta firmata dell'elenco aggiornamenti con le chiavi fidate
/// del catalogo. Ogni fallimento è un [UpdateCheckException].
final class UpdateManifestVerifier {
  /// Chiavi ammesse per le versioni ufficiali.
  static const Set<String> releaseKeyIds = {'aura-catalog-release-2026-01'};

  /// Chiavi ammesse per le release candidate (oltre a quelle di rilascio).
  static const Set<String> _candidateOnlyKeyIds = {
    'aura-catalog-development-2026-01',
  };

  final CatalogTrustStore _trustStore;

  UpdateManifestVerifier({required CatalogTrustStore trustStore})
      : _trustStore = trustStore;

  Future<UpdateManifest> verify(Object? envelopeJson) async {
    try {
      return await _verify(envelopeJson);
    } on UpdateCheckException {
      rethrow;
    } catch (_) {
      throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
    }
  }

  Future<UpdateManifest> _verify(Object? envelopeJson) async {
    if (envelopeJson is! Map) {
      throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
    }
    final signedPayload = envelopeJson['signedPayload'];
    final signature = envelopeJson['signature'];
    if (signedPayload is! Map || signature is! String) {
      throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
    }
    final payload = Map<String, dynamic>.from(signedPayload);
    final manifest = UpdateManifest.fromJson(payload);

    if (manifest.signatureAlgorithm != 'ed25519-v1') {
      throw const UpdateCheckException(UpdateCheckFailure.badSignature);
    }
    final trustedKey = await _trustStore.findTrustedKey(manifest.keyId);
    if (trustedKey == null) {
      throw const UpdateCheckException(UpdateCheckFailure.unknownKey);
    }
    if (trustedKey.algorithm != manifest.signatureAlgorithm) {
      throw const UpdateCheckException(UpdateCheckFailure.badSignature);
    }

    final Uint8List signatureBytes;
    try {
      signatureBytes = Uint8List.fromList(base64.decode(signature));
    } on FormatException {
      throw const UpdateCheckException(UpdateCheckFailure.badSignature);
    }
    if (signatureBytes.length != 64) {
      throw const UpdateCheckException(UpdateCheckFailure.badSignature);
    }

    final canonicalBytes = Rfc8785JcsCanonicalizer.canonicalizeBytes(payload);
    final verified = await crypto.Ed25519().verify(
      canonicalBytes,
      signature: crypto.Signature(
        signatureBytes,
        publicKey: crypto.SimplePublicKey(
          trustedKey.rawKeyBytes,
          type: crypto.KeyPairType.ed25519,
        ),
      ),
    );
    if (!verified) {
      throw const UpdateCheckException(UpdateCheckFailure.badSignature);
    }

    // Regola chiave/tipo: un elenco ufficiale vale solo con la chiave di rilascio.
    final keyAllowed = releaseKeyIds.contains(manifest.keyId) ||
        (manifest.releaseKind == UpdateReleaseKind.candidate &&
            _candidateOnlyKeyIds.contains(manifest.keyId));
    if (!keyAllowed) {
      throw const UpdateCheckException(UpdateCheckFailure.keyNotAllowedForKind);
    }

    // Coerenza tipo/versione: le candidate hanno un suffisso di pre-release.
    if (!ReleaseVersionComparer.isValidSemVer(manifest.version)) {
      throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
    }
    final core = manifest.version.trim().split('+').first;
    final isPreRelease = core.contains('-');
    if (isPreRelease != (manifest.releaseKind == UpdateReleaseKind.candidate)) {
      throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
    }
    return manifest;
  }
}
