import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:aura_core/aura_core.dart';
import 'sound_generator.dart';
import 'audio_scene.dart';
import 'bgm_player.dart';
import 'audio_scene_machine.dart';

/// Implementazione concreta di [AudioAssetSource] basata su [rootBundle] di Flutter con fallback locale.
class FlutterBundleAudioSource implements AudioAssetSource {
  final String assetPathPrefix;

  FlutterBundleAudioSource({this.assetPathPrefix = 'assets/audio'});

  @override
  Future<List<int>?> read(String filename) async {
    try {
      final byteData = await rootBundle.load('$assetPathPrefix/$filename');
      return byteData.buffer
          .asUint8List(byteData.offsetInBytes, byteData.lengthInBytes);
    } catch (_) {
      final file = File('$assetPathPrefix/$filename');
      if (file.existsSync()) {
        return file.readAsBytesSync();
      }
      return null;
    }
  }
}

/// Implementazione concreta di [ManagedAudioStore] su filesystem locale.
class DiskManagedAudioStore implements ManagedAudioStore {
  final String storeDirPath;

  DiskManagedAudioStore(this.storeDirPath);

  @override
  Future<List<int>?> read(String filename) async {
    final file = File('$storeDirPath/$filename');
    if (file.existsSync()) {
      return file.readAsBytesSync();
    }
    return null;
  }

  @override
  Future<void> writeAtomically(String filename, List<int> bytes) async {
    final targetFile = File('$storeDirPath/$filename');
    final tempFile = File(
        '$storeDirPath/$filename.tmp_${DateTime.now().microsecondsSinceEpoch}');
    if (!targetFile.parent.existsSync()) {
      targetFile.parent.createSync(recursive: true);
    }
    await tempFile.writeAsBytes(bytes, flush: true);
    if (targetFile.existsSync()) {
      await targetFile.delete();
    }
    await tempFile.rename(targetFile.path);
  }

  @override
  Future<void> delete(String filename) async {
    final file = File('$storeDirPath/$filename');
    if (file.existsSync()) {
      await file.delete();
    }
  }
}

/// Implementazione concreta di [ProceduralAudioFallback] basata su [SoundGenerator].
class SoundGeneratorProceduralAudioFallback implements ProceduralAudioFallback {
  const SoundGeneratorProceduralAudioFallback();

  @override
  Future<List<int>> generate(AudioTrackDescriptor descriptor) async {
    return SoundGenerator.generateTrackBuffer(descriptor.filename);
  }
}

/// Implementazione di [BgmPlayer] basata su [AudioPlayer] nativo del pacchetto `audioplayers`.
class AudioplayersBgmPlayer implements BgmPlayer {
  final AudioPlayer _player;

  /// Costruisce una traccia [AudioplayersBgmPlayer] avvolgendo un [AudioPlayer] nativo.
  AudioplayersBgmPlayer(this._player);

  @override
  Future<void> setSource(String path) async {
    await _player.setSource(DeviceFileSource(path));
  }

  @override
  Future<void> setVolume(double volume) async {
    await _player.setVolume(volume);
  }

  @override
  Future<void> setPlaybackRate(double rate) async {
    await _player.setPlaybackRate(rate);
  }

  @override
  Future<void> resume() async {
    await _player.resume();
  }

  @override
  Future<void> stop() async {
    await _player.stop();
  }

  @override
  Future<void> dispose() async {
    await _player.dispose();
  }
}

/// Implementazione concreta di [AudioPlaybackBackend] per la produzione.
class AudioplayersPlaybackBackend implements AudioPlaybackBackend {
  final Map<AudioTrackId, BgmPlayer> _players;

  /// Costruisce il backend mappando le tracce fisiche ai rispettivi player.
  AudioplayersPlaybackBackend(this._players);

  @override
  BgmPlayer playerFor(AudioTrackId track) {
    return _players[track]!;
  }
}

/// Regola audio di ogni player su Android.
///
/// Senza, ciascuno chiederebbe l'audio in esclusiva: un effetto sonoro o una battuta
/// metterebbe in pausa la nostra stessa musica, o quella di un'altra app.
final AudioContext androidAudioContext = AudioContext(
  android: const AudioContextAndroid(
    usageType: AndroidUsageType.game,
    audioFocus: AndroidAudioFocus.none,
  ),
);

