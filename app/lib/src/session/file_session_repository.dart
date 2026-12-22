import 'dart:convert';

import '../storage/atomic_text_file.dart';
import 'active_session.dart';
import 'session_repository.dart';

/// Implementazione su file-system di [SessionRepository].
///
/// Salva la sessione attiva nel file `active_session.json` all'interno
/// della cartella specificata dal costruttore [basePath]. Un salvataggio
/// interrotto o fallito lascia intatta la partita di prima: vedi
/// [AtomicTextFile].
///
/// Non accede direttamente a Platform o variabili di ambiente globally scoped.
final class FileSessionRepository implements SessionRepository {
  /// Percorso della directory base che contiene il file della sessione attiva.
  final String basePath;

  final AtomicTextFile _file;

  /// Crea un'istanza di [FileSessionRepository] con il percorso base fornito.
  FileSessionRepository({required this.basePath})
      : _file = AtomicTextFile('$basePath/active_session.json');

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<ActiveSession?> load() async {
    final content = await _file.read();
    if (content == null) {
      return null;
    }

    final decoded = jsonDecode(content);

    if (decoded is! Map<String, dynamic>) {
      throw FormatException(
        "Il contenuto del file active_session.json deve essere un oggetto JSON, trovato: ${decoded.runtimeType}",
      );
    }

    return ActiveSession.fromJson(decoded);
  }

  @override
  Future<void> save(ActiveSession session) =>
      _file.write(jsonEncode(session.toJson()));

  @override
  Future<void> delete() => _file.delete();
}
