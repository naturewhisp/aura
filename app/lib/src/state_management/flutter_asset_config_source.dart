import 'package:flutter/services.dart';
import 'package:aura_core/aura_core.dart';

/// File di configurazione del gioco, con il percorso che [GameConfigLoader]
/// usa come chiave (relativo alla radice del repository).
const List<String> kAppGameConfigPaths = [
  'app/assets/config/panopticon_identity.json',
  'app/assets/config/panopticon_trait_matrix.json',
  'app/assets/config/panopticon_hidden_tags.json',
  'app/assets/config/containment_grid_override.objective.json',
  'app/assets/config/dormant_objectives.json',
];

/// Imposta gli asset di Flutter come sorgente e precarica le configurazioni.
///
/// I file sono precaricati con le stesse chiavi che il loader cerca: senza
/// questo allineamento ogni lettura ricadrebbe sulla copia incorporata nel
/// codice e le modifiche agli asset non arriverebbero nel gioco.
Future<void> preloadAppGameConfigs() async {
  GameConfigLoader.setSource(const FlutterAssetConfigSource());
  for (final path in kAppGameConfigPaths) {
    await GameConfigLoader.preloadConfig(path);
  }
}

/// Implementazione di [ConfigSource] specifica per l'applicazione Flutter.
/// Carica i file JSON in modo asincrono dagli asset dell'applicazione tramite [rootBundle].
///
/// Il loader usa percorsi relativi alla radice del repository
/// (`app/assets/config/...`), mentre le chiavi del bundle sono relative alla
/// cartella `app/` (`assets/config/...`): il prefisso viene rimosso qui.
class FlutterAssetConfigSource implements ConfigSource {
  const FlutterAssetConfigSource();

  static const String _repositoryPrefix = 'app/';

  /// Converte il percorso del loader nella chiave dell'asset Flutter.
  static String assetKeyFor(String path) => path.startsWith(_repositoryPrefix)
      ? path.substring(_repositoryPrefix.length)
      : path;

  @override
  Future<String?> loadString(String path) async {
    try {
      return await rootBundle.loadString(assetKeyFor(path));
    } catch (_) {
      // Ritorna null in caso l'asset non esista o ci sia un errore
      return null;
    }
  }

  @override
  String? loadStringSync(String path) {
    throw UnsupportedError(
        'Il caricamento sincrono non è supportato da FlutterAssetConfigSource. '
        'Precarica i file all\'avvio utilizzando GameConfigLoader.preloadConfig(path).');
  }
}
