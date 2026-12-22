// Avvia l'app vera con aggiornamenti serviti dal PC, per provarli sul telefono.
// Da app/, una volta per ciascuna delle due versioni (numero da Get-AndroidVersionCode):
//
// flutter build apk --debug --target-platform android-arm64 -t tool/update_probe.dart
//   --build-name=0.91.1 --build-number=910199
//   --dart-define=AURA_APP_VERSION=0.91.1
//   --dart-define=AURA_DATASET_SOURCE=developer_evaluation
//   --dart-define=PROBE_PUBLIC_KEY=<chiave pubblica Ed25519, 64 cifre esadecimali>
//   --dart-define=PROBE_MODEL_FILE=<nome del file finto>
//   --dart-define=PROBE_MODEL_SIZE=<byte>
//   --dart-define=PROBE_MODEL_SHA256=<impronta>
//
// Le versioni non devono avere suffissi: su -dev e -rc l'installazione automatica è
// disattivata. I PROBE_MODEL_* servono solo ai due pulsanti del file finto.
// Il server si raggiunge con `adb reverse tcp:8765 tcp:8765`. Solo in debug: le altre
// build rifiutano il traffico in chiaro. Che cosa preparare: docs/RELEASE_PROCESS.md §8.2.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:aura_app/src/platform/android/android_app.dart';
import 'package:aura_app/src/platform/android/android_update_installer.dart';
import 'package:aura_app/src/updates/update_installer.dart';
import 'package:aura_core/aura_offline.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Chiave pubblica usa e getta della prova: 64 cifre esadecimali.
const _publicKeyHex = String.fromEnvironment('PROBE_PUBLIC_KEY');

/// File finto con cui provare la precedenza di un modello sull'aggiornamento.
const _modelFile = String.fromEnvironment('PROBE_MODEL_FILE');
const _modelSize = int.fromEnvironment('PROBE_MODEL_SIZE');
const _modelSha256 = String.fromEnvironment('PROBE_MODEL_SHA256');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final verifier = probeVerifier(_publicKeyHex);
  final app = await createAndroidApp(
    updateChecker: UpdateChecker(
      transport: const ProbeTransport(),
      verifier: verifier,
    ),
    updateVerifier: verifier,
    updateInstaller: const ProbeInstaller(AndroidUpdateInstaller()),
  );
  runApp(ProbeShell(child: app));
}

/// Stesso percorso sul server della prova: il suo registro mostra così gli
/// indirizzi che l'app ha ricavato davvero.
Uri probeUri(Uri uri) =>
    Uri(scheme: 'http', host: '127.0.0.1', port: 8765, path: uri.path);

/// Si fida di una sola chiave, con il nome di quella di rilascio.
UpdateManifestVerifier probeVerifier(String publicKeyHex) {
  if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(publicKeyHex)) {
    throw StateError('PROBE_PUBLIC_KEY assente o non valida.');
  }
  return UpdateManifestVerifier(
    trustStore: InMemoryCatalogTrustStore.fromKeys([
      CatalogPublicKey(
        keyId: 'aura-catalog-release-2026-01',
        algorithm: 'ed25519-v1',
        rawKeyBytes: Uint8List.fromList([
          for (var i = 0; i < 64; i += 2)
            int.parse(publicKeyHex.substring(i, i + 2), radix: 16),
        ]),
      ),
    ]),
  );
}

/// Quello vero accetta solo https.
final class ProbeTransport implements UpdateHttpTransport {
  const ProbeTransport();

  @override
  Future<List<int>> get(Uri uri, {required int maxBytes}) async {
    final client = HttpClient();
    try {
      return await _read(client, probeUri(uri), maxBytes)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw const UpdateCheckException(UpdateCheckFailure.network);
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<int>> _read(
      HttpClient client, Uri uri, int maxBytes) async {
    final response = await (await client.getUrl(uri)).close();
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) break;
    }
    if (response.statusCode != 200 || bytes.length > maxBytes) {
      throw const HttpException('Risposta non valida');
    }
    return bytes.takeBytes();
  }

  @override
  Future<void> close() async {}
}

/// Cambia solo l'indirizzo da cui si scarica l'APK.
final class ProbeInstaller implements UpdateInstaller {
  final UpdateInstaller _inner;

