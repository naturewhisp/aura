import 'package:meta/meta.dart';

import 'italian_phonemizer.dart';
import 'speech_segmenter.dart';
import 'speech_text_normalizer.dart';

/// Blocco di una battuta pronto per la sintesi.
@immutable
class SpeechChunk {
  const SpeechChunk({
    required this.span,
    required this.spokenText,
    required this.phonemes,
    this.isSystem = false,
  });

  /// Porzione del testo mostrato a schermo a cui il blocco corrisponde.
  final SpeechSpan span;

  /// Testo normalizzato effettivamente pronunciato (numeri in lettere, sigle lette).
  final String spokenText;

  /// Trascrizione fonetica di [spokenText].
  final String phonemes;

  /// Vero per una nota di sistema tra parentesi quadre (es. «[Ricalibrazione in
  /// corso]»), da pronunciare con la voce di sistema anziché quella del personaggio.
  final bool isSystem;
}

/// Trasforma il testo di una battuta in blocchi da pronunciare.
///
/// Divide il testo mostrato a schermo, normalizza ogni blocco e ne calcola la
/// fonetica. Non dipende da alcun motore di sintesi.
@immutable
class SpeechTextPlanner {
  SpeechTextPlanner({
    this.segmenter = const SpeechSegmenter(),
    this.normalizer = const SpeechTextNormalizer(),
    ItalianPhonemizer? phonemizer,
  }) : phonemizer = phonemizer ?? ItalianPhonemizer();

  final SpeechSegmenter segmenter;
  final SpeechTextNormalizer normalizer;
  final ItalianPhonemizer phonemizer;

  /// Restituisce i blocchi di [displayText] nell'ordine di lettura.
  ///
  /// [displayText] è il testo mostrato a schermo, già privo dei tag dell'agent-loop
  /// (es. `<dialogo>`): un tag incollato alla punteggiatura impedisce di riconoscere
  /// la fine della frase. Eventuali tag residui non vengono comunque pronunciati.
  ///
  /// I blocchi che dopo la normalizzazione restano senza fonemi vengono scartati.
  /// Le note tra parentesi quadre diventano blocchi a sé con [SpeechChunk.isSystem]:
  /// la posizione comprende le parentesi, il testo pronunciato no.
  List<SpeechChunk> plan(String displayText) {
    final out = <SpeechChunk>[];
    var from = 0;
    for (final m in [..._systemNote.allMatches(displayText), null]) {
      final to = m?.start ?? displayText.length;
      if (to > from) _planPlain(displayText, from, to, out);
      if (m != null) {
        final spoken = normalizer
            .normalize(m.group(1) ?? m.group(2)!)
            .replaceAll('\n', ' ');
        final phonemes = phonemizer.transcribe(spoken);
        if (phonemes.trim().isNotEmpty) {
          out.add(SpeechChunk(
            span: SpeechSpan(m.start, m.end, m.group(0)!),
            spokenText: spoken,
            phonemes: phonemes,
            isSystem: true,
          ));
        }
        from = m.end;
      }
    }
    return out;
  }

  /// Note di sistema tra parentesi quadre o tra asterischi (Gemma usa entrambe).
  static final _systemNote =
      RegExp(r'\[([^\[\]\n]{1,120})\]|\*([^*\n]{1,120})\*');

  void _planPlain(String text, int start, int end, List<SpeechChunk> out) {
    final part = text.substring(start, end);
    for (final span in segmenter.split(part)) {
      final spoken = normalizer.normalize(span.text).replaceAll('\n', ' ');
      final phonemes = phonemizer.transcribe(spoken);
      if (phonemes.trim().isEmpty) continue;
      out.add(SpeechChunk(
        span: SpeechSpan(start + span.start, start + span.end, span.text),
        spokenText: spoken,
        phonemes: phonemes,
      ));
    }
  }
}