/// Gestore principale del comparto audio ed effetti sonori del gioco.
///
/// Implementa un design Singleton per coordinare il loop musicale ed incapsula
/// l'istanza della macchina a stati [AudioSceneMachine]. Segue una politica terminale
/// dopo la chiamata a [dispose].
class AudioManager {
  static final AudioManager _instance = AudioManager._internal();

  /// Costruttore Factory per recuperare l'istanza singleton di [AudioManager].
  factory AudioManager() => _instance;
  AudioManager._internal();

  bool _initialized = false;
  bool _audioEnabled = true;
  bool _musicEnabled = true;
  bool _sfxEnabled = true;
  bool _playersCreated = false;
  bool _sfxPlayersCreated = false;
  bool _disposed = false;

  AudioSceneState? _pendingScene;

  // Riproduttori per gli effetti sonori (SFX)
  late AudioPlayer _sfxClickPlayer;
  late AudioPlayer _sfxAlertPlayer;
  late AudioPlayer _sfxGlitchPlayer;
  late AudioPlayer _sfxChimePlayer;

  // Percorsi dei file audio WAV generati temporaneamente su disco
  String? _bgmMainPath;
  String? _bgmAmbientPath;
  String? _bgmTensePath;
  String? _bgmEpicPath;
  String? _sfxClickPath;
  String? _sfxAlertPath;
  String? _sfxGlitchPath;
  String? _sfxChimePath;

  // La macchina a stati audio interna
  late AudioSceneMachine _machine;

  /// Restituisce l'istanza della macchina a stati audio (utile per iniettare mock nei test).
  @visibleForTesting
  AudioSceneMachine get machine {
    if (_disposed) {
      throw StateError("L'AudioManager è stato rimosso (disposed).");
    }
    return _machine;
  }

  /// Indica se il gestore audio è stato correttamente inizializzato.
  bool get isInitialized => _initialized;

  /// Indica se la riproduzione audio globale è abilitata.
  bool get audioEnabled => _audioEnabled;

  /// Indica se la musica di sottofondo (BGM) è abilitata.
  bool get musicEnabled => _musicEnabled;

  /// Indica se gli effetti sonori (SFX) sono abilitati.
  bool get sfxEnabled => _sfxEnabled;

  /// Restituisce i BPM effettivi della traccia in esecuzione ricavati dal profilo attivo.
  double get currentBpm {
    if (_disposed || !_initialized || !_audioEnabled || !_musicEnabled) {
      return 0.0;
    }
    return _machine.currentBpm;
  }

  static final DateTime _idleTrackStartTime =
      DateTime.fromMillisecondsSinceEpoch(0);

  /// Restituisce il timestamp di avvio della traccia attiva.
  DateTime get trackStartTime {
    if (_disposed || !_initialized || !_audioEnabled || !_musicEnabled) {
      return _idleTrackStartTime;
    }
    return _machine.trackStartTime;
  }

