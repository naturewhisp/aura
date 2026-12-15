import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:aura_core/aura_offline.dart';
import 'package:flutter/foundation.dart';

import '../audio/audio_manager.dart';

/// Riproduzione dei blocchi di voce, separata per poterla sostituire nei test.
abstract interface class VoicePlaybackBackend {
  /// Riproduce [wav] e completa quando l'audio è finito o è stato fermato.
  Future<void> play(Uint8List wav);

  /// Ferma la riproduzione in corso, se c'è.
  Future<void> stop();

  Future<void> dispose();
}

/// Riproduzione tramite `audioplayers`, con un file WAV temporaneo per blocco.
final class AudioplayersVoiceBackend implements VoicePlaybackBackend {
  AudioplayersVoiceBackend({Directory? tempDir})
      : _dir = tempDir ??
            Directory(
                '${Directory.systemTemp.path}${Platform.pathSeparator}aura_voice');

  final Directory _dir;
  final AudioPlayer _player = AudioPlayer(playerId: 'aura-voice');
  Completer<void>? _playing;
  StreamSubscription<void>? _done;
  int _next = 0;

  @override
  Future<void> play(Uint8List wav) async {
    await stop();
    if (!_dir.existsSync()) _dir.createSync(recursive: true);
    final file =
        File('${_dir.path}${Platform.pathSeparator}voce_${_next++ % 4}.wav');
    await file.writeAsBytes(wav, flush: true);
    final playing = Completer<void>();
    _playing = playing;
    _done = _player.onPlayerComplete.listen((_) {
      if (!playing.isCompleted) playing.complete();
    });
    // Il player della voce nasce prima che AudioManager imposti la regola comune.
    if (Platform.isAndroid && _next == 1) {
      await _player.setAudioContext(androidAudioContext);
    }
    await _player.play(DeviceFileSource(file.path));
    await playing.future;
    await _done?.cancel();
    _done = null;
  }

  @override
  Future<void> stop() async {
    final playing = _playing;
    _playing = null;
    if (playing != null && !playing.isCompleted) {
      await _player.stop();
      playing.complete();
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _done?.cancel();
    await _player.dispose();
  }
}

/// Stato della voce, per le impostazioni e la diagnostica.
enum VoiceStatus {
  /// I file del motore non sono presenti o il motore non si è avviato.
  unavailable,

  /// Pronta, in silenzio.
  idle,

  /// Sta parlando.
  speaking,
}

/// File del motore vocale cercati accanto all'eseguibile o in una cartella di sviluppo.
@immutable
class VoiceAssetLocation {
  const VoiceAssetLocation(this.directory);

  /// Cartella `speech/` accanto all'eseguibile, oppure `AURA_SPEECH_DIR` se impostata.
  factory VoiceAssetLocation.resolve(
      {Map<String, String>? environment, String? executablePath}) {
    final env = environment ?? Platform.environment;
    final override = env['AURA_SPEECH_DIR'];
    if (override != null && override.trim().isNotEmpty) {
      return VoiceAssetLocation(override.trim());
    }
    final exe = File(executablePath ?? Platform.resolvedExecutable);
    return VoiceAssetLocation(
        '${exe.parent.path}${Platform.pathSeparator}speech');
  }

  final String directory;

  String _join(String name) => '$directory${Platform.pathSeparator}$name';

  KokoroEngineFiles filesFor(VoiceProfile profile) => KokoroEngineFiles(
        modelPath: _join('model.onnx'),
        voicePath: _join('voices${Platform.pathSeparator}${profile.voiceFile}'),
        onnxRuntimeLibraryPath:
            _join(Platform.isWindows ? 'onnxruntime.dll' : 'libonnxruntime.so'),
      );

  /// Vero se tutti i file necessari a [profile] esistono.
  bool isComplete(VoiceProfile profile) {
    final f = filesFor(profile);
    return [f.modelPath, f.voicePath, f.onnxRuntimeLibraryPath]
        .every((p) => File(p).existsSync());
  }
}

/// Avanzamento della battuta pronunciata, per sincronizzare il testo a schermo.
@immutable
class VoiceReveal {
  const VoiceReveal(
      {required this.line, required this.revealed, required this.done});

  /// Testo della battuta passato a [VoiceService.speak].
  final String line;

  /// Caratteri di [line] già pronunciati (o in corso di pronuncia).
  final int revealed;

