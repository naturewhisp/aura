import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';

/// Verifica l'elenco degli aggiornamenti: firma, poi file della versione.
///
/// Uso:
///   dart run tool/updates/verify_update_manifest.dart --manifest FILE
///     --release-dir DIR [--public-key-hex HEX --key-id ID]
///
/// Senza override usa `BundledCatalogTrustStore`, cioè le stesse chiavi
/// dell'app. L'override (entrambi gli argomenti) serve solo ai test locali.
Future<void> main(List<String> args) async {
  String? manifestPath;
  String? releaseDir;
  String? publicKeyHex;
  String? keyId;
  for (var i = 0; i + 1 < args.length; i++) {
    switch (args[i]) {
      case '--manifest':
        manifestPath = args[++i];
      case '--release-dir':
        releaseDir = args[++i];
      case '--public-key-hex':
        publicKeyHex = args[++i];
      case '--key-id':
        keyId = args[++i];
    }
  }
  if (manifestPath == null || releaseDir == null) {
    stderr.writeln('[FAIL-CLOSED] Uso: --manifest FILE --release-dir DIR');
    exit(1);
  }
  final file = File(manifestPath);
  if (!await file.exists()) {
    stderr.writeln('[FAIL-CLOSED] Elenco degli aggiornamenti non trovato.');
    exit(1);
  }

  final CatalogTrustStore trustStore;
  if (publicKeyHex != null && keyId != null) {
    final hex = publicKeyHex.trim();
    if (hex.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(hex)) {
      stderr.writeln('[FAIL-CLOSED] Chiave pubblica non valida.');
      exit(1);
    }
    trustStore = InMemoryCatalogTrustStore.fromKeys([
      CatalogPublicKey(
        keyId: keyId,
        algorithm: 'ed25519-v1',
        rawKeyBytes: Uint8List.fromList([
          for (var i = 0; i < hex.length; i += 2)
            int.parse(hex.substring(i, i + 2), radix: 16),
        ]),
      ),
    ]);
  } else {
    trustStore = BundledCatalogTrustStore();
  }

  try {
    final envelope = jsonDecode(await file.readAsString());
    final manifest =
        await UpdateManifestVerifier(trustStore: trustStore).verify(envelope);
    final bad = await checkPackagesAgainstFiles(manifest, releaseDir);
    if (bad.isNotEmpty) {
      stderr.writeln(
        '[FAIL-CLOSED] Pacchetti non conformi all\'elenco: ${bad.join(', ')}',
      );
      exit(1);
    }
    stdout.writeln(
      'Elenco aggiornamenti verificato: versione ${manifest.version} '
      '(${manifest.releaseKind.jsonValue}), chiave ${manifest.keyId}, '
      'pacchetti: ${manifest.packages.length}',
    );
  } on UpdateCheckException catch (e) {
    stderr.writeln('[FAIL-CLOSED] Elenco non valido: ${e.reason.name}');
    exit(1);
  } on FormatException {
    stderr.writeln('[FAIL-CLOSED] Elenco non è un JSON valido.');
    exit(1);
  }
}
