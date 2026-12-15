import 'package:flutter/widgets.dart';

import '../state_management/game_controller_notifier.dart';

/// Motore che gira dentro l'app, con la propria configurazione guidata.
///
/// È il solo punto in cui avvio, menu e impostazioni conoscono Android: se manca,
/// resta il percorso desktop con `llama-server`.
final class EmbeddedEngine {
  /// Nome del motore scelto, mostrato nell'avvio e nelle impostazioni.
  final String Function() label;

  /// Avviso mostrato durante il caricamento, se il motore scelto è lento a partire.
  final String? Function()? loadingNotice;

  /// Vero se la scelta è già stata fatta e ciò che serve è sul dispositivo.
  final Future<bool> Function() isConfigured;

  /// Carica il motore scelto e lo collega al gioco.
  final Future<ModelInitializationResult> Function() initialize;

  /// Schermata di configurazione; senza `onCancel` non si può tornare indietro.
  final Widget Function({
    required VoidCallback onComplete,
    VoidCallback? onCancel,
  }) buildSetup;

  const EmbeddedEngine({
    required this.label,
    required this.isConfigured,
    required this.initialize,
    required this.buildSetup,
    this.loadingNotice,
  });
}
