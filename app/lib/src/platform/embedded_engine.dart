import 'package:flutter/widgets.dart';

import '../speech/voice_service.dart';
import '../state_management/game_controller_notifier.dart';

/// Condizioni del dispositivo che cambiano durante la partita.
final class DeviceConditions extends ChangeNotifier {
  bool _overheated = false;
  String? _quotaNotice;

  /// Il dispositivo è caldo: gli effetti grafici vanno ridotti.
  bool get overheated => _overheated;

  set overheated(bool value) {
    if (_overheated == value) return;
    _overheated = value;
    notifyListeners();
  }

  /// Avviso sulla quota del motore esaurita, o null se risponde regolarmente.
  set quotaNotice(String? value) {
    if (_quotaNotice == value) return;
    _quotaNotice = value;
    notifyListeners();
  }

  /// Avvisi da mostrare in partita.
  List<String> get notices => [
        if (_overheated)
          'Telefono caldo: effetti grafici ridotti finché non si raffredda.',
        if (_quotaNotice case final notice?) notice,
      ];
}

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

  /// Calore e quota del motore, se il dispositivo li segnala.
  final DeviceConditions? conditions;

  /// Crea la voce dell'IA; null se la piattaforma non ne ha una.
  final Future<VoiceService?> Function({required bool Function() isAllowed})?
      createVoice;

  /// Gestione dei file della voce, mostrata sotto la sua opzione.
  final Widget Function(VoiceService voice)? buildVoiceFiles;

  const EmbeddedEngine({
    required this.label,
    required this.isConfigured,
    required this.initialize,
    required this.buildSetup,
    this.loadingNotice,
    this.conditions,
    this.createVoice,
    this.buildVoiceFiles,
  });
}
