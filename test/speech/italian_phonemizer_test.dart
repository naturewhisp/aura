import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  final phonemizer = ItalianPhonemizer();

  group('ItalianPhonemizer', () {
    test('riproduce le trascrizioni registrate dal prototipo dello spike', () {
      final fixture = jsonDecode(
        File('test/fixtures/speech_phonemes_it.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final cases = (fixture['cases'] as List).cast<List<dynamic>>();
      expect(cases, hasLength(greaterThan(1000)));
      final mismatches = <String>[];
      for (final c in cases) {
        final actual = phonemizer.transcribe(c[0] as String);
        if (actual != c[1])
          mismatches.add('${c[0]}\n  atteso ${c[1]}\n  ottenuto $actual');
      }
      expect(mismatches, isEmpty, reason: mismatches.take(5).join('\n'));
    });

    test('accento tonico da regole e da lessico', () {
      expect(phonemizer.transcribe('protezione'), 'proteʦiˈone');
      expect(phonemizer.transcribe('essere'), 'ˈɛSere');
      expect(phonemizer.transcribe('nucleo'), 'nˈukleo');
      expect(phonemizer.transcribe('fondendoci'), contains('ˈɛndoʧi'));
    });

    test('verbi con accento sulla terzultima in tutte le forme', () {
      const expected = {
        'valuto': 'vˈaluto',
        'valuti': 'vˈaluti',
        'valutano': 'vˈalutano',
        'calcolano': 'kˈalkolano',
        'considero': 'konsˈidero',
        'domina': 'dˈɔmina',
        'giudico': 'ʤˈudiko',
        'giudichi': 'ʤˈudiki',
        'separano': 'sˈɛparano',
        'interpreto': 'intˈɛrpreto',
        // Gli altri tempi non cambiano.
        'valutare': 'valutˈare',
        'valutato': 'valutˈato',
      };
      expected
          .forEach((w, p) => expect(phonemizer.transcribe(w), p, reason: w));
    });

    test('timbro delle vocali e sonorità della z', () {
      expect(phonemizer.transcribe('porta'), 'pˈɔrta');
      expect(phonemizer.transcribe('controllo'), 'kontrˈɔllo');
      expect(phonemizer.transcribe('analizzare'), 'analiʣːˈare');
      expect(phonemizer.transcribe('azione'), 'aʦiˈone');
      expect(phonemizer.transcribe('zona'), 'ʣˈɔna');
    });

    test('parole straniere e nomi del gioco dal lessico', () {
      expect(phonemizer.transcribe('Panopticon'), 'panˈɔptikon');
      expect(phonemizer.transcribe('PANOPTICON'), 'panˈɔptikon');
      expect(phonemizer.transcribe('escalation'), 'ˌɛskəlˈeɪʃən');
    });

    test('numerali scritti in lettere dalla normalizzazione', () {
      final expected = {
        'dodici': 'dˈodiʧi',
        'sedici': 'sˈediʧi',
        'venti': 'vˈenti',
        'sette': 'sˈɛtːe',
        'ventisette': 'ventisˈɛtːe',
        'trentasei': 'trentasˈɛj',
        'virgola': 'vˈirɡola',
        'ùno': 'ˈuno',
      };
      expected
          .forEach((w, p) => expect(phonemizer.transcribe(w), p, reason: w));
    });

    test('terze persone in -dono e iato dopo i prefissi (segnalati in gioco)',
        () {
      expect(phonemizer.transcribe('coincidono'), 'koinʧˈidono');
      expect(phonemizer.transcribe('decidono'), 'deʧˈidono');
      expect(phonemizer.transcribe('coinvolto'), 'koinvˈɔlto');
      expect(phonemizer.transcribe('reintegro').replaceAll('ˈ', ''),
          startsWith('rein'));
      expect(
          phonemizer.transcribe('dono'), 'dˈono'); // dóno, come in Wiktionary
      expect(phonemizer.transcribe('poi'), 'pˈɔj');
      expect(phonemizer.transcribe('coi'), 'kˈɔj');
      expect(phonemizer.transcribe('qualsiasi'), 'kwalsˈiazi');
      expect(phonemizer.transcribe('vigile'), 'vˈiʤile');
      expect(phonemizer.transcribe('incognita'), 'inkˈɔɲita');
      expect(phonemizer.transcribe('sottile'), 'sotːˈile');
      expect(phonemizer.transcribe('i file di configurazione'),
          startsWith('i fˈaɪl'));
      expect(phonemizer.transcribe('il file'), 'il fˈaɪl');
      expect(phonemizer.transcribe('le file serrate'), startsWith('le fˈile'));
      expect(phonemizer.transcribe('dinamico'), 'dinˈamiko');
      expect(phonemizer.transcribe('amico'), 'amˈiko');
      expect(phonemizer.transcribe('esterne'), 'estˈɛrne');
      expect(phonemizer.transcribe('alterano'), 'ˈalterano');
      expect(phonemizer.transcribe('singole'), 'sˈinɡole');
    });

    test('verbi in -ido, -ico e congiuntivi in -ino (segnalati in gioco)', () {
      const expected = {
        'decida': 'deʧˈida',
        'decido': 'deʧˈido',
        'uccida': 'uʧːˈida',
        'coincida': 'koinʧˈida',
        'contraddica': 'kontradːˈika',
        'affidino': 'afːˈidino',
        'restino': 'rˈɛstino',
        'propaghino': 'propˈaɡino',
        'indaghino': 'indˈaɡino',
        'segnino': 'sˈeɲino',
        'comincino': 'komˈinʧino',
        'investighino': 'invˈɛstiɡino',
        'analizzino': 'analˈiʣːino',
        'chiamino': 'kjˈamino',
        'comunichino': 'komˈunikino',
        'soffochino': 'sˈɔfːokino',
        'soffocano': 'sˈɔfːokano',
        'appoggiano': 'apːˈɔʤːano',
        'cominciano': 'komˈinʧano',
        'suonino': 'swˈɔnino',
        'stiano': 'stˈiano',
        'diano': 'dˈiano',
        'affermi': 'afːˈermi',
        'abbiano': 'ˈabːjano',
        'vengano': 'vˈɛnɡano',
        // Parole comuni con la stessa grafia di un verbo.
        'ancora': 'ankˈora',
        'capito': 'kapˈito',
        'capitano': 'kapitˈano',
        'rubino': 'rubˈino',
        'italiano': 'italjˈano',
        // Aggettivi, nomi e verbi simili restano sdruccioli o diminutivi.
        'rapida': 'rˈapida',
        'solida': 'sˈɔlida',
        'critica': 'krˈitika',
        'mattino': 'matːˈino',
        'tacchino': 'takːˈino',
        'cammino': 'kammˈino',
        'destino': 'destˈino',
      };
      expected.forEach((word, phonemes) =>
          expect(phonemizer.transcribe(word), phonemes, reason: word));
    });

    test('parole scritte uguali, lette secondo la parola vicina', () {
      const expected = {
        'il capitano': 'kapitˈano',
        'non capitano': 'kˈapitano',
        'non, capitano': 'kapitˈano',
        'un violino': 'vjolˈino',
        'che violino': 'vˈiolino',
        "l'ancora": 'ˈankora',
        'non ancora': 'ankˈora',
        'mi capita': 'kˈapita',
        "l'ho capita": 'kapˈita',
        'rispondi subito': 'sˈubito',
        'ha subito un attacco': 'subˈito',
        'ha subito questo attacco': 'subˈito',
        'ha subito risposto': 'sˈubito',
        'hai già subito un danno': 'subˈito',
        'non ha mai subito perdite': 'subˈito',
        'il danno subito': 'subˈito',
        'i danni subiti': 'subˈiti',
        'subito dopo': 'sˈubito',
        'un premio molto ambito': 'ambˈito',
        'il percorso seguito': 'seɡwˈito',
        'sono stato seguito': 'seɡwˈito',
        'in seguito': 'sˈɛɡwito',
        'ho seguito': 'seɡwˈito',
        'i tuoi desideri': 'dezidˈɛri',
        'se desideri': 'dezˈideri',
        'una decade': 'dˈɛkade',
        'il perdono': 'perdˈono',
        'non perdono': 'perdˈono',
        'si perdono': 'pˈɛrdono',
        'il tuo compito': 'kˈompito',
        'i compiti': 'kˈompiti',
        'in questo ambito': 'ˈambito',
      };
      expected.forEach((text, word) => expect(
          ' ${phonemizer.transcribe(text)} ', contains(word),
          reason: text));
    });

    test('parole atone e punteggiatura preservata', () {
      expect(phonemizer.transcribe('non'), 'non');
      expect(phonemizer.transcribe("Perché insisti?"), endsWith('?'));
      expect(phonemizer.transcribe("dell'operatore"), isNot(contains("'")));
      expect(phonemizer.transcribe(''), '');
    });

    test('accenti da Wiktionary per le parole fuori dal lessico proprio', () {
      expect(phonemizer.transcribe('crescita'), 'krˈeʃita');
      expect(phonemizer.transcribe('mantengo'), 'mantˈɛnɡo');
      expect(phonemizer.transcribe('esporre'), 'espˈorɾe');
      // Forme flesse derivate dal lemma «anomalo» (segnalato in gioco).
      expect(phonemizer.transcribe('anomala'), 'anˈɔmala');
      expect(phonemizer.transcribe('feedback'), 'fˈidbɛk');
      // Verbi in -ano che finiscono come «strano», «sano», «mano» (segnalato in gioco).
      expect(phonemizer.transcribe('mostrano'), 'mˈostrano');
      expect(phonemizer.transcribe('pensano'), 'pˈɛnsano');
      expect(phonemizer.transcribe('strano'), 'strˈano');
      // Segnalati in gioco: «c'è» letto «che», «sterìli».
      expect(phonemizer.transcribe("non c'è"), 'non ʧˈɛ');
      expect(phonemizer.transcribe("c'era"), 'ʧˈɛra');
      expect(phonemizer.transcribe('sterili'), 'stˈɛrili');
      // «griglia» a volte resa «grigia»: j dopo la gl davanti a vocale non i.
      expect(phonemizer.transcribe('griglia'), 'ɡrˈiʎja');
      expect(phonemizer.transcribe('figli'), 'fˈiʎi');
      const rulesOnly = ItalianPhonemizer.withStressOverrides({});
      expect(rulesOnly.transcribe('crescita'), 'kreʃˈita');
    });

    test('il lessico proprio prevale su quello di Wiktionary', () {
      // Wiktionary dà «vuote» con la o chiusa; il lessico proprio la tiene aperta.
      expect(phonemizer.transcribe('vuote'), 'vwˈɔte');
      const override =
          ItalianPhonemizer.withStressOverrides({'alterano': 'altèrano'});
      expect(override.transcribe('alterano'), 'ˈalterano');
    });
  });
}
