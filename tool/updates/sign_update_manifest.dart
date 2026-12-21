import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:cryptography/cryptography.dart' as crypto;

/// Firma l'elenco degli aggiornamenti di una versione (Ed25519 + JCS RFC 8785).
///
/// Uso:
///   dart run tool/updates/sign_update_manifest.dart --version V
///     --kind official|candidate --commit SHA --release-dir DIR --out FILE
///     [--private-key-hex HEX] [--key-id ID] [--key-file PATH]
///
/// Chiave: argomento > CATALOG_SIGNING_PRIVATE_KEY / CATALOG_SIGNING_KEY_ID >
/// file in .local/catalog-keys/.
Future<void> main(List<String> args) async {
  String? version;
  String? kindArg;
  String? commit;
  String? releaseDir;
  String? outPath;
  String? keyIdArg;
  String? privateKeyHexArg;
  String keyFilePath =
      '.local/catalog-keys/aura-catalog-development-2026-01.private';

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (i + 1 >= args.length) break;
    switch (arg) {
      case '--version':
        version = args[++i];
      case '--kind':
        kindArg = args[++i];
      case '--commit':
        commit = args[++i];
      case '--release-dir':
        releaseDir = args[++i];
      case '--out':
        outPath = args[++i];
      case '--key-id':
        keyIdArg = args[++i];
      case '--private-key-hex':
        privateKeyHexArg = args[++i];
      case '--key-file':
        keyFilePath = args[++i];
    }
  }

  final kind = UpdateReleaseKind.tryParse(kindArg);
  if (version == null ||
      kind == null ||
      commit == null ||
      releaseDir == null ||
      outPath == null) {
    stderr.writeln(
      '[FAIL-CLOSED] Uso: --version V --kind official|candidate --commit SHA '
      '--release-dir DIR --out FILE',
    );
    exit(1);
  }

  final keyId = keyIdArg ??
      Platform.environment['CATALOG_SIGNING_KEY_ID'] ??
      'aura-catalog-development-2026-01';
  var privateKeyHex =
      privateKeyHexArg ?? Platform.environment['CATALOG_SIGNING_PRIVATE_KEY'];
  if (privateKeyHex == null || privateKeyHex.trim().isEmpty) {
    final keyFile = File(keyFilePath);
    if (await keyFile.exists()) {
      privateKeyHex = (await keyFile.readAsString()).trim();
    } else {
      stderr.writeln(
        '[FAIL-CLOSED] Nessuna chiave privata in CATALOG_SIGNING_PRIVATE_KEY '
        'né nel file delle chiavi locali.',
      );
      exit(1);
    }
  }
  final seed = _hexToBytes(privateKeyHex.trim());
  if (seed == null || seed.length != 32) {
    stderr.writeln('[FAIL-CLOSED] La chiave privata non è un seme a 32 byte.');
    exit(1);
  }

  // Pacchetti presenti nella cartella della versione.
  String path(String name) => '$releaseDir${Platform.pathSeparator}$name';
  final files = <UpdatePackagePlatform, File>{};
  final installer = File(path('aura_setup_v$version.exe'));
  if (await installer.exists()) {
    files[UpdatePackagePlatform.windowsInstaller] = installer;
  }
  final apk = File(path('aura-v$version-android-arm64.apk'));
  if (await apk.exists()) {
    files[UpdatePackagePlatform.android] = apk;
  }

  try {
    final manifest = await buildUpdateManifest(
      version: version,
      kind: kind,
      sourceCommit: commit,
      keyId: keyId,
      files: files,
      issuedAt: DateTime.now().toUtc(),
    );
    final envelope = await signUpdateManifest(manifest, seed);

    // Auto-verifica con la chiave pubblica derivata dal seme.
    final keyPair = await crypto.Ed25519().newKeyPairFromSeed(seed);
    final publicKey = await keyPair.extractPublicKey();
    final trustStore = InMemoryCatalogTrustStore.fromKeys([
      CatalogPublicKey(
        keyId: keyId,
        algorithm: 'ed25519-v1',
        rawKeyBytes: Uint8List.fromList(publicKey.bytes),
      ),
    ]);
    await UpdateManifestVerifier(trustStore: trustStore).verify(envelope);

    final outFile = File(outPath);
    await outFile.parent.create(recursive: true);
    await outFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(envelope),
    );
    stdout.writeln(
      'Elenco aggiornamenti firmato e verificato: ${outFile.path} '
      '(KeyId: $keyId, pacchetti: ${manifest.packages.length})',
    );
  } on UpdateCheckException catch (e) {
    stderr.writeln('[FAIL-CLOSED] Elenco non valido: ${e.reason.name}');
    exit(1);
  }
}

List<int>? _hexToBytes(String hex) {
  if (hex.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(hex)) return null;
  return [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}
