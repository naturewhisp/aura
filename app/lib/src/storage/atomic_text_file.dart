import 'dart:io';

/// File di testo che sul disco è sempre intero.
///
/// L'app può essere chiusa durante una scrittura, per esempio da Android mentre
/// la aggiorna, e lo spazio può finire a metà: si scrive un file temporaneo
/// nella stessa cartella e lo si rinomina, così fino all'ultimo resta il
/// contenuto di prima.
///
/// Scritture ed eliminazioni si eseguono una per volta, nell'ordine delle
/// chiamate, e una fallita non ferma le successive. L'ordine vale per le
/// chiamate fatte sulla stessa istanza.
final class AtomicTextFile {
  /// Percorso del file.
  final String path;

  /// Crea l'accesso al file in [path], che può non esistere ancora.
  AtomicTextFile(this.path);

  /// Fine dell'ultima operazione in coda, riuscita o no; `null` se non ce ne sono.
  Future<void>? _queue;

  File get _file => File(path);

  /// Se resta da un'interruzione non lo legge nessuno: la prossima scrittura
  /// lo sostituisce.
  File get _temporary => File('$path.tmp');

  /// Restituisce `true` se il file esiste.
  Future<bool> exists() => _file.exists();

  /// Legge il contenuto; `null` se il file non esiste.
  Future<String?> read() async {
    final file = _file;
    return await file.exists() ? file.readAsString() : null;
  }

  /// Sostituisce il contenuto, creando la cartella se manca.
  ///
  /// Propaga [FileSystemException]: in quel caso resta il contenuto di prima.
  Future<void> write(String content) => _enqueue(() async {
        await _file.parent.create(recursive: true);
        final temporary = _temporary;
        // `flush`: senza, il nuovo nome può arrivare sul disco prima dei dati.
        await temporary.writeAsString(content, flush: true);
        await _retryWhileInUse(() => temporary.rename(path));
      });

  /// Elimina il file e i resti di una scrittura interrotta, se ci sono.
  Future<void> delete() => _enqueue(() async {
        for (final file in [_file, _temporary]) {
          if (await file.exists()) await _retryWhileInUse(file.delete);
        }
      });

  Future<void> _enqueue(Future<void> Function() operation) {
    final previous = _queue;
    final running =
        previous == null ? operation() : previous.then((_) => operation());
    late final Future<void> done;
    done = running.then((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_queue, done)) _queue = null;
    });
    _queue = done;
    return running;
  }

  /// Windows rifiuta di sostituire o eliminare un file che un altro programma,
  /// di solito l'antivirus, sta leggendo: dura un attimo e si riprova.
  static Future<void> _retryWhileInUse(Future<void> Function() operation,
      {int retries = 3}) async {
    try {
      await operation();
    } on PathAccessException {
      if (retries == 0) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await _retryWhileInUse(operation, retries: retries - 1);
    }
  }
}
