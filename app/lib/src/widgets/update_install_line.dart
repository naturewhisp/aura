import 'package:aura_core/aura_core.dart';
import 'package:flutter/material.dart';

import '../audio/audio_manager.dart';
import '../platform/mobile.dart';
import '../updates/update_install_controller.dart';
import '../updates/update_installer.dart';

typedef _Action = (String label, VoidCallback onTap);

/// Riga del menu con la versione nuova e lo stato della sua installazione.
class UpdateInstallLine extends StatelessWidget {
  final UpdateInstallController controller;

  /// `null` se il controllo è stato spento durante l'installazione: resta solo
  /// la riga che la segnala.
  final String? version;
  final VoidCallback onOpenPage;

  /// Riga con il solo collegamento alla pagina: si mostra finché non c'è nulla
  /// da dire sull'installazione (opzione spenta, stato non ancora noto).
  final Widget fallback;

  const UpdateInstallLine({
    super.key,
    required this.controller,
    required this.version,
    required this.onOpenPage,
    required this.fallback,
  });

  static const _style = TextStyle(
    fontFamily: 'monospace',
    color: Color(0xFFFFB000),
    fontSize: 12.0,
    fontWeight: FontWeight.bold,
  );

  /// Vale anche per la voce e per un'importazione.
  static const _waitsForModel = Text('IN ATTESA DEL MODELLO', style: _style);

  /// Seconda riga del fallimento: solo i motivi su cui l'utente può agire o
  /// che altrimenti non capirebbe.
  String get _reason {
    final status = controller.status;
    final megabytes = (status.missingBytes / 1000000).ceil();
    return switch (status.error) {
      UpdateInstallError.noSpace when megabytes > 0 =>
        '\nSPAZIO INSUFFICIENTE: LIBERA CIRCA $megabytes MB',
      UpdateInstallError.noSpace => '\nSPAZIO INSUFFICIENTE',
      UpdateInstallError.blocked =>
        controller.platform == UpdatePackagePlatform.windowsInstaller
            ? '\nBLOCCATO DA WINDOWS O DALL\'ANTIVIRUS'
            : '\nBLOCCATO DA ANDROID',
      _ => '',
    };
  }

  /// Testo e azioni dello stato attuale; `null` se non c'è nulla da mostrare.
  (Widget, List<_Action>)? _content() {
    const installing = (
      Text('INSTALLAZIONE IN CORSO', style: _style),
      <_Action>[],
    );
    // Prima di tutto: prosegue anche con l'opzione appena spenta.
    if (controller.isInstalling) return installing;
    if (version == null) return null;
    final openPage = ('[APRI PAGINA]', onOpenPage);
    final failed = (
      Text('AGGIORNAMENTO NON INSTALLATO$_reason', style: _style),
      [('[RIPROVA]', controller.installNow), openPage],
    );
    // Prima dello stato: una versione saltata in passato resta `idle`.
    if (controller.canRetry) return failed;
    final waitsForModel = controller.status.waitsFor == UpdateWait.model;
    return switch (controller.status.phase) {
      UpdateInstallPhase.idle => null,
      UpdateInstallPhase.waiting => (
          switch (controller.status.waitsFor) {
            UpdateWait.model => _waitsForModel,
            UpdateWait.wifi => const Text('IN ATTESA DEL WI-FI', style: _style),
            null => const Text('IN ATTESA', style: _style),
          },
          [openPage],
        ),
      UpdateInstallPhase.downloading => (
          Text('DOWNLOAD: ${controller.downloadPercent}%', style: _style),
          [openPage],
        ),
      UpdateInstallPhase.verifying => (
          const Text('CONTROLLO DEL FILE', style: _style),
          const [],
        ),
      UpdateInstallPhase.ready => switch (controller.secondsLeft) {
          null when waitsForModel && !controller.isPostponed => (
              _waitsForModel,
              [('[PIÙ TARDI]', controller.postpone)],
            ),
          null => (
              const Text('PRONTA DA INSTALLARE', style: _style),
              [('[INSTALLA ORA]', controller.installNow)],
            ),
          final seconds => (
              _Countdown(seconds),
              [
                ('[INSTALLA ORA]', controller.installNow),
                ('[PIÙ TARDI]', controller.postpone),
              ],
            ),
        },
      UpdateInstallPhase.installing => installing,
      UpdateInstallPhase.needsConfirmation when waitsForModel => (
          _waitsForModel,
          const [],
        ),
      // Chi ha lasciato la finestra di Android senza rispondere la riapre qui.
      UpdateInstallPhase.needsConfirmation => (
          const Text('ANDROID CHIEDE LA TUA CONFERMA', style: _style),
          [('[RIPRENDI]', controller.installNow)],
        ),
      UpdateInstallPhase.failed => failed,
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final content = _content();
        if (content == null) return fallback;
        final (status, actions) = content;
        return Column(
          key: const Key('update_install_line'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (version != null) ...[
              Text('NUOVA VERSIONE DISPONIBILE: v$version', style: _style),
              const SizedBox(height: 4.0),
            ],
            status,
            if (actions.isNotEmpty)
              Wrap(
                spacing: 12.0,
                children: [for (final action in actions) _buildAction(action)],
              ),
          ],
        );
      },
    );
  }

  Widget _buildAction(_Action action) {
    final (label, onTap) = action;
    final side = isMobileLayout ? kMobileTapSize : 0.0;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: () {
          AudioManager().playClick();
          onTap();
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: side, minHeight: side),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1.0,
            heightFactor: 1.0,
            child: Text(
              label,
              style: _style.copyWith(color: const Color(0xFF00FF66)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Conto alla rovescia. Cambia ogni secondo, ma occupa sempre lo stesso spazio
/// e il lettore di schermo lo annuncia una volta sola: l'etichetta non ha cifre.
class _Countdown extends StatelessWidget {
  final int seconds;

  const _Countdown(this.seconds);

  static const _text = 'A.U.R.A. SI CHIUDE E SI AGGIORNA TRA';

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      label: '$_text POCHI SECONDI',
      child: ExcludeSemantics(
        child: Stack(
          children: [
            // Riserva lo spazio del testo più largo.
            const Opacity(
              opacity: 0.0,
              child: Text('$_text 00 SECONDI', style: UpdateInstallLine._style),
            ),
            Text(
              '$_text $seconds ${seconds == 1 ? 'SECONDO' : 'SECONDI'}',
              style: UpdateInstallLine._style,
            ),
          ],
        ),
      ),
    );
  }
}
