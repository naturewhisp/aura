import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';

import 'update_tool_support.dart';

/// Verifica l'elenco degli aggiornamenti: firma, poi file della versione.
///
/// Uso:
///   dart run tool/updates/verify_update_manifest.dart --manifest FILE
///     --release-dir DIR [--public-key-hex HEX --key-id ID]
///
/// Senza override usa `BundledCatalogTrustStore`, cioè le stesse chiavi
/// dell'app. L'override (entrambi gli argomenti) serve solo ai test locali.
Future<void> main(List<String> args) => runFailClosed(() => _verify(args));

Future<void> _verify(List<String> args) async {
  final options = parseToolOptions(args, const {
    '--manifest',
    '--release-dir',
    '--public-key-hex',
    '--key-id',
  });
  final manifestPath = options['--manifest'];
  final releaseDir = options['--release-dir'];
  final publicKeyHex = options['--public-key-hex'];
  final keyId = options['--key-id'];
  if (manifestPath == null || releaseDir == null) {
    throw const UpdateToolFailure('Uso: --manifest FILE --release-dir DIR');
  }
  await requireReleaseDir(releaseDir);
  final file = File(manifestPath);
  if (!await file.exists()) {
    throw const UpdateToolFailure('Elenco degli aggiornamenti non trovato.');
  }

  final CatalogTrustStore trustStore;
  if (publicKeyHex != null && keyId != null) {
    final publicKey = hexToBytes(publicKeyHex.trim());
    if (publicKey == null) {
      throw const UpdateToolFailure('Chiave pubblica non valida.');
    }
    trustStore = InMemoryCatalogTrustStore.fromKeys([
      CatalogPublicKey(
        keyId: keyId,
        algorithm: 'ed25519-v1',
        rawKeyBytes: Uint8List.fromList(publicKey),
      ),
    ]);
  } else {
    trustStore = BundledCatalogTrustStore();
  }

  final Object? envelope;
  try {
    envelope = jsonDecode(await file.readAsString());
  } on FormatException {
    throw const UpdateToolFailure('Elenco non è un JSON valido.');
  }
  final manifest =
      await UpdateManifestVerifier(trustStore: trustStore).verify(envelope);
  final bad = await checkPackagesAgainstFiles(manifest, releaseDir);
  if (bad.isNotEmpty) {
    throw UpdateToolFailure(
      'Pacchetti non conformi all\'elenco: ${bad.join(', ')}',
    );
  }
  stdout.writeln(
    'Elenco aggiornamenti verificato: versione ${manifest.version} '
    '(${manifest.releaseKind.jsonValue}), chiave ${manifest.keyId}, '
    'pacchetti: ${manifest.packages.length}',
  );
}
