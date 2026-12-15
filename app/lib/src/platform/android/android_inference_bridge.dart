import 'dart:async';
import 'dart:convert';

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
final class AndroidInferenceBridge
    implements InferenceBridge, StructuredInferenceMetadataBridge {
  static const String nanoModelId = 'gemini-nano';
  static const String e4bModelId = 'gemma-4-e4b-it';

  /// Nessun motore vincola il JSON: su una riga sola la risposta è più rapida.
  static const String _compactJson =
      'Scrivi il JSON su una sola riga, senza spazi e senza ```.';
  static const int _structuredMaxTokens = 256;

  /// Tempo massimo di una risposta con l'app in primo piano; di solito ne bastano 15 s.
  static const Duration _answerLimit = Duration(seconds: 120);

  /// Al rientro Android può considerare l'app in secondo piano ancora per qualche istante.
  static const Duration _backgroundRetry = Duration(seconds: 1);
  static const int _maxBackgroundRetries = 10;

  final MethodChannel _channel;
  AndroidEngineStatus? _status;

  bool _foreground = true;

  /// Cresce a ogni ritorno in primo piano.
  int _resumes = 0;

  /// Cresce a ogni annullamento: le richieste nate prima non vanno ripetute.
  int _cancellations = 0;
  int _running = 0;

  /// Si completa quando l'app torna in primo piano o la richiesta viene annullata.
  Completer<void> _wakeUp = Completer<void>();

  /// Riceve `true` quando la quota di Gemini Nano è esaurita, `false` quando Nano risponde.
  void Function(bool exhausted)? onNanoQuota;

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

  /// Comunica se l'app è in primo piano: Gemini Nano risponde solo in quel caso.
  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    if (value) {
      _resumes++;
      _wake();
    }
  }

  /// Percorso del timbro di PANOPTICON, incluso nell'app.
  Future<String> voiceStylePath() async =>
      (await _invoke<String>('voiceStyle'))!;

  /// Annulla le risposte in corso o in attesa; i modelli restano caricati.
  void cancelGeneration() {
    if (_running == 0) return;
    _cancellations++;
    _wake();
    unawaited(_invoke<void>('cancel').catchError((Object _) {}));
  }

  void _wake() {
    _wakeUp.complete();
    _wakeUp = Completer<void>();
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
    final isNano = modelId == nanoModelId;
    _running++;
    try {
      final text = await _generate({
        'modelId': modelId,
        'messages': messages,
        'temperature': temperature,
        'maxTokens': maxTokens,
      });
      if (isNano) onNanoQuota?.call(false);
      if (text == null || text.trim().isEmpty) throw _failure('engine', null);
      return text;
    } on RuntimeException catch (e) {
      if (isNano && _isQuota(e)) onNanoQuota?.call(true);
      rethrow;
    } finally {
      _running--;
    }
  }

  /// Chiede una risposta e, se Nano la rifiuta perché l'app è in secondo piano,
  /// aspetta il ritorno e la ripete: il turno non si perde.
  Future<String?> _generate(Map<String, Object> request) async {
    final cancellations = _cancellations;
    void checkCancelled() {
      if (cancellations != _cancellations) throw _failure('cancelled', null);
    }

    var retries = 0;
    while (true) {
      try {
        final text = await _withinLimit(_invoke<String>('generate', request));
        checkCancelled();
        return text;
      } on RuntimeException catch (e) {
        checkCancelled();
        if (_nativeCode(e) != 'background') rethrow;
        if (_foreground) {
          if (++retries > _maxBackgroundRetries) rethrow;
          await Future.any([
            Future<void>.delayed(_backgroundRetry),
            _wakeUp.future,
          ]);
        } else {
          await _wakeUp.future;
        }
        checkCancelled();
      }
    }
  }

  /// Applica [_answerLimit] senza contare il tempo passato in secondo piano,
  /// quando Android può sospendere l'app.
  Future<T> _withinLimit<T>(Future<T> answer) async {
    while (true) {
      final resumes = _resumes;
      try {
        return await answer.timeout(_answerLimit);
      } on TimeoutException catch (e) {
        if (!_foreground || resumes != _resumes) continue;
        unawaited(_invoke<void>('cancel').catchError((Object _) {}));
        throw _failure('timeout', e);
      }
    }
  }

  static String? _nativeCode(RuntimeException e) =>
      switch (e.cause) { PlatformException(:final code) => code, _ => null };

  static bool _isQuota(RuntimeException e) => _nativeCode(e) == 'quota';

  @override
  Future<Map<String, dynamic>> generateStructured({
    required String modelId,
    required List<Map<String, String>> messages,
    required Map<String, dynamic> schema,
    double temperature = 0.0,
    bool? thinking,
  }) async =>
      (await generateStructuredWithMetadata(
        modelId: modelId,
        messages: messages,
        schema: schema,
        temperature: temperature,
        thinking: thinking,
      ))
          .value;

  @override
  Future<StructuredInferenceResult> generateStructuredWithMetadata({
    required String modelId,
    required List<Map<String, String>> messages,
    required Map<String, dynamic> schema,
    double temperature = 0.0,
    bool? thinking,
  }) async {
    final watch = Stopwatch()..start();
    EvaluatorAttemptTelemetry attempt(String status) {
      final telemetry = EvaluatorAttemptTelemetry(
        mode: EvaluatorExecutionMode.llmJsonSchema,
        resultStatus: status,
        durationMs: watch.elapsedMilliseconds,
      );
      watch.reset();
      return telemetry;
    }

    try {
      final value = await _structured(modelId, messages, temperature);
      return StructuredInferenceResult(
        value: value,
        mode: EvaluatorExecutionMode.llmJsonSchema,
        attempts: [attempt('success')],
      );
    } on RuntimeException catch (e) {
      if (modelId != nanoModelId || !_isQuota(e) || _status?.e4bReady != true) {
        rethrow;
      }
      final refused = attempt('quota');
      final value = await _structured(e4bModelId, messages, temperature);
      return StructuredInferenceResult(
        value: value,
        mode: EvaluatorExecutionMode.llmJsonSchema,
        attempts: [refused, attempt('success')],
        actualModelId: e4bModelId,
      );
    }
  }

  Future<Map<String, dynamic>> _structured(
    String modelId,
    List<Map<String, String>> messages,
    double temperature,
  ) async {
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
      'cancelled' => const RuntimeFailure(
          code: RuntimeFailureCode.cancelled,
          message: 'Risposta annullata.',
        ),
      'timeout' => const RuntimeFailure(
          code: RuntimeFailureCode.timeout,
          message: 'Il motore del telefono non ha risposto in tempo.',
          recoverable: true,
          suggestedAction: RuntimeRecoveryAction.retryRequest,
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