  /// Inizializza il modulo audio, genera i file WAV procedurali su disco e alloca il pool dei player.
  Future<void> initialize(
    String appDataPath, {
    bool? audioEnabled,
    bool? musicEnabled,
    bool? sfxEnabled,
  }) async {
    if (_disposed) {
      throw StateError("Impossibile inizializzare un AudioManager dismesso.");
    }
    if (_initialized) {
      return;
    }
    if (audioEnabled != null) {
      _audioEnabled = audioEnabled;
    }
    if (musicEnabled != null) {
      _musicEnabled = musicEnabled;
    }
    if (sfxEnabled != null) {
      _sfxEnabled = sfxEnabled;
    }

    // Avviso specifico per la piattaforma Windows
    if (Platform.isWindows &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      debugPrint(
        '[AUDIO] WARNING: Esecuzione di audioplayers su Windows. Avvisi di threading '
        '(shell.cc:1183) potrebbero apparire in console.',
      );
    }

    // Verifica se siamo in un ambiente di test per caricare il no-op player
    final isTest = Platform.environment.containsKey('FLUTTER_TEST') ||
        Platform.environment.containsKey('DART_TEST');

    if (isTest) {
      final backend = NoOpAudioPlaybackBackend();
      _machine = AudioSceneMachine(
        backend: backend,
        trackPaths: const {},
      );

      if (!_audioEnabled || !_musicEnabled) {
        await _machine.suspendAudio();
      }

      if (_isDucked) {
        await _machine.setDucked(true);
      }

      _playersCreated = true;
      _initialized = true;

      final pending = _pendingScene;
      _pendingScene = null;
      if (pending != null) {
        await _machine.transitionTo(pending);
      }
      return;
    }

    // Assicura che le directory per lo store gestito ed il fallback degradato esistano
    final audioDir = Directory('$appDataPath/audio');
    final degradedDir = Directory('$appDataPath/audio/degraded');
    if (!audioDir.existsSync()) {
      audioDir.createSync(recursive: true);
    }
    if (!degradedDir.existsSync()) {
      degradedDir.createSync(recursive: true);
    }

    final bundleSource = FlutterBundleAudioSource();
    final managedStore = DiskManagedAudioStore(audioDir.path);
    const fallback = SoundGeneratorProceduralAudioFallback();

    final engine = AudioImportEngine(
      bundledSource: bundleSource,
      managedStore: managedStore,
      proceduralFallback: fallback,
    );

    final resolvedPaths = <String, String>{};

    AudioManifest? manifest;
    try {
      final manifestBytes = await bundleSource.read('audio_manifest.json');
      if (manifestBytes != null) {
        final jsonStr = utf8.decode(manifestBytes);
        manifest = AudioManifest.fromJson(jsonDecode(jsonStr));
      }
    } catch (e) {
      debugPrint(
          '[AUDIO] Warning: Impossibile decodificare audio_manifest.json ($e). Fallback procedurale attivo.');
    }

    if (manifest != null) {
      final resolvedMap = await engine.resolveAll(manifest);
      for (final entry in resolvedMap.entries) {
        final track = entry.value;
        if (track.isProceduralFallback) {
          debugPrint(
              '[AUDIO] [WARN] Traccia "${track.descriptor.id}" caricata in modalità degradata (proceduralFallback).');
          final degradedFile =
              File('${degradedDir.path}/${track.descriptor.filename}');
          if (!degradedFile.existsSync()) {
            await degradedFile.writeAsBytes(track.bytes);
          }
          resolvedPaths[track.descriptor.filename] = degradedFile.path;
        } else {
          resolvedPaths[track.descriptor.filename] =
              '${audioDir.path}/${track.descriptor.filename}';
        }
      }
    } else {
      await SoundGenerator.generateAllSounds(degradedDir.path);
      for (final filename in [
        'bgm_main.wav',
        'bgm_ambient.wav',
        'bgm_tense.wav',
        'bgm_epic.wav',
        'sfx_click.wav',
        'sfx_alert.wav',
        'sfx_glitch.wav',
        'sfx_chime.wav'
      ]) {
        resolvedPaths[filename] = '${degradedDir.path}/$filename';
      }
    }

    // Memorizza i percorsi dei file WAV verificati
    _bgmMainPath =
        resolvedPaths['bgm_main.wav'] ?? '${degradedDir.path}/bgm_main.wav';
    _bgmAmbientPath = resolvedPaths['bgm_ambient.wav'] ??
        '${degradedDir.path}/bgm_ambient.wav';
    _bgmTensePath =
        resolvedPaths['bgm_tense.wav'] ?? '${degradedDir.path}/bgm_tense.wav';
    _bgmEpicPath =
        resolvedPaths['bgm_epic.wav'] ?? '${degradedDir.path}/bgm_epic.wav';
    _sfxClickPath =
        resolvedPaths['sfx_click.wav'] ?? '${degradedDir.path}/sfx_click.wav';
    _sfxAlertPath =
        resolvedPaths['sfx_alert.wav'] ?? '${degradedDir.path}/sfx_alert.wav';
    _sfxGlitchPath =
        resolvedPaths['sfx_glitch.wav'] ?? '${degradedDir.path}/sfx_glitch.wav';
    _sfxChimePath =
        resolvedPaths['sfx_chime.wav'] ?? '${degradedDir.path}/sfx_chime.wav';

    if (Platform.isAndroid) {
      await AudioPlayer.global.setAudioContext(androidAudioContext);
    }

    // Crea i player di sottofondo nativi (sempre creati per prevenire stati incoerenti)
    final bgmMainPlayer = AudioPlayer();
    final bgmAmbientPlayer = AudioPlayer();
    final bgmTensePlayer = AudioPlayer();
    final bgmEpicPlayer = AudioPlayer();

    await bgmMainPlayer.setReleaseMode(ReleaseMode.loop);
    await bgmAmbientPlayer.setReleaseMode(ReleaseMode.loop);
    await bgmTensePlayer.setReleaseMode(ReleaseMode.loop);
    await bgmEpicPlayer.setReleaseMode(ReleaseMode.loop);

    // Crea il pool per gli effetti SFX
    _sfxClickPlayer = AudioPlayer();
    if (Platform.isAndroid) {
      // Digitando in fretta il lettore normale ricarica il file a ogni tasto e ne
      // perde molti: questo lo tiene in memoria.
      await _sfxClickPlayer.setReleaseMode(ReleaseMode.stop);
      await _sfxClickPlayer.setPlayerMode(PlayerMode.lowLatency);
    }
    _sfxAlertPlayer = AudioPlayer();
    _sfxGlitchPlayer = AudioPlayer();
    _sfxChimePlayer = AudioPlayer();
    _sfxPlayersCreated = true;

    // Configura il backend e la macchina a stati
    final bgmPlayers = {
      AudioTrackId.main: AudioplayersBgmPlayer(bgmMainPlayer),
      AudioTrackId.ambient: AudioplayersBgmPlayer(bgmAmbientPlayer),
      AudioTrackId.tense: AudioplayersBgmPlayer(bgmTensePlayer),
      AudioTrackId.epic: AudioplayersBgmPlayer(bgmEpicPlayer),
    };

    final backend = AudioplayersPlaybackBackend(bgmPlayers);
    final trackPaths = {
      AudioTrackId.main: _bgmMainPath,
      AudioTrackId.ambient: _bgmAmbientPath,
      AudioTrackId.tense: _bgmTensePath,
      AudioTrackId.epic: _bgmEpicPath,
    };

    _machine = AudioSceneMachine(
      backend: backend,
      trackPaths: trackPaths,
    );

    if (!_shouldPlayMusic) {
      await _machine.suspendAudio();
    }

    if (_isDucked) {
      await _machine.setDucked(true);
    }

    _playersCreated = true;
    _initialized = true;

    final pending = _pendingScene;
    _pendingScene = null;
    if (pending != null) {
      await _machine.transitionTo(pending);
    }
  }

