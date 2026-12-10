// Genera lib/src/speech/italian_stress_wiktionary.dart dall'estratto Wiktionary.
//
// Ingresso: TSV «parola<TAB>ipa1|ipa2» ricavato da kaikki.org (Wiktionary,
// CC-BY-SA). Per ogni parola confronta l'accento (posizione e timbro di e/o)
// prodotto dalle regole con quello di Wiktionary; dove differiscono cerca la
// grafia accentata che lo riproduce e la registra. Le parole già corrette
// dalle regole non vengono salvate, così il file resta piccolo.
//
// Uso: dart run tool/speech/generate_stress_lexicon.dart .local/speech/wikipron/kaikki_it_ipa.tsv
import 'dart:io';

import 'package:aura_core/aura_core.dart';

const _vowels = 'aeɛioɔu';
const _accents = {
  'a': ['à'],
  'e': ['è', 'é'],
  'i': ['ì'],
  'o': ['ò', 'ó'],
  'u': ['ù'],
};
final _word = RegExp(r'^[a-zàèéìòóù]+$');

/// Profilo d'accento: vocali in ordine e indice di quella tonica.
class _Profile {
  _Profile(this.vowels, this.stress);
  final List<String> vowels;
  final int stress;
}

var _adjacent = <bool>[];

_Profile? _profile(String ipa) {
  final s = ipa
      .replaceAll(RegExp(r'[/\[\]ː.‿ˌ ]'), '')
      .replaceAll(RegExp('[iu]̯'), 'j');
  final vowels = <String>[];
  _adjacent = <bool>[];
  int? stress;
  var pending = false;
  final cs = s.split('');
  for (var q = 0; q < cs.length; q++) {
    final c = cs[q];
    if (c == 'ˈ') {
      pending = true;
    } else if (_vowels.contains(c)) {
      if (pending) {
        stress = vowels.length;
        pending = false;
      }
      vowels.add(c);
      _adjacent.add(q + 1 < cs.length &&
          (_vowels.contains(cs[q + 1]) ||
              (cs[q + 1] == 'ˈ' &&
                  q + 2 < cs.length &&
                  _vowels.contains(cs[q + 2]))));
    }
  }
  if (stress == null) return null;
  // Le «i»/«u» atone seguite da vocale contano come semivocali su entrambi i
  // lati, così iato (Wiktionary) e dittongo (regole) restano allineati.
  final kept = <String>[];
  var t = stress;
  for (var k = 0; k < vowels.length; k++) {
    final glide = k != stress &&
        'iu'.contains(vowels[k]) &&
        k + 1 < vowels.length &&
        _adjacent[k];
    if (glide) {
      if (k < stress) t--;
    } else {
      kept.add(vowels[k]);
    }
  }
  return _Profile(kept, t);
}

bool _sameVowel(String a, String b) => a == b;

/// Vero se il profilo prodotto rispetta quello atteso (timbro solo per e/o).
bool _matches(_Profile got, _Profile want, {required bool checkQuality}) {
  if (got.vowels.length != want.vowels.length) return false;
  if (got.stress != want.stress) return false;
  if (!checkQuality) return true;
  return _sameVowel(got.vowels[got.stress], want.vowels[want.stress]);
}

