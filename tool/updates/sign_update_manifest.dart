import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:cryptography/cryptography.dart' as crypto;

import 'update_tool_support.dart';

/// Firma l'elenco degli aggiornamenti di una versione (Ed25519 + JCS RFC 8785).
///
/// Uso:
///   dart run tool/updates/sign_update_manifest.dart --version V
///     --kind official|candidate --commit SHA --release-dir DIR --out FILE
///     [--private-key-hex HEX] [--key-id ID] [--key-file PATH]
///
/// Chiave: argomento > CATALOG_SIGNING_PRIVATE_KEY / CATALOG_SIGNING_KEY_ID >
/// file in .local/catalog-keys/.
Future<void> main(List<String> args) => runFailClosed(() => _sign(args));

Future<void> _sign(List<String> args) async {
  final options = parseToolOptions(args, const {
    '--version',
    '--kind',
    '--commit',
    '--release-dir',
    '--out',
    '--key-id',
    '--private-key-hex',
    '--key-file',
  });
  final version = options['--version'];
  final kind = UpdateReleaseKind.tryParse(options['--kind']);
  final commit = options['--commit'];
  final releaseDir = options['--release-dir'];
  final outPath = options['--out'];
  if (version == null ||
      kind == null ||
      commit == null ||
      releaseDir == null ||
      outPath == null) {
    throw const UpdateToolFailure(
      'Uso: --version V --kind official|candidate --commit SHA '
      '--release-dir DIR --out FILE',
    );
  }
  await requireReleaseDir(releaseDir);

  // Un segreto incollato a mano può finire con uno spazio o un a capo.
  final keyId = (options['--key-id'] ??
          Platform.environment['CATALOG_SIGNING_KEY_ID'] ??
          'aura-catalog-development-2026-01')
      .trim();
  var privateKeyHex = options['--private-key-hex'] ??
      Platform.environment['CATALOG_SIGNING_PRIVATE_KEY'];
  if (privateKeyHex == null || privateKeyHex.trim().isEmpty) {
    final keyFile = File(
      options['--key-file'] ??
          '.local/catalog-keys/aura-catalog-development-2026-01.private',
    );
    if (!await keyFile.exists()) {
      throw const UpdateToolFailure(
        'Nessuna chiave privata in CATALOG_SIGNING_PRIVATE_KEY '
        'né nel file delle chiavi locali.',
      );
    }
    privateKeyHex = await keyFile.readAsString();
  }
  final seed = hexToBytes(privateKeyHex.trim());
  if (seed == null || seed.length != 32) {
    throw const UpdateToolFailure('La chiave privata non è un seme a 32 byte.');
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
    'Elenco aggiornamenti firmato e verificato '
    '(KeyId: $keyId, pacchetti: ${manifest.packages.length})',
  );
}
