import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

import 'update_manifest.dart';

/// Dimensione e SHA-256 di [file], calcolati a stream senza caricarlo in RAM.
Future<(int, String)> _measure(File file) async {
  final digest = await crypto.sha256.bind(file.openRead()).first;
  return (await file.length(), digest.toString());
}

/// Nome del file senza la cartella, con qualunque separatore.
String _baseName(String path) => path.split(RegExp(r'[\\/]')).last;

/// Costruisce l'elenco della versione [version] misurando i file indicati.
/// Il nome dei pacchetti è il nome del file; i pacchetti seguono l'ordine
/// delle piattaforme nell'enum, così l'elenco è riproducibile.
Future<UpdateManifest> buildUpdateManifest({
  required String version,
  required UpdateReleaseKind kind,
  required String sourceCommit,
  required String keyId,
  required Map<UpdatePackagePlatform, File> files,
  required DateTime issuedAt,
}) async {
  final packages = <UpdatePackage>[];
  for (final platform in UpdatePackagePlatform.values) {
    final file = files[platform];
    if (file == null) continue;
    final (size, hash) = await _measure(file);
    packages.add(
      UpdatePackage(
        platform: platform,
        fileName: _baseName(file.path),
        sizeBytes: size,
        sha256: hash,
      ),
    );
  }
  return UpdateManifest(
    keyId: keyId,
    version: version,
    releaseKind: kind,
    sourceCommit: sourceCommit,
    issuedAt: issuedAt.toUtc().toIso8601String(),
    packages: packages,
  );
}

/// Confronta i pacchetti dell'elenco con i file in [releaseDir].
/// Restituisce i nomi dei pacchetti assenti o con dimensione/SHA-256 diversi.
Future<List<String>> checkPackagesAgainstFiles(
  UpdateManifest manifest,
  String releaseDir,
) async {
  final bad = <String>[];
  for (final package in manifest.packages) {
    final file =
        File('$releaseDir${Platform.pathSeparator}${package.fileName}');
    if (!await file.exists()) {
      bad.add(package.fileName);
      continue;
    }
    final (size, hash) = await _measure(file);
    if (size != package.sizeBytes || hash != package.sha256) {
      bad.add(package.fileName);
    }
  }
  return bad;
}
