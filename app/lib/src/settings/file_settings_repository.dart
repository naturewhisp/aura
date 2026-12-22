import 'dart:convert';
import 'dart:io';
import 'app_settings.dart';
import 'settings_repository.dart';

/// Implementazione di [SettingsRepository] basata sul file system.
///
/// Il file viene scritto e letto come `<basePath>/settings.json`.
/// Il percorso base deve essere fornito tramite costruttore; il
/// repository non accede mai a [Platform] o variabili d'ambiente.
///
/// ## Policy errori
/// - [load] propaga [FileSystemException] e [FormatException].
/// - [save] propaga [FileSystemException].
/// Il notifier è responsabile di catturare tali eccezioni.
///
/// Android può chiudere l'app durante un salvataggio, per esempio mentre la
/// aggiorna: si scrive un file temporaneo e lo si rinomina, così
/// `settings.json` è sempre intero.
final class FileSettingsRepository implements SettingsRepository {
  /// Percorso della directory che contiene `settings.json`.
  final String basePath;

  /// Crea un'istanza di [FileSettingsRepository] con il percorso base fornito.
  FileSettingsRepository({required this.basePath});

  /// Fine dell'ultimo salvataggio in coda, riuscito o no; `null` se non ce ne sono.
  Future<void>? _queue;

  /// File `settings.json` nella directory [basePath].
  File get _settingsFile => File('$basePath/settings.json');

  @override
  Future<AppSettings?> load() async {
    final file = _settingsFile;
    if (!await file.exists()) {
      return null;
    }

    final content = await file.readAsString();
    final decoded = jsonDecode(content);

    if (decoded is! Map<String, dynamic>) {
      throw FormatException(
        'Il file settings.json deve contenere un oggetto JSON, '
        'trovato: ${decoded.runtimeType}',
      );
    }

    return AppSettings.fromJson(decoded);
  }

  /// I salvataggi si eseguono uno per volta, nell'ordine delle chiamate:
  /// sul disco resta l'ultimo, e uno fallito non ferma i successivi.
  @override
  Future<void> save(AppSettings settings) {
    final content = jsonEncode(settings.toJson());
    final previous = _queue;
    final saving = previous == null
        ? _write(content)
        : previous.then((_) => _write(content));
    late final Future<void> done;
    done = saving.then((_) {}, onError: (_) {}).whenComplete(() {
      if (identical(_queue, done)) _queue = null;
    });
    _queue = done;
    return saving;
  }

  Future<void> _write(String content) async {
    final dir = Directory(basePath);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }

    // Se resta da un'interruzione non lo legge nessuno e il prossimo salvataggio
    // lo riscrive.
    final temporary = File('${_settingsFile.path}.tmp');
    // `flush`: senza, il nuovo nome può arrivare sul disco prima dei dati.
    await temporary.writeAsString(content, flush: true);
    await _replaceWith(temporary);
  }

  /// Windows rifiuta di sostituire un file che un altro programma, di solito
  /// l'antivirus, sta leggendo: dura un attimo e si riprova.
  Future<void> _replaceWith(File temporary, {int retries = 3}) async {
    try {
      await temporary.rename(_settingsFile.path);
    } on PathAccessException {
      if (retries == 0) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await _replaceWith(temporary, retries: retries - 1);
    }
  }
}