  const ProbeInstaller(this._inner);

  @override
  UpdatePackagePlatform get platform => _inner.platform;

  @override
  Future<bool> canInstall() => _inner.canInstall();

  @override
  Future<void> requestPermission() => _inner.requestPermission();

  @override
  Future<UpdateInstallStatus> status(UpdatePackage package) =>
      _inner.status(package);

  @override
  Future<void> download(Uri url, UpdatePackage package) =>
      _inner.download(probeUri(url), package);

  @override
  Future<void> cancelDownload() => _inner.cancelDownload();

  @override
  Future<void> install(UpdatePackage package) => _inner.install(package);

  @override
  Future<void> discard({String? keepFileName}) =>
      _inner.discard(keepFileName: keepFileName);
}

/// L'app con due pulsanti per il file finto, a destra nell'intestazione: lì il
/// menu e le impostazioni non hanno nulla da toccare.
class ProbeShell extends StatefulWidget {
  final Widget child;

  const ProbeShell({super.key, required this.child});

  @override
  State<ProbeShell> createState() => _ProbeShellState();
}

class _ProbeShellState extends State<ProbeShell> {
  static const _model = MethodChannel('aura/model');
  static const _busyPhases = {'waiting', 'downloading', 'verifying'};

  Timer? _timer;
  String _phase = '?';
  String _logged = '';
  String _text = '';

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<T?> _call<T>(String method) => _model.invokeMethod<T>(method, {
        'url': '${probeUri(Uri(path: '/probe/$_modelFile'))}',
        'fileName': _modelFile,
        'sizeBytes': _modelSize,
        'sha256': _modelSha256,
        'allowMetered': true,
      });

  Future<void> _refresh() async {
    try {
      final status = await _call<Map<Object?, Object?>>('status');
      if (!mounted) return;
      final bytes = status?['bytes'] as int? ?? 0;
      final present = status?['present'] == true;
      final error = status?['error'];
      final phase = '${status?['phase']}';
      _log('$phase presente=$present errore=$error');
      setState(() {
        _phase = phase;
        _text = 'finto: ${present ? 'presente' : phase} '
            '${bytes ~/ 1000000} MB${error == null ? '' : ' $error'}';
      });
    } on PlatformException catch (error) {
      _log('stato non leggibile (${error.code})');
    }
  }

  /// Nel registro di Android, una riga per cambiamento.
  void _log(String line) {
    if (line == _logged) return;
    _logged = line;
    debugPrint('[PROBE] modello $line');
  }

  Future<void> _run(String method) async {
    var outcome = 'ok';
    try {
      await _call<void>(method);
    } on PlatformException catch (error) {
      outcome = error.code;
    }
    debugPrint('[PROBE] $method: $outcome');
    if (mounted) await _refresh();
  }

  Widget _button(String label, String semantics, VoidCallback onTap) =>
      Semantics(
        button: true,
        label: semantics,
        onTap: onTap,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 48,
            height: 48,
            margin: const EdgeInsets.only(left: 4),
            alignment: Alignment.center,
            color: const Color(0xFF6A1B9A),
            child: Text(label, textAlign: TextAlign.center, style: _style),
          ),
        ),
      );

  static const _style = TextStyle(
    fontSize: 9,
    color: Colors.white,
    fontWeight: FontWeight.bold,
    decoration: TextDecoration.none,
  );

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.viewPaddingOf(context).top;
    final busy = _busyPhases.contains(_phase);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Positioned.fill(child: widget.child),
          Positioned(
            top: top + 2,
            right: 18,
            child: IgnorePointer(
              child:
                  Text(_text, style: _style, textScaler: TextScaler.noScaling),
            ),
          ),
          Positioned(
            top: top + 18,
            right: 18,
            child: MediaQuery.withNoTextScaling(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _button('MOD\nGIÙ', 'PROBE SCARICA MODELLO',
                      () => _run('download')),
                  busy
                      ? _button('MOD\nPAUSA', 'PROBE PAUSA MODELLO',
                          () => _run('pause'))
                      : _button('MOD\nVIA', 'PROBE ELIMINA MODELLO',
                          () => _run('delete')),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
