import 'package:aura_core/aura_offline.dart';
import 'package:test/test.dart';

void main() {
  KokoroOnnxSpeechEngine engine() => KokoroOnnxSpeechEngine(
        files: const KokoroEngineFiles(
          modelPath: 'assente/model.onnx',
          voicePath: 'assente/voce.bin',
          onnxRuntimeLibraryPath: 'libonnxruntime.so',
        ),
      );
  final missing = throwsA(isA<SpeechEngineException>()
      .having((e) => e.code, 'code', SpeechEngineFailureCode.assetMissing));

  test('liberare un motore mai avviato, o non avviabile, non lancia', () async {
    final e = engine();
    await e.unload();
    await expectLater(e.initialize(), missing);
    await e.unload();
    // Dopo un fallimento si può ritentare: non resta bloccato.
    await expectLater(e.initialize(), missing);
    await e.dispose();
    await e.unload();
  });
}
