// Confronta la pronuncia delle battute registrate nei replay con e senza il
// lessico degli accenti di Wiktionary, e stampa le parole che cambiano.
//
// Uso: dart run tool/speech/compare_stress_lexicon.dart <cartella replay>
import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';

final _word = RegExp('[a-zàèéìòóù]+');

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('Uso: compare_stress_lexicon.dart <cartella replay>');
    exit(1);
  }
  const before = ItalianPhonemizer.withStressOverrides({});
  final after = ItalianPhonemizer();
  final counts = <String, int>{};
  var words = 0;
  for (final f in Directory(args[0]).listSync().whereType<File>()) {
    if (!f.path.endsWith('.json')) continue;
    final Object? data;
    try {
      data = jsonDecode(f.readAsStringSync());
    } on FormatException {
      continue;
    }
    for (final line in _responses(data)) {
      for (final m in _word.allMatches(line.toLowerCase())) {
        final w = m.group(0)!;
        words++;
        if (before.transcribe(w) != after.transcribe(w)) {
          counts.update(w, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }
  }
  final changed = counts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  for (final e in changed) {
    stdout.writeln('${e.value}\t${e.key}\t'
        '${before.transcribe(e.key)} -> ${after.transcribe(e.key)}');
  }
  final occ = counts.values.fold<int>(0, (a, b) => a + b);
  stdout.writeln('parole lette $words, occorrenze cambiate $occ, '
      'parole distinte cambiate ${changed.length}');
}

Iterable<String> _responses(Object? node) sync* {
  if (node is Map) {
    for (final e in node.entries) {
      if (e.key == 'actor_response' && e.value is String) {
        yield e.value as String;
      } else {
        yield* _responses(e.value);
      }
    }
  } else if (node is List) {
    for (final v in node) {
      yield* _responses(v);
    }
  }
}