  bool _backgrounded = false;

  bool get _shouldPlayMusic => _audioEnabled && _musicEnabled && !_backgrounded;

  Future<void> _applyMusicState() =>
      _shouldPlayMusic ? _machine.resumeAudio() : _machine.suspendAudio();

  /// Sospende la musica mentre l'app è in secondo piano (telefono), senza toccare le preferenze.
  Future<void> setBackgrounded(bool backgrounded) async {
    if (_disposed || _backgrounded == backgrounded) return;
    _backgrounded = backgrounded;
    if (!_playersCreated) return;
    await _applyMusicState();
  }

  /// Vero se la musica può suonare con le preferenze e lo stato attuali.
  @visibleForTesting
  bool get shouldPlayMusic => _shouldPlayMusic;

  bool _focusDucked = false;

  /// Attenuazione richiesta dalla voce sintetica mentre parla.
  bool _voiceDucked = false;

  /// La musica è attenuata se la finestra non ha il focus **oppure** se la voce parla:
  /// le due cause si combinano e la fine di una non annulla l'altra.
  bool get _isDucked => _focusDucked || _voiceDucked;

  /// Abilita o disabilita dinamicamente l'audio globale.
  Future<void> setAudioEnabled(bool enabled) async {
    if (_disposed) return;
    if (_audioEnabled == enabled) return;
    _audioEnabled = enabled;

    if (!_playersCreated) return;

    await _applyMusicState();
  }

  /// Abilita o disabilita separatamente la musica di sottofondo (BGM).
  Future<void> setMusicEnabled(bool enabled) async {
    if (_disposed) return;
    if (_musicEnabled == enabled) return;
    _musicEnabled = enabled;

    if (!_playersCreated) return;

    await _applyMusicState();
  }

  /// Abilita o disabilita separatamente gli effetti sonori (SFX).
  Future<void> setSfxEnabled(bool enabled) async {
    if (_disposed) return;
    _sfxEnabled = enabled;
  }

