import 'dart:typed_data';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

void main() {
  test('toglie il silenzio iniziale con un margine e conserva il resto', () {
    // 300 ms di silenzio, 100 ms di suono, 600 ms di silenzio a 1 kHz.
    final audio = SpeechAudio(
        samples: Float32List(1000)..fillRange(300, 400, 0.5), sampleRate: 1000);
    final trimmed = VoiceEffectChain.trimLeadingSilence(audio);
    expect(trimmed.samples, hasLength(750));
    expect(trimmed.samples[49], 0);
    expect(trimmed.samples[50], 0.5);
  });

  test('un blocco muto o che parte subito resta intatto', () {
    final silent = SpeechAudio.silent();
    expect(VoiceEffectChain.trimLeadingSilence(silent), same(silent));
    final ready = SpeechAudio(
        samples: Float32List(100)..fillRange(0, 100, 0.5), sampleRate: 1000);
    expect(VoiceEffectChain.trimLeadingSilence(ready), same(ready));
  });
}
