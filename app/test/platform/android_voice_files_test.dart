import 'package:aura_app/src/platform/android/android_model_manager.dart';
import 'package:aura_app/src/platform/android/android_voice_files.dart';
import 'package:aura_app/src/speech/voice_service.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoPlayback implements VoicePlaybackBackend {
  @override
  Future<void> play(Uint8List wav) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('aura/model');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Map<String, Object?> status;
  late VoiceService voice;
  String? failure;

  setUp(() {
    calls = [];
    failure = null;
    status = {
      'freeBytes': 100000000000,
      'metered': false,
      'present': false,
      'bytes': 0,
      'phase': 'idle',
    };
    voice = VoiceService(
      engine: SilentSpeechEngine(),
      playback: _NoPlayback(),
      profile: VoiceProfile(identityId: 'panopticon', voiceFile: 'v.bin'),
      isAllowed: () => true,
      setDucked: (_) async {},
      assetsAvailable: false,
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'status') return status;
      if (failure != null) throw PlatformException(code: failure!);
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AndroidVoiceFiles(
          files: const AndroidModelManager(file: AndroidDownload.voice),
          voice: voice,
        ),
      ),
    ));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settle(tester);
  }

  testWidgets('scarica solo dopo il consenso, con il file giusto',
      (tester) async {
    await open(tester);
    expect(find.textContaining('326 MB'), findsOneWidget);
    await tap(tester, 'SCARICA LA VOCE');
    expect(find.textContaining('onnx-community/Kokoro'), findsOneWidget);
    await tap(tester, 'ANNULLA');
    expect(calls.where((c) => c.method == 'download'), isEmpty);

    await tap(tester, 'SCARICA LA VOCE');
    await tap(tester, 'SCARICA');
    final args =
        calls.singleWhere((c) => c.method == 'download').arguments as Map;
    expect(args['sha256'], AndroidDownload.voice.sha256);
    expect(args['url'], endsWith('/onnx/model.onnx'));
    expect(args['allowMetered'], isFalse);
  });

  testWidgets('a download finito la voce diventa disponibile; eliminandola no',
      (tester) async {
    status['phase'] = 'downloading';
    status['bytes'] = 162766116;
    await open(tester);
    expect(find.textContaining('50%'), findsOneWidget);
    expect(voice.isAvailable, isFalse);

    status
      ..['phase'] = 'idle'
      ..['bytes'] = 0
      ..['present'] = true;
    await settle(tester);
    expect(voice.isAvailable, isTrue);

    await tap(tester, 'ELIMINA IL FILE DELLA VOCE');
    expect(voice.isAvailable, isTrue);
    await tap(tester, 'ELIMINA');
    expect(voice.isAvailable, isFalse);
    expect(calls.where((c) => c.method == 'delete'), hasLength(1));
  });

  testWidgets('spazio insufficiente e altro download in corso', (tester) async {
    status['freeBytes'] = 100000000;
    await open(tester);
    expect(find.textContaining('libera ancora 300 MB'), findsOneWidget);
    expect(find.text('SCARICA LA VOCE'), findsNothing);

    status['freeBytes'] = 1000000000;
    failure = 'busy';
    await settle(tester);
    await tap(tester, 'SCARICA LA VOCE');
    await tap(tester, 'SCARICA');
    expect(find.textContaining('un altro download'), findsOneWidget);
  });
}
