import 'dart:convert';

import '../storage/atomic_text_file.dart';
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
/// `settings.json` è sempre intero, anche se un salvataggio viene interrotto:
/// vedi [AtomicTextFile].
final class FileSettingsRepository implements SettingsRepository {
  /// Percorso della directory che contiene `settings.json`.
  final String basePath;

  final AtomicTextFile _file;

  /// Crea un'istanza di [FileSettingsRepository] con il percorso base fornito.
  FileSettingsRepository({required this.basePath})
      : _file = AtomicTextFile('$basePath/settings.json');

  @override
  Future<AppSettings?> load() async {
    final content = await _file.read();
    if (content == null) {
      return null;
    }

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
  Future<void> save(AppSettings settings) =>
      _file.write(jsonEncode(settings.toJson()));
}
