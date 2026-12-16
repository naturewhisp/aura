import 'package:aura_app/src/platform/android/android_inference_bridge.dart';
import 'package:aura_app/src/platform/android/android_model_manager.dart';
import 'package:aura_app/src/platform/android/android_setup_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('aura/model');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Map<String, Object?> status;
  late String nano;
  String? failure;

  setUp(() {
    calls = [];
    nano = 'available';
    failure = null;
    status = {
      'androidVersion': '17',
      'ramBytes': 16 * 1073741824,
      'freeBytes': 100000000000,
      'hasOpenCl': true,
      'metered': false,
      'present': false,
      'bytes': 0,
      'phase': 'idle',
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'status':
          return status;
        case 'nanoStatus':
          return nano;
        case 'import' || 'deleteOriginal':
          return true;
      }
      if (failure != null) throw PlatformException(code: failure!);
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  List<MethodCall> of(String method) =>
      calls.where((c) => c.method == method).toList();

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<List<AndroidEngineMode>> open(
    WidgetTester tester, {
    AndroidEngineMode? mode,
    VoidCallback? onCancel,
  }) async {
    // Schermo stretto come quello di un telefono.
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chosen = <AndroidEngineMode>[];
    await tester.pumpWidget(MaterialApp(
      home: AndroidSetupScreen(
        models: const AndroidModelManager(),
        initialMode: mode,
        onComplete: chosen.add,
        onCancel: onCancel,
      ),
    ));
    await settle(tester);
    return chosen;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settle(tester);
  }

  bool enabled(WidgetTester tester, String label) =>
      tester
          .widget<OutlinedButton>(find.ancestor(
              of: find.text(label), matching: find.byType(OutlinedButton)))
          .onPressed !=
      null;

  testWidgets('non scarica nulla senza il consenso informato', (tester) async {
    await open(tester);
    expect(enabled(tester, 'AVVIA A.U.R.A.'), isFalse);
    await tap(tester, 'SCARICA');
    expect(find.textContaining('gemma-4-E4B-it.litertlm'), findsOneWidget);
    expect(find.textContaining('Hugging Face'), findsOneWidget);
    expect(find.textContaining('3,5 GB su 3,5 GB'), findsOneWidget);
    await tap(tester, 'ANNULLA');
    expect(of('download'), isEmpty);

    await tap(tester, 'SCARICA');
    await tester.tap(find.widgetWithText(TextButton, 'SCARICA'));
    await settle(tester);
    final call = of('download').single;
    expect(call.arguments['allowMetered'], isFalse);
    expect(call.arguments['sha256'], AndroidModelSpec.sha256);
    expect(call.arguments['url'], contains(AndroidModelSpec.revision));
  });

  testWidgets('sui dati mobili serve una scelta esplicita', (tester) async {
    status['metered'] = true;
    await open(tester);
    await tap(tester, 'SCARICA');
    expect(find.textContaining('rete a consumo'), findsOneWidget);
    await tap(tester, 'ASPETTA IL WI-FI');
    await tap(tester, 'SCARICA');
    await tap(tester, 'USA I DATI MOBILI');
    expect(
        of('download').map((c) => c.arguments['allowMetered']), [false, true]);
  });

  testWidgets('spazio insufficiente: spiega quanto manca', (tester) async {
    status['freeBytes'] = 5000000000;
    await open(tester);
    expect(find.textContaining('libera ancora 1,0 GB'), findsOneWidget);
    expect(enabled(tester, 'SCARICA'), isFalse);
    expect(enabled(tester, 'IMPORTA UN FILE'), isFalse);
  });

  testWidgets('durante il download mostra l\'avanzamento e la pausa',
      (tester) async {
    status.addAll({'phase': 'downloading', 'bytes': 1743020032});
    await open(tester);
    expect(find.textContaining('Download: 50%'), findsOneWidget);
    expect(enabled(tester, 'AVVIA A.U.R.A.'), isFalse);
    await tap(tester, 'PAUSA');
    expect(of('pause'), hasLength(1));
    status['phase'] = 'idle';
    await settle(tester);
    expect(find.text('RIPRENDI IL DOWNLOAD'), findsOneWidget);
  });

  testWidgets('con il modello presente parte il motore consigliato',
      (tester) async {
    status['present'] = true;
    final chosen = await open(tester);
    await tap(tester, 'AVVIA A.U.R.A.');
    expect(chosen, [AndroidEngineMode.standard]);
  });

  testWidgets('la modalità veloce si avvia senza modello', (tester) async {
    final chosen = await open(tester);
    await tap(tester, '( ) SOLO GEMINI NANO');
    await tap(tester, 'AVVIA A.U.R.A.');
    expect(chosen, [AndroidEngineMode.nanoOnly]);
  });

  testWidgets('senza GPU e senza Nano non si avvia', (tester) async {
    status['hasOpenCl'] = false;
    nano = 'unavailable';
    await open(tester);
    expect(enabled(tester, 'AVVIA A.U.R.A.'), isFalse);
    expect(find.textContaining('non ha né una GPU adatta'), findsOneWidget);
  });

  testWidgets('Nano da scaricare: lo chiede ad Android e intanto vale E4B',
      (tester) async {
    nano = 'downloadable';
    status['present'] = true;
    final chosen = await open(tester);
    await tap(tester, 'CHIEDI AD ANDROID DI SCARICARLO');
    expect(of('downloadNano'), hasLength(1));
    await tap(tester, 'AVVIA A.U.R.A.');
    expect(chosen, [AndroidEngineMode.standard]);
  });

  testWidgets('eliminando il modello in uso non si torna al menu',
      (tester) async {
    status['present'] = true;
    await open(tester, mode: AndroidEngineMode.standard, onCancel: () {});
    expect(find.text('INDIETRO'), findsOneWidget);
    await tap(tester, 'ELIMINA IL MODELLO');
    await tap(tester, 'ANNULLA');
    expect(of('delete'), isEmpty);
    await tap(tester, 'ELIMINA IL MODELLO');
    status['present'] = false;
    await tap(tester, 'ELIMINA');
    expect(of('delete'), hasLength(1));
    expect(find.text('INDIETRO'), findsNothing);
  });

  testWidgets('verifica fallita: lo dice con parole chiare', (tester) async {
    status['present'] = true;
    failure = 'modelCorrupt';
    await open(tester);
    await tap(tester, 'VERIFICA IL FILE');
    expect(find.textContaining('incompleto o alterato'), findsOneWidget);
  });

  testWidgets('dopo l\'importazione propone di eliminare l\'originale',
      (tester) async {
    await open(tester);
    await tap(tester, 'IMPORTA UN FILE');
    expect(of('import'), hasLength(1));
    status.addAll({'present': true, 'canDeleteOriginal': true});
    await settle(tester);
    await tap(tester, 'ELIMINA IL FILE ORIGINALE');
    expect(of('deleteOriginal'), isEmpty);
    await tap(tester, 'ELIMINA');
    expect(of('deleteOriginal'), hasLength(1));
    expect(find.text('File originale eliminato.'), findsOneWidget);
  });
}