/// Wiktionary riporta la pronuncia quasi solo per il lemma: da «anomalo»
/// (maschile singolare) si derivano «anomala», «anomali», «anomale», e da
/// «sterile» il plurale «sterili», con lo stesso accento. Le forme già presenti
/// nel file non vengono toccate.
List<String> _withInflections(List<String> lines) {
  final known = {for (final l in lines) l.split('\t').first};
  final extra = <String>[];
  for (final l in lines) {
    final tab = l.indexOf('\t');
    if (tab < 0) continue;
    final w = l.substring(0, tab);
    final ipa = l.substring(tab + 1);
    if (w.length < 4 || ipa.contains('|')) continue;
    final last = w[w.length - 1];
    final forms = switch (last) {
      'o' => const ['a', 'i', 'e'],
      'e' => const ['i'],
      _ => const <String>[],
    };
    if (forms.isEmpty) continue;
    final end = RegExp('$last(/)?\$');
    if (!end.hasMatch(ipa)) continue;
    final stem = w.substring(0, w.length - 1);
    // «-co», «-go», «-io»: i plurali cambiano grafia o sillabe; si lasciano stare.
    if (RegExp(r'[cgi]$').hasMatch(stem)) continue;
    for (final x in forms) {
      if (known.contains(stem + x)) continue;
      final form = ipa.replaceFirstMapped(end, (m) => '$x${m[1] ?? ''}');
      extra.add('$stem$x\t$form');
    }
  }
  return [...lines, ...extra];
}

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('Uso: generate_stress_lexicon.dart <kaikki_it_ipa.tsv>');
    exit(1);
  }
  const base = ItalianPhonemizer.withStressOverrides({});
  final out = <String, String>{};
  var checked = 0, agreed = 0, fixed = 0, unresolved = 0;
  for (final line in _withInflections(File(args[0]).readAsLinesSync())) {
    final tab = line.indexOf('\t');
    if (tab < 0) continue;
    final w = line.substring(0, tab);
    if (!_word.hasMatch(w) || w.length < 3) continue;
    final profiles = line
        .substring(tab + 1)
        .split('|')
        .map(_profile)
        .whereType<_Profile>()
        .toList();
    if (profiles.isEmpty) continue;
    final want = profiles.first;
    if (want.vowels.length < 2) continue;
    // Varianti discordi sull'accento: parola ambigua, si lascia alle regole.
    if (profiles.any((p) =>
        p.stress != want.stress || p.vowels.length != want.vowels.length)) {
      continue;
    }
    final tonic = want.vowels[want.stress];
    final checkQuality = 'eɛoɔ'.contains(tonic) &&
        profiles.every((p) => p.vowels[p.stress] == tonic);
    final got = _profile(base.transcribe(w));
    if (got == null || got.vowels.length != want.vowels.length) continue;
    checked++;
    if (_matches(got, want, checkQuality: checkQuality)) {
      agreed++;
      continue;
    }
    String? found;
    for (var i = 0; i < w.length && found == null; i++) {
      for (final a in _accents[w[i]] ?? const <String>[]) {
        final cand = w.replaceRange(i, i + 1, a);
        final p = _profile(
            ItalianPhonemizer.withStressOverrides({w: cand}).transcribe(w));
        if (p != null && _matches(p, want, checkQuality: checkQuality)) {
          found = cand;
          break;
        }
      }
    }
    if (found == null) {
      unresolved++;
    } else {
      out[w] = found;
      fixed++;
    }
  }
  final keys = out.keys.toList()..sort();
  final b = StringBuffer()
    ..writeln('// File generato da tool/speech/generate_stress_lexicon.dart:')
    ..writeln(
        '// non modificare a mano (le correzioni vanno in _stressLexicon).')
    ..writeln('// Accenti ricavati da Wiktionary (https://www.wiktionary.org),')
    ..writeln(
        '// estratto kaikki.org. A differenza del resto del codice, questo file')
    ..writeln('// e i suoi adattamenti sono sotto CC BY-SA 4.0.')
    ..writeln()
    ..writeln("part of 'italian_phonemizer.dart';")
    ..writeln()
    ..writeln('const Map<String, String> _wiktionaryStress = {');
  for (final k in keys) {
    b.writeln("  '$k': '${out[k]}',");
  }
  b.writeln('};');
  File('lib/src/speech/italian_stress_wiktionary.dart')
      .writeAsStringSync(b.toString());
  stdout.writeln('controllate $checked, concordi $agreed, '
      'corrette $fixed, irrisolte $unresolved');
}