  /// Vero quando la battuta è finita, interrotta o fallita: il testo va mostrato tutto.
  final bool done;
}

/// Fa parlare l'IA: pianifica, sintetizza, applica gli effetti e riproduce le battute.
///
/// Ogni nuova battuta interrompe la precedente. La sintesi del blocco successivo
/// procede mentre il precedente suona. Qualsiasi errore della voce la rende muta
/// senza toccare il resto del gioco.
class VoiceService {
  VoiceService({
    required SpeechEngine engine,
    required VoicePlaybackBackend playback,
    required VoiceProfile profile,
    required bool Function() isAllowed,
    required Future<void> Function(bool ducked) setDucked,
    bool assetsAvailable = true,
    this.loadsAhead = false,
    SpeechTextPlanner? planner,
  })  : _engine = engine,
        _playback = playback,
        _profile = profile,
        _isAllowed = isAllowed,
        _setDucked = setDucked,
        _planner = planner ?? SpeechTextPlanner(),
        status = ValueNotifier(
            assetsAvailable ? VoiceStatus.idle : VoiceStatus.unavailable);

  final SpeechEngine _engine;
  final VoicePlaybackBackend _playback;
  final VoiceProfile _profile;
  final bool Function() _isAllowed;
  final Future<void> Function(bool ducked) _setDucked;
  final SpeechTextPlanner _planner;

  /// Vero dove il caricamento del modello si sente: [prepare] lo anticipa.
  final bool loadsAhead;

  /// Stato corrente della voce.
  final ValueNotifier<VoiceStatus> status;

  /// Avanzamento della battuta in corso; null finché la voce non ha mai parlato.
  ///
  /// Viene impostato in modo **sincrono** all'inizio di [speak], prima che la vista
  /// della chat riceva il nuovo messaggio, così la vista sa già che deve seguirla.
  final ValueNotifier<VoiceReveal?> reveal = ValueNotifier(null);

  /// Intervallo di aggiornamento dell'avanzamento durante un blocco.
  static const Duration revealTick = Duration(milliseconds: 40);

  /// Caratteri al secondo mostrati mentre la prima sintesi è in corso.
  static const int _readingSpeed = 20;

  int _generation = 0;
  bool _ducked = false;
  bool _disposed = false;
  Future<void>? _disposing;

  bool get isAvailable => status.value != VoiceStatus.unavailable;

  /// Segnala che i file della voce sono arrivati o sono stati tolti.
  Future<void> setAvailable(bool available) async {
    if (_disposed || available == isAvailable) return;
    if (available) {
      status.value = VoiceStatus.idle;
    } else {
      await unload();
      if (!_disposed) status.value = VoiceStatus.unavailable;
    }
  }

  /// Carica il modello mentre l'IA sta ancora rispondendo; non lancia mai.
  Future<void> prepare() async {
    if (!loadsAhead || _disposed || !isAvailable || !_isAllowed()) return;
    try {
      await _engine.initialize();
    } on SpeechEngineException catch (_) {
      // Lo segnalerà [speak], che riprova.
    }
  }

  /// Tace e libera la memoria del modello; la battuta successiva lo ricarica.
  Future<void> unload() async {
    if (_disposed) return;
    await stop();
    try {
      await _engine.unload();
    } catch (_) {
      debugPrint('[VOICE] Memoria della voce non liberata.');
    }
  }

