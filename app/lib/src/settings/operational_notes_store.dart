import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

/// Preferenza «Assistenza canale» e note già viste, legate al profilo del
/// giocatore e non al salvataggio della partita (TGDD §7.9.5).
final class OperationalNotesPrefs {
  const OperationalNotesPrefs({this.enabled = true, this.seen = const {}});

  /// Assistenza canale attiva; in Difficile non ha effetto.
  final bool enabled;

  /// Note già mostrate: non compaiono più in partita, restano nel Manuale.
  final Set<OperationalNoteId> seen;

  OperationalNotesPrefs copyWith(
          {bool? enabled, Set<OperationalNoteId>? seen}) =>
      OperationalNotesPrefs(
          enabled: enabled ?? this.enabled, seen: seen ?? this.seen);

  factory OperationalNotesPrefs.fromJson(Map<String, dynamic> json) {
    final rawEnabled = json['enabled'];
    final rawSeen = json['seen'];
    return OperationalNotesPrefs(
      // Formato precedente: `mode` = auto | on | off.
      enabled: rawEnabled is bool ? rawEnabled : json['mode'] != 'off',
      seen: {
        if (rawSeen is List)
          for (final c in rawSeen)
            if (c is String && OperationalNoteId.fromCode(c) != null)
              OperationalNoteId.fromCode(c)!,
      },
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'seen': [for (final id in seen) id.code]..sort(),
      };
}

/// Archivio su file `operational_notes.json` nella cartella dati dell'app.
class OperationalNotesStore {
  OperationalNotesStore({required String basePath})
      : _file =
            File('$basePath${Platform.pathSeparator}operational_notes.json');

  final File _file;

  /// Restituisce le preferenze salvate; un file assente o illeggibile vale
  /// come «nessuna nota vista».
  Future<OperationalNotesPrefs> load() async {
    try {
      if (!await _file.exists()) return const OperationalNotesPrefs();
      final json = jsonDecode(await _file.readAsString());
      return json is Map<String, dynamic>
          ? OperationalNotesPrefs.fromJson(json)
          : const OperationalNotesPrefs();
    } on FormatException {
      return const OperationalNotesPrefs();
    } on FileSystemException {
      return const OperationalNotesPrefs();
    }
  }

  /// Scrittura sincrona: il file è di poche decine di byte e così nessuna
  /// operazione resta in sospeso quando la sessione o l'app si chiude.
  Future<void> save(OperationalNotesPrefs prefs) async {
    _file.parent.createSync(recursive: true);
    final tmp = File('${_file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(prefs.toJson()), flush: true);
    tmp.renameSync(_file.path);
  }
}
