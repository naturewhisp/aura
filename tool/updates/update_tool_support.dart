import 'dart:io';

import 'package:aura_core/aura_core.dart';

/// Rifiuto con un messaggio già adatto alla console.
final class UpdateToolFailure implements Exception {
  final String message;

  const UpdateToolFailure(this.message);

  @override
  String toString() => 'UpdateToolFailure';
}

/// Esegue [body]; ogni errore diventa una riga `[FAIL-CLOSED]` e codice 1.
///
/// Causa e stack non si stampano: possono contenere percorsi della macchina.
Future<void> runFailClosed(Future<void> Function() body) async {
  String failure;
  try {
    await body();
    return;
  } on UpdateToolFailure catch (e) {
    failure = e.message;
  } on UpdateCheckException catch (e) {
    failure = 'Elenco non valido: ${e.reason.name}';
  } on FileSystemException {
    failure = 'Lettura o scrittura di un file non riuscita.';
  } catch (_) {
    failure = 'Errore imprevisto.';
  }
  stderr.writeln('[FAIL-CLOSED] $failure');
  exitCode = 1;
}

/// Legge coppie `--opzione valore`; rifiuta ciò che non è in [allowed].
///
/// Un'opzione scritta male e ignorata farebbe firmare o verificare altro.
Map<String, String> parseToolOptions(List<String> args, Set<String> allowed) {
  final options = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    final name = args[i];
    if (!allowed.contains(name)) {
      throw UpdateToolFailure(
        'Opzione sconosciuta. Ammesse: ${allowed.join(', ')}',
      );
    }
    if (i + 1 >= args.length || args[i + 1].startsWith('--')) {
      throw UpdateToolFailure('Manca il valore di $name.');
    }
    options[name] = args[i + 1];
  }
  return options;
}

/// Rifiuta una cartella della versione assente.
Future<void> requireReleaseDir(String path) async {
  if (!await Directory(path).exists()) {
    throw const UpdateToolFailure('Cartella della versione non trovata.');
  }
}

/// Byte di una stringa esadecimale, oppure `null` se non è valida.
List<int>? hexToBytes(String hex) {
  if (hex.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(hex)) return null;
  return [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}
