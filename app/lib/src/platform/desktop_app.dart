import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:aura_core/aura_offline.dart';
import 'package:flutter/services.dart';

import '../../main.dart';
import '../state_management/game_controller_notifier.dart';
import '../updates/update_install_controller.dart';
import '../updates/update_installer.dart';
import 'windows/windows_update_installer.dart';

/// Composition root desktop.
///
/// [updateChecker], [updateVerifier] e [updateInstaller] sostituiscono la sorgente e
/// l'installazione degli aggiornamenti: servono a provarli senza una versione pubblicata.
/// Senza [updateInstaller] si aggiorna da sola solo la copia installata su Windows.
AuraApp createDesktopApp({
  UpdateChecker? updateChecker,
  UpdateManifestVerifier? updateVerifier,
  UpdateInstaller? updateInstaller,
}) {
  final verifier = updateVerifier ??
      UpdateManifestVerifier(trustStore: BundledCatalogTrustStore());
  UpdateInstallController? updateInstall;
  final notifier = GameControllerNotifier(
    initialState: GameState.initial(
      sessionId: 'app-session-${DateTime.now().millisecondsSinceEpoch}',
      aiIdentityId: 'panopticon',
      targetObjectiveId: 'containment_grid_override',
    ),
    // Qui il notifier è ancora vivo: la regia lo ascolta.
    onDispose: () async => updateInstall?.dispose(),
    updateChecker: updateChecker ??
        UpdateChecker(transport: IoUpdateHttpTransport(), verifier: verifier),
    updateVerifier: verifier,
  );
  final installer = updateInstaller ??
      (Platform.isWindows
          ? WindowsUpdateInstaller.forThisCopy(
              requestExit: _requestExit,
              isClosing: () => notifier.isClosing,
            )
          : null);
  if (installer != null) {
    updateInstall =
        UpdateInstallController(notifier: notifier, installer: installer);
  }
  return AuraApp(notifier: notifier, updateInstall: updateInstall);
}

/// Chiude l'app come dal menu: passa da `didRequestAppExit`, quindi dal
/// coordinatore dello spegnimento.
Future<void> _requestExit() async {
  await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
}
