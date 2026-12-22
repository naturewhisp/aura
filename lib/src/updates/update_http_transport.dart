import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'release_feed.dart';
import 'update_manifest.dart';

/// Trasporto HTTP minimo per il controllo degli aggiornamenti: iniettabile
/// per poter provare il resto della logica senza rete.
abstract interface class UpdateHttpTransport {
  /// Scarica [uri] (solo `https`) e restituisce i byte. Oltre [maxBytes], con
  /// stato diverso da 200 o con qualsiasi errore lancia
  /// [UpdateCheckException] con motivo `network` e interrompe la connessione.
  Future<List<int>> get(Uri uri, {required int maxBytes});

  Future<void> close();
}

/// Implementazione basata su `dart:io`.
final class IoUpdateHttpTransport implements UpdateHttpTransport {
  static const int _maxRedirects = 5;

  final HttpClient _client;
  final Duration _timeout;

  IoUpdateHttpTransport({
    HttpClient? client,
    Duration timeout = const Duration(seconds: 15),
  })  : _client = client ?? HttpClient(),
        _timeout = timeout;

  @override
  Future<List<int>> get(Uri uri, {required int maxBytes}) async {
    final exchange = _Exchange(_client);
    try {
      return await _fetch(exchange, uri, maxBytes).timeout(_timeout);
    } on UpdateCheckException {
      rethrow;
    } catch (_) {
      throw const UpdateCheckException(UpdateCheckFailure.network);
    } finally {
      // `timeout` abbandona solo il Future: la connessione va chiusa a parte.
      exchange.interrupt();
    }
  }

  Future<List<int>> _fetch(_Exchange exchange, Uri start, int maxBytes) async {
    var current = start;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (!isAllowedUpdateUri(current)) {
        throw const UpdateCheckException(UpdateCheckFailure.network);
      }
      final response = await exchange.open(current);
      final status = response.statusCode;
      if (status >= 300 && status < 400) {
        await exchange.read(response, maxBytes);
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
        throw const UpdateCheckException(UpdateCheckFailure.network);
      }
      return exchange.read(response, maxBytes);
    }
    throw const UpdateCheckException(UpdateCheckFailure.network);
  }

  @override
  Future<void> close() async => _client.close(force: true);
}

/// Una richiesta con i suoi rinvii, interrompibile in qualunque momento.
final class _Exchange {
  final HttpClient _client;
  HttpClientRequest? _request;
  HttpClientResponse? _response;
  StreamSubscription<List<int>>? _body;
  bool _interrupted = false;

  _Exchange(this._client);

  Future<HttpClientResponse> open(Uri uri) async {
    final request = await _client.getUrl(uri);
    if (_interrupted) {
      // Connessione riuscita quando nessuno la aspettava più.
      request.abort();
      throw const UpdateCheckException(UpdateCheckFailure.network);
    }
    _request = request;
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'AURA-updater');
    request.headers
        .set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final response = await request.close();
    _response = response;
    _body = null;
    return response;
  }

  /// Legge il corpo di [response]; oltre [maxBytes] si ferma con un errore.
  Future<List<int>> read(HttpClientResponse response, int maxBytes) {
    final done = Completer<List<int>>();
    final bytes = BytesBuilder(copy: false);
    void fail() {
      if (done.isCompleted) return;
      done.completeError(
        const UpdateCheckException(UpdateCheckFailure.network),
      );
    }

    if (response.contentLength > maxBytes) {
      fail();
      return done.future;
    }
    _body = response.listen(
      (chunk) {
        bytes.add(chunk);
        if (bytes.length > maxBytes) fail();
      },
      onError: (Object _) => fail(),
      onDone: () {
        if (!done.isCompleted) done.complete(bytes.takeBytes());
      },
      cancelOnError: true,
    );
    return done.future;
  }

  /// Chiude la connessione se la risposta non è stata letta fino in fondo;
  /// dopo una lettura completa non ha effetto.
  void interrupt() {
    _interrupted = true;
    // Senza risposta `abort` chiude la connessione; dopo non fa nulla, e a
    // chiuderla è l'annullamento della lettura.
    _request?.abort();
    final body = _body ?? _response?.listen(null);
    if (body != null) unawaited(body.cancel());
  }
}
