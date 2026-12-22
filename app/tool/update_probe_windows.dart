// Avvia l'app desktop vera con aggiornamenti serviti dal PC, per provarli su
// Windows. Da app/, una volta per ciascuna delle due versioni:
//
// flutter build windows --release -t tool/update_probe_windows.dart
//   --build-name=0.91.1
//   --dart-define=AURA_APP_VERSION=0.91.1
//   --dart-define=AURA_GIT_COMMIT=<commit di 40 cifre>
//   --dart-define=AURA_DATASET_SOURCE=developer_evaluation
//   --dart-define=PROBE_PUBLIC_KEY=<chiave pubblica Ed25519, 64 cifre esadecimali>
//
// Le versioni non devono avere suffissi: su -dev e -rc l'installazione automatica è
// disattivata. Il server ascolta su 127.0.0.1:8765. Come in produzione, si aggiorna
// da sola solo la copia installata. Che cosa preparare: docs/RELEASE_PROCESS.md §8.3.
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:aura_app/src/platform/desktop_app.dart';
import 'package:aura_app/src/platform/windows/windows_update_installer.dart';
import 'package:aura_core/aura_offline.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'update_probe_common.dart';

/// Chiave pubblica usa e getta della prova: 64 cifre esadecimali.
const _publicKeyHex = String.fromEnvironment('PROBE_PUBLIC_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final verifier = probeVerifier(_publicKeyHex);
  runApp(
    createDesktopApp(
      updateChecker: UpdateChecker(
        transport: const ProbeTransport(),
        verifier: verifier,
      ),
      updateVerifier: verifier,
      // `null` se la copia non è installata: `createDesktopApp` ricade allora
      // su quello di produzione, che per la stessa copia non c'è.
      updateInstaller: _probeInstaller(),
    ),
  );
}

/// Come [WindowsUpdateInstaller.forThisCopy], con il magazzino che scarica dal
/// server della prova.
WindowsUpdateInstaller? _probeInstaller() {
  final installDirectory = File(Platform.resolvedExecutable).parent.path;
  final localData = Platform.environment['LOCALAPPDATA'];
  if (localData == null ||
      localData.isEmpty ||
      !WindowsUpdateInstaller.isInstalledCopy(installDirectory)) {
    return null;
  }
  final updates = [localData, 'AURA', 'updates'].join(Platform.pathSeparator);
  return WindowsUpdateInstaller(
    store: UpdatePackageStore(
      directory: '$updates${Platform.pathSeparator}package',
      client: ProbeClient(),
    ),
    updatesDirectory: updates,
    installDirectory: installDirectory,
    requestExit: () async {
      await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
    },
  );
}
