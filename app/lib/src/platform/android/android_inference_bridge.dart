import 'dart:convert';

import 'package:aura_core/aura_core.dart';
import 'package:aura_core/aura_offline.dart';
import 'package:flutter/services.dart';

/// Modello Gemma 4 E4B accettato dall'app: un solo file, con impronta fissata.
abstract final class AndroidModelSpec {
  static const String repository = 'litert-community/gemma-4-E4B-it-litert-lm';
  static const String revision = '80a37bb066c198b9464c839124b8541c33d5463f';
  static const String fileName = 'gemma-4-E4B-it.litertlm';
  static const int sizeBytes = 3486040064;
  static const String sha256 =
      '5fe10535721076d52470ace26f54952b1648fbbaf5e56f707e5432a74dc5bd1d';
}

/// Motore scelto dal giocatore nella configurazione guidata.
enum AndroidEngineMode {
  /// Gemma 4 E4B come Attore; Valutatore Gemini Nano, o E4B dove Nano manca.
  standard,

  /// Gemini Nano per entrambi i ruoli: più veloce, risposte meno curate.
  nanoOnly,
}

/// Esito del caricamento dei motori sul telefono.
final class AndroidEngineStatus {
  /// Gemini Nano è disponibile e pronto.
  final bool nanoReady;

  /// Gemma 4 E4B è caricato sulla GPU.
  final bool e4bReady;

  /// Contesto di Gemma 4 E4B dichiarato dal motore, in token; 0 se non è caricato.
  final int contextTokens;

  const AndroidEngineStatus({
    required this.nanoReady,
    required this.e4bReady,
    required this.contextTokens,
  });
}

/// Ponte verso i motori Android: Gemini Nano (AICore) e Gemma 4 E4B (LiteRT-LM su GPU).
final class AndroidInferenceBridge implements InferenceBridge {
  static const String nanoModelId = 'gemini-nano';
  static const String e4bModelId = 'gemma-4-e4b-it';

  /// Nessun motore vincola il JSON: su una riga sola la risposta è più rapida.
  static const String _compactJson =
      'Scrivi il JSON su una sola riga, senza spazi e senza ```.';
  static const int _structuredMaxTokens = 256;

  final MethodChannel _channel;
  AndroidEngineStatus? _status;

  AndroidInferenceBridge({
    MethodChannel channel = const MethodChannel('aura/llm'),
  }) : _channel = channel;

  /// Cartella privata dell'app, dove stanno partite, impostazioni e modello.
  Future<String> dataDirectory() async =>
      (await _invoke<String>('dataDir')) ?? (throw _failure('engine', null));

  /// Verifica il modello e carica i motori. Se fallisce, nessun motore resta attivo per l'app.
  Future<AndroidEngineStatus> load({required String modelPath}) =>
      _load('load', {
        'modelPath': modelPath,
        'sizeBytes': AndroidModelSpec.sizeBytes,
        'sha256': AndroidModelSpec.sha256,
      });

  /// Prepara solo Gemini Nano: non serve alcun file.
  Future<AndroidEngineStatus> loadNanoOnly() => _load('loadNanoOnly');

  Future<AndroidEngineStatus> _load(String method, [Object? arguments]) async {
    _status = null;
    final raw = await _invoke<Map<Object?, Object?>>(method, arguments);
    final status = AndroidEngineStatus(
      nanoReady: raw?['nanoReady'] == true,
      e4bReady: raw?['e4bReady'] == true,
      contextTokens: raw?['contextTokens'] as int? ?? 0,
    );
    return _status = status;
  }

  /// Libera la memoria occupata dai motori.
  Future<void> unload() async {
    _status = null;
    await _invoke<void>('unload');
  }

  @override
  Future<List<String>> discoverModels() async {
    final status = _status;
    if (status == null) return const [];
    return [
      if (status.nanoReady) nanoModelId,
      if (status.e4bReady) e4bModelId,
    ];
  }

  @override
  Future<String> generateText({
    required String modelId,
    required List<Map<String, String>> messages,
    double temperature = 0.7,
    int maxTokens = 150,
    bool? thinking,
  }) async {
    final text = await _invoke<String>('generate', {
      'modelId': modelId,
      'messages': messages,
      'temperature': temperature,
      'maxTokens': maxTokens,
    });
    if (text == null || text.trim().isEmpty) throw _failure('engine', null);
    return text;
  }

  @override
  Future<Map<String, dynamic>> generateStructured({
    required String modelId,
    required List<Map<String, String>> messages,
    required Map<String, dynamic> schema,
    double temperature = 0.0,
    bool? thinking,
  }) async {
    final text = await generateText(
      modelId: modelId,
      messages: [
        ...messages.where((m) => m['role'] == 'system'),
        const {'role': 'system', 'content': _compactJson},
        ...messages.where((m) => m['role'] != 'system'),
      ],
      temperature: temperature,
      maxTokens: _structuredMaxTokens,
    );
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    try {
      return jsonDecode(text.substring(start, end + 1)) as Map<String, dynamic>;
    } catch (e) {
      throw RuntimeException(
        const RuntimeFailure(
          code: RuntimeFailureCode.malformedStructuredOutput,
          message: 'Il Valutatore non ha prodotto un JSON leggibile.',
          recoverable: true,
          suggestedAction: RuntimeRecoveryAction.retryRequest,
        ),
        cause: e,
      );
    }
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw _failure(e.code, e);
    } on MissingPluginException catch (e) {
      throw _failure('engine', e);
    }
  }

  static RuntimeException _failure(String code, Object? cause) {
    final failure = switch (code) {
      'background' => const RuntimeFailure(
          code: RuntimeFailureCode.generationFailed,
          message: 'Gemini Nano funziona solo con A.U.R.A. in primo piano.',
          recoverable: true,
          suggestedAction: RuntimeRecoveryAction.retryRequest,
        ),
      'quota' => const RuntimeFailure(
          code: RuntimeFailureCode.generationFailed,
          message: 'Quota di Gemini Nano esaurita.',
          recoverable: true,
          suggestedAction: RuntimeRecoveryAction.selectFallbackModel,
        ),
      'gpu' => const RuntimeFailure(
          code: RuntimeFailureCode.modelLoadFailed,
          message:
              'La GPU di questo telefono non riesce ad avviare il modello.',
        ),
      'nanoMissing' => const RuntimeFailure(
          code: RuntimeFailureCode.modelMissing,
          message: 'Gemini Nano non è pronto su questo telefono.',
        ),
      'modelMissing' => const RuntimeFailure(
          code: RuntimeFailureCode.modelMissing,
          message: 'Modello non presente sul telefono.',
        ),
      'modelCorrupt' => const RuntimeFailure(
          code: RuntimeFailureCode.modelCorrupted,
          message: 'Il file del modello è incompleto o alterato.',
        ),
      _ => const RuntimeFailure(
          code: RuntimeFailureCode.generationFailed,
          message: 'Il motore del telefono non ha risposto.',
          recoverable: true,
          suggestedAction: RuntimeRecoveryAction.retryRequest,
        ),
    };
    return RuntimeException(failure, cause: cause);
  }
}
