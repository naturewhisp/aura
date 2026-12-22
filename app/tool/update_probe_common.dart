// Parti comuni alle app di prova degli aggiornamenti (Android e Windows): tutto
// ciò che porta le richieste sul server del PC. Senza Flutter.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_core/aura_offline.dart';
import 'package:http/http.dart' as http;

/// Stesso percorso sul server della prova: il suo registro mostra così gli
/// indirizzi che l'app ha ricavato davvero.
Uri probeUri(Uri uri) =>
    Uri(scheme: 'http', host: '127.0.0.1', port: 8765, path: uri.path);

/// Si fida di una sola chiave, con il nome di quella di rilascio.
UpdateManifestVerifier probeVerifier(String publicKeyHex) {
  if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(publicKeyHex)) {
    throw StateError('PROBE_PUBLIC_KEY assente o non valida.');
  }
  return UpdateManifestVerifier(
    trustStore: InMemoryCatalogTrustStore.fromKeys([
      CatalogPublicKey(
        keyId: 'aura-catalog-release-2026-01',
        algorithm: 'ed25519-v1',
        rawKeyBytes: Uint8List.fromList([
          for (var i = 0; i < 64; i += 2)
            int.parse(publicKeyHex.substring(i, i + 2), radix: 16),
        ]),
      ),
    ]),
  );
}

/// Quello vero accetta solo https.
final class ProbeTransport implements UpdateHttpTransport {
  const ProbeTransport();

  @override
  Future<List<int>> get(Uri uri, {required int maxBytes}) async {
    final client = HttpClient();
    try {
      return await _read(client, probeUri(uri), maxBytes)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw const UpdateCheckException(UpdateCheckFailure.network);
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<int>> _read(
      HttpClient client, Uri uri, int maxBytes) async {
    final response = await (await client.getUrl(uri)).close();
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) break;
    }
    if (response.statusCode != 200 || bytes.length > maxBytes) {
      throw const HttpException('Risposta non valida');
    }
    return bytes.takeBytes();
  }

  @override
  Future<void> close() async {}
}

/// Client per [UpdatePackageStore]: cambia solo l'indirizzo e conserva percorso
/// e intestazioni (`Range`, `If-Range`). Il magazzino continua a vedere
/// indirizzi https e applica le sue regole. Le richieste sono senza corpo.
final class ProbeClient extends http.BaseClient {
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => _inner.send(
        http.Request(request.method, probeUri(request.url))
          ..headers.addAll(request.headers)
          ..followRedirects = request.followRedirects,
      );

  @override
  void close() => _inner.close();
}
