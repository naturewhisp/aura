import 'dart:async';
import 'dart:io';

import 'release_feed.dart';
import 'update_manifest.dart';

/// Trasporto HTTP minimo per il controllo degli aggiornamenti: iniettabile
/// per poter provare il resto della logica senza rete.
abstract interface class UpdateHttpTransport {
  /// Scarica [uri] (solo `https`) e restituisce i byte. Oltre [maxBytes], con
  /// stato diverso da 200 o con qualsiasi errore lancia
  /// [UpdateCheckException] con motivo `network`.
  Future<List<int>> get(Uri uri, {required int maxBytes});

  Future<void> close();
}

/// Implementazione basata su `dart:io`.
final class IoUpdateHttpTransport implements UpdateHttpTransport {
  static const Duration _timeout = Duration(seconds: 15);
  static const int _maxRedirects = 5;

  final HttpClient _client;

  IoUpdateHttpTransport({HttpClient? client})
      : _client = client ?? HttpClient();

  @override
  Future<List<int>> get(Uri uri, {required int maxBytes}) async {
    try {
      return await _fetch(uri, maxBytes).timeout(_timeout);
    } on UpdateCheckException {
      rethrow;
    } catch (_) {
      throw const UpdateCheckException(UpdateCheckFailure.network);
    }
  }

  Future<List<int>> _fetch(Uri start, int maxBytes) async {
    var current = start;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (!isAllowedUpdateUri(current)) {
        throw const UpdateCheckException(UpdateCheckFailure.network);
      }
      final request = await _client.getUrl(current);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'AURA-updater');
      request.headers
          .set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final response = await request.close();
      final status = response.statusCode;
      if (status >= 300 && status < 400) {
        await response.drain<void>();
        final location = response.headers.value(HttpHeaders.locationHeader);
        final next = location == null ? null : Uri.tryParse(location);
        if (next == null) {
          throw const UpdateCheckException(UpdateCheckFailure.network);
        }
        // Il nuovo indirizzo deve restare https (controllato all'iterazione).
        current = current.resolveUri(next);
        continue;
      }
      if (status != 200) {
        await response.drain<void>();
        throw const UpdateCheckException(UpdateCheckFailure.network);
      }
      final length = response.contentLength;
      if (length > maxBytes) {
        await response.drain<void>();
        throw const UpdateCheckException(UpdateCheckFailure.network);
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > maxBytes) {
          throw const UpdateCheckException(UpdateCheckFailure.network);
        }
      }
      return bytes;
    }
    throw const UpdateCheckException(UpdateCheckFailure.network);
  }

  @override
  Future<void> close() async => _client.close(force: true);
}