  /// Pronuncia [displayText], il testo mostrato a schermo della battuta.
  ///
  /// Completa quando la battuta è finita, interrotta o scartata; non lancia mai.
  Future<void> speak(String displayText,
      {ActorCue? cue, int? alertLevel}) async {
    final generation = ++_generation;
    final chunks = _disposed || !isAvailable || !_isAllowed()
        ? const <SpeechChunk>[]
        : _planner.plan(displayText);
    if (chunks.isEmpty) {
      // Nessuna voce per questa battuta: chiude l'eventuale precedente e la ferma.
      _finishReveal();
      if (!_disposed) await _playback.stop();
      return;
    }
    // Sincrono: la vista della chat lo legge quando riceve il nuovo messaggio.
    reveal.value = VoiceReveal(line: displayText, revealed: 0, done: false);
    await _playback.stop();
    try {
      await _engine.initialize();
    } on SpeechEngineException catch (e) {
      debugPrint('[VOICE] Voce non disponibile (${e.code.name}): ${e.message}');
      status.value = VoiceStatus.unavailable;
      if (generation == _generation) _finishReveal();
      return;
    }
    if (generation != _generation) return;

    final direction =
        VoiceDirector.direct(_profile, cue, alertLevel: alertLevel);
    // Non lancia mai: un errore o un'interruzione restituiscono null, così una sintesi
    // anticipata rimasta senza ascoltatori non produce errori asincroni non gestiti.
    Future<({Uint8List wav, Duration speech})?> render(int i) async {
      try {
        // Le note tra parentesi usano la voce di sistema, se il profilo la prevede.
        final system = chunks[i].isSystem ? direction.system : null;
        final audio = await _engine.synthesize(chunks[i].phonemes,
            system == null ? direction.request : direction.systemRequest!);
        if (generation != _generation) return null;
        // Dove la sintesi è lenta si toglie anche il silenzio iniziale.
        final trimmed = i == 0 && loadsAhead
            ? VoiceEffectChain.trimLeadingSilence(audio)
            : audio;
        final shaped = VoiceEffectChain.apply(
            trimmed, system == null ? direction.effects : system.effects);
        final cue = system != null && system.cue
            ? VoiceEffectChain.systemCue(sampleRate: shaped.sampleRate).samples
            : Float32List(0);
        // Attorno a una nota di sistema la pausa è breve: si inserisce nel discorso.
        final nearSystem = direction.system != null &&
            (chunks[i].isSystem ||
                (i + 1 < chunks.length && chunks[i + 1].isSystem));
        final pause = nearSystem
            ? Duration(milliseconds: direction.system!.pauseMs)
            : direction.pause;
        final pauseSamples = i == chunks.length - 1
            ? 0
            : pause.inMicroseconds * shaped.sampleRate ~/ 1000000;
        final padded =
            Float32List(cue.length + shaped.samples.length + pauseSamples)
              ..setAll(0, cue)
              ..setAll(cue.length, shaped.samples);
        return (
          wav: encodePcm16Wav(
              SpeechAudio(samples: padded, sampleRate: shaped.sampleRate)),
          speech: Duration(
              microseconds: (cue.length + shaped.samples.length) *
                  1000000 ~/
                  shaped.sampleRate),
        );
      } on SpeechEngineException catch (e) {
        debugPrint('[VOICE] Sintesi interrotta (${e.code.name}): ${e.message}');
        return null;
      } catch (_) {
        debugPrint('[VOICE] Sintesi della voce non riuscita.');
        return null;
      }
    }

    Timer? ticker;
    try {
      if (loadsAhead) {
        // La prima sintesi può durare secondi: il testo del primo blocco compare
        // intanto a ritmo di lettura, e la voce poi lo raggiunge.
        final first = chunks.first.span;
        ticker = Timer.periodic(revealTick, (timer) {
          if (generation != _generation) return timer.cancel();
          final at = first.start +
              timer.tick * revealTick.inMilliseconds * _readingSpeed ~/ 1000;
          reveal.value = VoiceReveal(
              line: displayText,
              revealed: at < first.end ? at : first.end,
              done: false);
        });
      }
      var next = render(0);
      for (var i = 0; i < chunks.length; i++) {
        final rendered = await next;
        ticker?.cancel();
        if (rendered == null || generation != _generation || !_isAllowed()) {
          break;
        }
        if (i + 1 < chunks.length) next = render(i + 1);
        status.value = VoiceStatus.speaking;
        await _duck(true);
        if (generation != _generation) break;
        // Il testo del blocco scorre alla velocità della voce: proporzionale al
        // tempo trascorso sulla durata della sola voce (pausa esclusa).
        final span = chunks[i].span;
        final clock = Stopwatch()..start();
        void update() {
          if (generation != _generation) return;
          final f = rendered.speech.inMicroseconds == 0
              ? 1.0
              : (clock.elapsedMicroseconds / rendered.speech.inMicroseconds)
                  .clamp(0.0, 1.0)
                  .toDouble();
          final at = span.start + ((span.end - span.start) * f).floor();
          // Il testo già mostrato durante l'attesa non torna indietro.
          final shown = reveal.value?.revealed ?? 0;
          reveal.value = VoiceReveal(
              line: displayText,
              revealed: at > shown ? at : shown,
              done: false);
        }

        update();
        ticker = Timer.periodic(revealTick, (_) => update());
        await _playback.play(rendered.wav);
        ticker.cancel();
        if (generation != _generation) break;
        reveal.value =
            VoiceReveal(line: displayText, revealed: span.end, done: false);
      }
    } catch (_) {
      debugPrint('[VOICE] Riproduzione della voce non riuscita.');
    } finally {
      ticker?.cancel();
      if (generation == _generation) {
        _finishReveal();
        await _duck(false);
        if (isAvailable) status.value = VoiceStatus.idle;
      }
    }
  }

  /// Segna la battuta corrente come conclusa: la vista mostra tutto il testo.
  void _finishReveal() {
    final current = reveal.value;
    if (current != null && !current.done) {
      reveal.value = VoiceReveal(
          line: current.line, revealed: current.line.length, done: true);
    }
  }

  /// Interrompe la battuta in corso.
  Future<void> stop() async {
    _generation++;
    if (!_disposed) _finishReveal();
    await _playback.stop();
    await _duck(false);
    if (isAvailable && !_disposed) status.value = VoiceStatus.idle;
  }

  Future<void> _duck(bool ducked) async {
    if (_ducked == ducked) return;
    _ducked = ducked;
    await _setDucked(ducked);
  }

  /// Rilascia motore e riproduzione. Idempotente e single-flight.
  Future<void> dispose() => _disposing ??= _dispose();

  Future<void> _dispose() async {
    await stop();
    _disposed = true;
    try {
      await _playback.dispose();
    } catch (_) {}
    try {
      await _engine.dispose();
    } catch (_) {}
    status.dispose();
    reveal.dispose();
  }
}