  /// Applica o rimuove l'attenuazione audio (ducking) in risposta alla perdita di focus della finestra.
  Future<void> setFocusDucked(bool ducked) async {
    if (_disposed) return;
    if (_focusDucked == ducked) return;
    final before = _isDucked;
    _focusDucked = ducked;
    if (!_playersCreated || before == _isDucked) return;
    await _machine.setDucked(_isDucked);
  }

  /// Applica o rimuove l'attenuazione della musica mentre la voce sintetica parla.
  Future<void> setVoiceDucked(bool ducked) async {
    if (_disposed) return;
    if (_voiceDucked == ducked) return;
    final before = _isDucked;
    _voiceDucked = ducked;
    if (!_playersCreated || before == _isDucked) return;
    await _machine.setDucked(_isDucked);
  }

  /// Vero se la musica è attualmente attenuata (per focus o per voce).
  @visibleForTesting
  bool get isDucked => _isDucked;

  /// Avvia la transizione verso uno stato della scena musicale.
  Future<void> transitionTo(AudioSceneState nextState,
      {bool force = false}) async {
    if (_disposed) return;

    if (!_initialized) {
      _pendingScene = nextState;
      return;
    }

    if (!_audioEnabled || !_musicEnabled) {
      await _machine.suspendAudio();
    }

    try {
      await _machine.transitionTo(nextState, force: force);
    } catch (e) {
      debugPrint('[AUDIO] Error in AudioManager transitionTo: $e');
    }
  }

  /// Ferma la riproduzione musicale.
  Future<void> stopBgm() async {
    if (_disposed || !_playersCreated) return;
    await _machine.stopBgm();
  }

  /// Esegue la riproduzione interna di un file SFX in modalità Fire-and-Forget.
  void _playSfx(AudioPlayer player, String? path, {double volume = 1.0}) {
    if (_disposed ||
        !_playersCreated ||
        !_audioEnabled ||
        !_sfxEnabled ||
        _backgrounded ||
        path == null) {
      return;
    }
    player.stop().then((_) {
      player.play(DeviceFileSource(path)).then((_) {
        player.setVolume(volume);
      });
    }).catchError((e) {
      debugPrint("Errore durante la riproduzione dell'SFX: $e");
    });
  }

  /// Riproduce il suono di click della digitazione a schermo.
  void playClick() {
    if (_disposed || !_sfxPlayersCreated) return;
    _playSfx(_sfxClickPlayer, _sfxClickPath, volume: 0.25);
  }

  /// Riproduce il suono di allarme del sistema.
  void playAlert() {
    if (_disposed || !_sfxPlayersCreated) return;
    _playSfx(_sfxAlertPlayer, _sfxAlertPath);
  }

  /// Riproduce l'effetto sonoro di glitch e crash.
  void playGlitch() {
    if (_disposed || !_sfxPlayersCreated) return;
    _playSfx(_sfxGlitchPlayer, _sfxGlitchPath);
  }

  /// Riproduce l'effetto sonoro positivo all'aggiornamento dei pilastri cognitivi.
  void playChime() {
    if (_disposed || !_sfxPlayersCreated) return;
    _playSfx(_sfxChimePlayer, _sfxChimePath);
  }

  /// Rilascia tutte le risorse occupate dai player multimediali in via terminale.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    if (!_playersCreated) {
      _initialized = false;
      return;
    }
    try {
      await _machine.dispose();
      if (_sfxPlayersCreated) {
        await _sfxClickPlayer.dispose();
        await _sfxAlertPlayer.dispose();
        await _sfxGlitchPlayer.dispose();
        await _sfxChimePlayer.dispose();
        _sfxPlayersCreated = false;
      }
    } catch (e) {
      debugPrint("Errore nel rilascio delle risorse audio: $e");
    }
    _playersCreated = false;
    _initialized = false;
  }

  /// Metodo interno per resettare il Singleton durante i test di unità.
  @visibleForTesting
  void resetForTesting() {
    _initialized = false;
    _audioEnabled = true;
    _musicEnabled = true;
    _sfxEnabled = true;
    _focusDucked = false;
    _voiceDucked = false;
    _backgrounded = false;
    _playersCreated = false;
    _sfxPlayersCreated = false;
    _disposed = false;
    _pendingScene = null;
  }
}
