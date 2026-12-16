import 'dart:async';

import 'package:aura_app/src/platform/android/android_inference_bridge.dart';
import 'package:aura_core/aura_offline.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('aura/llm');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  void reply(Object? Function(MethodCall call) handler) {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler(call);
    });
  }

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Map<String, Object> status({required bool nano}) =>
      {'nanoReady': nano, 'e4bReady': true, 'contextTokens': 4096};

  const messages = [
    {'role': 'system', 'content': 'regole'},
    {'role': 'user', 'content': 'ciao'},
  ];

  Future<Map<String, dynamic>> structured(String answer) {
    reply((_) => answer);
    return AndroidInferenceBridge().generateStructured(
      modelId: AndroidInferenceBridge.nanoModelId,
      messages: messages,
      schema: const {},
    );
  }

  Matcher failsWith(RuntimeFailureCode code) => throwsA(
      isA<RuntimeException>().having((e) => e.failure.code, 'codice', code));

  group('interruzioni', () {
    PlatformException refused(String code) => PlatformException(code: code);

    Future<String> ask(AndroidInferenceBridge bridge) => bridge.generateText(
        modelId: AndroidInferenceBridge.nanoModelId, messages: messages);

    test('in secondo piano aspetta il ritorno e ripete', () async {
      var away = true;
      reply((_) => away ? throw refused('background') : 'risposta');
      final bridge = AndroidInferenceBridge()..setForeground(false);
      var done = false;
      final answer = ask(bridge).whenComplete(() => done = true);
      await pumpEventQueue();
      expect(done, isFalse);
      expect(calls.length, 1);
      away = false;
      bridge.setForeground(true);
      expect(await answer, 'risposta');
      expect(calls.length, 2);
    });

    testWidgets('appena rientrati riprova finché Nano accetta', (tester) async {
      var refusals = 2;
      reply((_) => refusals-- > 0 ? throw refused('background') : 'risposta');
      String? answer;
      unawaited(ask(AndroidInferenceBridge()).then((value) => answer = value));
      await tester.pump(const Duration(seconds: 1));
      expect(answer, isNull);
      await tester.pump(const Duration(seconds: 1));
      expect(answer, 'risposta');
    });

    testWidgets('il limite di tempo non conta la pausa', (tester) async {
      final pending = Completer<Object?>();
      reply((call) => call.method == 'generate' ? pending.future : null);
      final bridge = AndroidInferenceBridge()..setForeground(false);
      Object? outcome;
      unawaited(ask(bridge).then<void>((value) => outcome = value,
          onError: (Object e) => outcome = e));
      await tester.pump(const Duration(minutes: 10));
      expect(outcome, isNull);
      bridge.setForeground(true);
      await tester.pump(const Duration(minutes: 2));
      expect(outcome, isNull);
      await tester.pump(const Duration(minutes: 2));
      expect((outcome as RuntimeException).failure.code,
          RuntimeFailureCode.timeout);
      expect(calls.last.method, 'cancel');
      pending.complete('tardi');
      await tester.pump();
    });

    test('annullare chiude anche chi aspetta, senza ripetere', () async {
      reply((call) =>
          call.method == 'generate' ? throw refused('background') : null);
      final bridge = AndroidInferenceBridge()..setForeground(false);
      final failed =
          expectLater(ask(bridge), failsWith(RuntimeFailureCode.cancelled));
      await pumpEventQueue();
      bridge.cancelGeneration();
      await failed;
      expect(calls.map((c) => c.method), ['generate', 'cancel']);
    });

    test('una risposta arrivata dopo l\'annullamento è scartata', () async {
      final pending = Completer<Object?>();
      reply((call) => call.method == 'generate' ? pending.future : null);
      final bridge = AndroidInferenceBridge();
      final failed =
          expectLater(ask(bridge), failsWith(RuntimeFailureCode.cancelled));
      await pumpEventQueue();
      bridge.cancelGeneration();
      pending.complete('a metà');
      await failed;
    });

    test('senza risposte in corso non c\'è nulla da annullare', () {
      reply((_) => null);
      AndroidInferenceBridge().cancelGeneration();
      expect(calls, isEmpty);
    });

    test('quota esaurita: valuta E4B e il risultato lo dice', () async {
      var quota = true;
      reply((call) => switch (call.method) {
            'load' => status(nano: true),
            _ => call.arguments['modelId'] == 'gemini-nano' && quota
                ? throw refused('quota')
                : '{"a":1}',
          });
      final notices = <bool>[];
      final bridge = AndroidInferenceBridge()..onNanoQuota = notices.add;
      await bridge.load(modelPath: 'm');
      Future<StructuredInferenceResult> evaluate() =>
          bridge.generateStructuredWithMetadata(
              modelId: 'gemini-nano', messages: messages, schema: const {});
      final replaced = await evaluate();
      expect(replaced.actualModelId, 'gemma-4-e4b-it');
      expect(
          replaced.attempts.map((a) => a.resultStatus), ['quota', 'success']);
      quota = false;
      expect((await evaluate()).actualModelId, isNull);
      expect(notices, [true, false]);
    });

    test('quota esaurita senza E4B: errore, nessun altro modello', () async {
      reply((call) => call.method == 'loadNanoOnly'
          ? {'nanoReady': true, 'e4bReady': false, 'contextTokens': 0}
          : throw refused('quota'));
      final bridge = AndroidInferenceBridge();
      await bridge.loadNanoOnly();
      await expectLater(
          bridge.generateStructured(
              modelId: 'gemini-nano', messages: messages, schema: const {}),
          failsWith(RuntimeFailureCode.generationFailed));
      expect(calls.length, 2);
    });
  });

  test('elenca i modelli solo dopo il caricamento', () async {
    reply((_) => status(nano: true));
    final bridge = AndroidInferenceBridge();
    expect(await bridge.discoverModels(), isEmpty);
    await bridge.load(modelPath: 'm');
    expect(await bridge.discoverModels(), ['gemini-nano', 'gemma-4-e4b-it']);
    expect(calls.single.arguments['sha256'], AndroidModelSpec.sha256);
    expect(calls.single.arguments['sizeBytes'], 3486040064);
  });

  test('senza Nano resta solo E4B', () async {
    reply((_) => status(nano: false));
    final bridge = AndroidInferenceBridge();
    await bridge.load(modelPath: 'm');
    expect(await bridge.discoverModels(), ['gemma-4-e4b-it']);
  });

  test('la modalità veloce offre solo Nano e non cita alcun file', () async {
    reply((_) => {'nanoReady': true, 'e4bReady': false, 'contextTokens': 0});
    final bridge = AndroidInferenceBridge();
    await bridge.loadNanoOnly();
    expect(await bridge.discoverModels(), ['gemini-nano']);
    expect(calls.single.method, 'loadNanoOnly');
    expect(calls.single.arguments, isNull);
  });

  test('un caricamento fallito o lo scaricamento azzerano i modelli', () async {
    var fail = false;
    reply((_) =>
        fail ? throw PlatformException(code: 'gpu') : status(nano: true));
    final bridge = AndroidInferenceBridge();
    await bridge.load(modelPath: 'm');
    fail = true;
    await expectLater(bridge.load(modelPath: 'm'),
        failsWith(RuntimeFailureCode.modelLoadFailed));
    expect(await bridge.discoverModels(), isEmpty);
    fail = false;
    await bridge.load(modelPath: 'm');
    await bridge.unload();
    expect(await bridge.discoverModels(), isEmpty);
  });

  test('legge il JSON anche tra delimitatori o con testo intorno', () async {
    expect(await structured('{"a":1}'), {'a': 1});
    expect(await structured('```json\n{"a":{"b":2}}\n```'), {
      'a': {'b': 2}
    });
    expect(await structured('Ecco: {"a":1} fine'), {'a': 1});
  });

  test('senza JSON leggibile lancia un errore tipizzato', () async {
    for (final answer in ['nessun oggetto', '{"a":', '} {']) {
      await expectLater(structured(answer),
          failsWith(RuntimeFailureCode.malformedStructuredOutput));
    }
  });

  test('inoltra il testo senza modificarlo', () async {
    reply((_) => '<dialogo>Sì.</dialogo>');
    final text = await AndroidInferenceBridge().generateText(
      modelId: AndroidInferenceBridge.e4bModelId,
      messages: messages,
      temperature: 0.7,
      maxTokens: 192,
    );
    expect(text, '<dialogo>Sì.</dialogo>');
    expect(calls.single.method, 'generate');
    expect(calls.single.arguments, {
      'modelId': 'gemma-4-e4b-it',
      'messages': messages,
      'temperature': 0.7,
      'maxTokens': 192,
    });
  });

  test('una risposta vuota è un errore', () async {
    reply((_) => '  ');
    await expectLater(
      AndroidInferenceBridge().generateText(modelId: 'x', messages: messages),
      failsWith(RuntimeFailureCode.generationFailed),
    );
  });

  test('gli errori nativi non espongono dettagli interni', () async {
    reply((_) => throw PlatformException(
        code: 'engine', message: '/data/user/0/segreto.litertlm'));
    await expectLater(
      AndroidInferenceBridge().generateText(modelId: 'x', messages: messages),
      throwsA(isA<RuntimeException>()
          .having(
              (e) => e.failure.message, 'messaggio', isNot(contains('segreto')))
          .having((e) => e.cause, 'causa', isA<PlatformException>())),
    );
  });
}
