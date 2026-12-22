import 'package:aura_app/src/platform/android/android_update_installer.dart';
import 'package:aura_app/src/updates/update_installer.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('aura/update');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const installer = AndroidUpdateInstaller();
  final package = UpdatePackage(
    platform: UpdatePackagePlatform.android,
    fileName: 'AURA-0.8.0.apk',
    sizeBytes: 1000,
    sha256: 'ab' * 32,
  );
  final file = {
    'fileName': 'AURA-0.8.0.apk',
    'sizeBytes': 1000,
    'sha256': 'ab' * 32,
  };
  late List<MethodCall> calls;

  void answer(Object? Function(MethodCall call) reply) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return reply(call);
    });
  }

  setUp(() => calls = []);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('nomi dei metodi e argomenti esatti', () async {
    answer((call) => switch (call.method) {
          'canInstall' => true,
          'status' => {'phase': 'downloading', 'bytes': 42, 'error': null},
          _ => null,
        });

    expect(installer.platform, UpdatePackagePlatform.android);
    expect(await installer.canInstall(), isTrue);
    await installer.requestPermission();
    expect(
      await installer.status(package),
      const UpdateInstallStatus(
          phase: UpdateInstallPhase.downloading, bytes: 42),
    );
    await installer.download(Uri.parse('https://example.test/a.apk'), package);
    await installer.cancelDownload();
    await installer.install(package);
    await installer.discard();
    await installer.discard(keepFileName: 'AURA-0.8.0.apk');

    expect(
        [for (final call in calls) (call.method, call.arguments)],
        [
          ('canInstall', null),
          ('requestPermission', null),
          ('status', equals(file)),
          ('download', equals({'url': 'https://example.test/a.apk', ...file})),
          ('cancelDownload', null),
          ('install', equals(file)),
          ('discard', equals({'keepFileName': null})),
          ('discard', equals({'keepFileName': 'AURA-0.8.0.apk'})),
        ]
            .map((e) => isA<(String, Object?)>()
                .having((c) => c.$1, 'metodo', e.$1)
                .having((c) => c.$2, 'argomenti', e.$2))
            .toList());
  });

  test('tutte le fasi del canale; fase sconosciuta o risposta vuota → idle',
      () async {
    Object? reply;
    answer((_) => reply);
    for (final phase in UpdateInstallPhase.values) {
      reply = {'phase': phase.name, 'bytes': 1, 'error': null};
      expect((await installer.status(package)).phase, phase);
    }
    reply = {'phase': 'nuova', 'bytes': 7};
    expect((await installer.status(package)).phase, UpdateInstallPhase.idle);
    reply = null;
    expect(await installer.status(package), UpdateInstallStatus.idle);
    reply = {'phase': 'failed', 'error': 'noSpace', 'missingBytes': 5};
    expect((await installer.status(package)).missingBytes, 5);
  });

  test('motivo dell\'attesa; uno sconosciuto vale come nessuno', () async {
    Object? reason;
    answer((_) => {'phase': 'waiting', 'bytes': 1, 'waitsFor': reason});
    for (final (value, expected) in [
      ('model', UpdateWait.model),
      ('wifi', UpdateWait.wifi),
      ('altro', null),
      (null, null),
    ]) {
      reason = value;
      expect((await installer.status(package)).waitsFor, expected);
    }
  });

  test('comandi: solo UpdateInstallerException, con il solo codice', () async {
    answer((_) => throw PlatformException(code: 'busy', message: 'dettagli'));
    final busy = throwsA(isA<UpdateInstallerException>()
        .having((e) => e.code, 'code', 'busy')
        .having((e) => '$e', 'testo', isNot(contains('dettagli'))));
    await expectLater(
        installer.download(Uri.parse('https://example.test/a'), package), busy);
    await expectLater(installer.install(package), busy);
    await expectLater(installer.discard(), busy);
    await expectLater(installer.cancelDownload(), busy);
    await expectLater(installer.canInstall(), busy);
    // Una lettura fallita non è un aggiornamento fallito.
    await expectLater(installer.status(package), busy);
    await expectLater(installer.requestPermission(), busy);
  });

  test('canale assente: codice unavailable', () async {
    final missing = throwsA(isA<UpdateInstallerException>()
        .having((e) => e.code, 'code', UpdateInstallError.unavailable));
    await expectLater(installer.canInstall(), missing);
    await expectLater(installer.status(package), missing);
  });
}
