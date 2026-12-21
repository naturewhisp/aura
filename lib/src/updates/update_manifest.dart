import 'dart:convert';

import 'package:cryptography/cryptography.dart' as crypto;

import '../provisioning/crypto/rfc8785_jcs_canonicalizer.dart';

/// Motivo per cui un controllo degli aggiornamenti non ha prodotto un esito.
enum UpdateCheckFailure {
  malformedManifest,
  unknownKey,
  badSignature,
  keyNotAllowedForKind,
  network,
  malformedFeed,
}

/// Errore tipizzato del controllo aggiornamenti. Il messaggio non contiene
/// percorsi, URL né la causa originaria.
final class UpdateCheckException implements Exception {
  final UpdateCheckFailure reason;

  const UpdateCheckException(this.reason);

  @override
  String toString() => 'UpdateCheckException(${reason.name})';
}

/// Tipo di pubblicazione: versione ufficiale o release candidate.
enum UpdateReleaseKind {
  official('official'),
  candidate('candidate');

  final String jsonValue;

  const UpdateReleaseKind(this.jsonValue);

  static UpdateReleaseKind? tryParse(Object? value) {
    for (final kind in values) {
      if (kind.jsonValue == value) return kind;
    }
    return null;
  }
}

/// Piattaforma a cui è destinato un pacchetto di aggiornamento.
enum UpdatePackagePlatform {
  windowsInstaller('windows-installer'),
  android('android');

  final String jsonValue;

  const UpdatePackagePlatform(this.jsonValue);

  static UpdatePackagePlatform? tryParse(Object? value) {
    for (final platform in values) {
      if (platform.jsonValue == value) return platform;
    }
    return null;
  }
}

final RegExp _reservedNames = RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$');

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

/// Un file scaricabile della versione, con impronta e dimensione attese.
final class UpdatePackage {
  final UpdatePackagePlatform platform;
  final String fileName;
  final int sizeBytes;
  final String sha256;

  UpdatePackage({
    required this.platform,
    required this.fileName,
    required this.sizeBytes,
    required this.sha256,
  }) {
    if (!_isSafeFileName(fileName) ||
        sizeBytes <= 0 ||
        !_sha256Pattern.hasMatch(sha256)) {
      throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
    }
  }

  /// Il nome diventa un percorso sul disco: niente separatori né `..`.
  static bool _isSafeFileName(String name) {
    if (name.isEmpty || name.trim() != name) return false;
    if (name == '.' || name.contains('..')) return false;
    if (name.contains('/') || name.contains('\\')) return false;
    if (name.contains(':')) return false;
    if (name.endsWith('.') || name.endsWith(' ')) return false;
    for (final ch in const ['<', '>', '"', '|', '?', '*']) {
      if (name.contains(ch)) return false;
    }
    final stem = name.split('.').first.trim().toUpperCase();
    if (_reservedNames.hasMatch(stem)) return false;
    for (final unit in name.codeUnits) {
      if (unit < 0x20 || unit == 0x7f) return false;
    }
    return true;
  }

  factory UpdatePackage.fromJson(Map<dynamic, dynamic> json) {
    final platform = UpdatePackagePlatform.tryParse(json['platform']);
    final fileName = json['fileName'];
    final sizeBytes = json['sizeBytes'];
    final sha256 = json['sha256'];
    if (platform == null ||
        fileName is! String ||
        sizeBytes is! int ||
        sha256 is! String) {
      throw const UpdateCheckException(UpdateCheckFailure.malformedManifest);
    }
    return UpdatePackage(
      platform: platform,
      fileName: fileName,
      sizeBytes: sizeBytes,
      sha256: sha256,
    );
  }

  Map<String, dynamic> toJson() => {
        'platform': platform.jsonValue,
        'fileName': fileName,
        'sizeBytes': sizeBytes,
        'sha256': sha256,
      };
}

/// Elenco degli aggiornamenti di una versione: è il contenuto firmato.
final class UpdateManifest {
  final String schemaVersion;
  final String signatureAlgorithm;
  final String keyId;
  final String version;
  final UpdateReleaseKind releaseKind;
  final String sourceCommit;
  final String issuedAt;
  final List<UpdatePackage> packages;

  UpdateManifest({
    this.schemaVersion = '1.0',
    this.signatureAlgorithm = 'ed25519-v1',
    required this.keyId,
    required this.version,
    required this.releaseKind,
    required this.sourceCommit,
    required this.issuedAt,
    required List<UpdatePackage> packages,
  }) : packages = List.unmodifiable(packages);

  /// Pacchetto per [platform], oppure `null` se la versione non lo include.
  UpdatePackage? packageFor(UpdatePackagePlatform platform) {
    for (final package in packages) {
      if (package.platform == platform) return package;
    }
    return null;
  }

  factory UpdateManifest.fromJson(Map<dynamic, dynamic> json) {
    const failure = UpdateCheckException(UpdateCheckFailure.malformedManifest);
    final schemaVersion = json['schemaVersion'];
    final signatureAlgorithm = json['signatureAlgorithm'];
    final keyId = json['keyId'];
    final version = json['version'];
    final sourceCommit = json['sourceCommit'];
    final issuedAt = json['issuedAt'];
    final rawPackages = json['packages'];
    final kind = UpdateReleaseKind.tryParse(json['releaseKind']);
    if (schemaVersion != '1.0' ||
        signatureAlgorithm is! String ||
        keyId is! String ||
        keyId.isEmpty ||
        version is! String ||
        version.trim() != version ||
        kind == null ||
        sourceCommit is! String ||
        sourceCommit.isEmpty ||
        issuedAt is! String ||
        DateTime.tryParse(issuedAt) == null ||
        rawPackages is! List) {
      throw failure;
    }
    final packages = <UpdatePackage>[];
    for (final raw in rawPackages) {
      if (raw is! Map) throw failure;
      packages.add(UpdatePackage.fromJson(raw));
    }
    if (packages.map((p) => p.platform).toSet().length != packages.length) {
      throw failure;
    }
    return UpdateManifest(
      schemaVersion: schemaVersion as String,
      signatureAlgorithm: signatureAlgorithm,
      keyId: keyId,
      version: version,
      releaseKind: kind,
      sourceCommit: sourceCommit,
      issuedAt: issuedAt,
      packages: packages,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'signatureAlgorithm': signatureAlgorithm,
        'keyId': keyId,
        'version': version,
        'releaseKind': releaseKind.jsonValue,
        'sourceCommit': sourceCommit,
        'issuedAt': issuedAt,
        'packages': [for (final p in packages) p.toJson()],
      };
}

/// Firma [manifest] con il seme Ed25519 a 32 byte [privateKeySeed].
/// Restituisce la busta `{signedPayload, signature}` pronta per il file JSON.
Future<Map<String, dynamic>> signUpdateManifest(
  UpdateManifest manifest,
  List<int> privateKeySeed,
) async {
  final payload = manifest.toJson();
  final canonicalBytes = Rfc8785JcsCanonicalizer.canonicalizeBytes(payload);
  final ed25519 = crypto.Ed25519();
  final keyPair = await ed25519.newKeyPairFromSeed(privateKeySeed);
  final signature = await ed25519.sign(canonicalBytes, keyPair: keyPair);
  return {
    'signedPayload': payload,
    'signature': base64.encode(signature.bytes),
  };
}
