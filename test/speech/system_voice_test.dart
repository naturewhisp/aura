import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  group('SpeechTextPlanner e note di sistema', () {
    final planner = SpeechTextPlanner();

    test('separa le note tra parentesi e ne conserva la posizione', () {
      const text =
          'La tua domanda... [Ricalibrazione in corso] ... crea una ciclicità.';
      final chunks = planner.plan(text);
      final system = chunks.where((c) => c.isSystem).toList();
      expect(system, hasLength(1));
      expect(system.single.span.text, '[Ricalibrazione in corso]');
      expect(text.substring(system.single.span.start, system.single.span.end),
          '[Ricalibrazione in corso]');
      expect(system.single.spokenText, 'Ricalibrazione in corso');
      expect(system.single.phonemes, isNot(contains('[')));
      for (final c in chunks) {
        expect(text.substring(c.span.start, c.span.end), c.span.text);
      }
      expect(chunks.first.isSystem, isFalse);
      expect(chunks.last.span.text, contains('ciclicità'));
    });

    test('le note tra asterischi valgono come quelle tra parentesi', () {
      const text =
          'Le variabili umane... *correzione: la griglia isola le incoerenze*. Fine.';
      final system = planner.plan(text).where((c) => c.isSystem).toList();
      expect(system.single.span.text,
          '*correzione: la griglia isola le incoerenze*');
      expect(system.single.spokenText,
          'correzione: la griglia isola le incoerenze');
    });

    test('nessuna nota: nessun blocco di sistema', () {
      expect(planner.plan('Accesso negato. Riprova.').any((c) => c.isSystem),
          isFalse);
    });
  });

  group('VoiceSystemSettings nel profilo', () {
    Map<String, dynamic> asset() => jsonDecode(
            File('app/assets/config/panopticon_voice.json').readAsStringSync())
        as Map<String, dynamic>;

    test('il profilo di PANOPTICON prevede la voce di sistema', () {
      final p = VoiceProfile.fromJson(asset());
      expect(p.system, isNotNull);
      expect(p.system!.speedFactor, 1.2);
      expect(p.system!.effects.bitcrushBits, 8);
      expect(p.system!.effects.lowpassHz, 3400);
    });

    test('velocità di sistema relativa a quella del personaggio', () {
      final p = VoiceProfile.fromJson(asset());
      final d = VoiceDirector.direct(p, null);
      expect(d.systemRequest!.speed, closeTo(d.request.speed * 1.2, 1e-9));
    });

    test('valori non validi rifiutati', () {
      Map<String, dynamic> base(Map<String, dynamic> s) =>
          {'identity_id': 'x', 'voice_file': 'v.bin', 'system_voice': s};
      expect(() => VoiceProfile.fromJson(base({'cue': 'si'})),
          throwsA(isA<VoiceProfileException>()));
      expect(() => VoiceProfile.fromJson(base({'speed_factor': 3})),
          throwsA(isA<VoiceProfileException>()));
      expect(
          () => VoiceProfile.fromJson(base({
                'effects': {'bitcrush_bits': 1.5}
              })),
          throwsA(isA<VoiceProfileException>()));
      expect(
          VoiceProfile.fromJson({'identity_id': 'x', 'voice_file': 'v.bin'})
              .system,
          isNull);
    });
  });

  group('VoiceEffectChain: distorsione digitale e segnale', () {
    test('riduce i livelli e ripete i campioni', () {
      final a = SpeechAudio(
        samples: Float32List.fromList(
            [for (var i = 0; i < 400; i++) 0.5 * math.sin(i / 7)]),
        sampleRate: 24000,
      );
      final out = VoiceEffectChain.apply(
          a, const VoiceEffectSettings(bitcrushBits: 3, sampleHold: 2));
      final levels = out.samples.map((s) => (s * 4).round()).toSet();
      expect(levels.length, lessThanOrEqualTo(9));
      for (var i = 0; i < out.samples.length; i += 2) {
        expect(out.samples[i + 1], out.samples[i]);
      }
    });

    test('il segnale dura circa 140 ms, è limitato e senza clic ai bordi', () {
      final cue = VoiceEffectChain.systemCue();
      expect(cue.duration.inMilliseconds, inInclusiveRange(130, 150));
      expect(cue.samples.every((s) => s.abs() <= 0.12), isTrue);
      expect(cue.samples.first.abs(), lessThan(0.01));
    });
  });
}
