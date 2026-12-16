import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../mobile.dart';
import 'android_inference_bridge.dart';
import 'android_licenses_screen.dart';
import 'android_model_manager.dart';
import 'android_widgets.dart';

/// Configurazione guidata su Android: telefono, motore, modello, avvio.
class AndroidSetupScreen extends StatefulWidget {
  final AndroidModelManager models;

  /// Motore già scelto, se si torna qui dalle impostazioni.
  final AndroidEngineMode? initialMode;

  final ValueChanged<AndroidEngineMode> onComplete;

  /// Ritorno alle impostazioni; assente al primo avvio.
  final VoidCallback? onCancel;

  const AndroidSetupScreen({
    super.key,
    required this.models,
    required this.onComplete,
    this.initialMode,
    this.onCancel,
  });

  @override
  State<AndroidSetupScreen> createState() => _AndroidSetupScreenState();
}

class _AndroidSetupScreenState extends State<AndroidSetupScreen> {
  static const _pollInterval = Duration(seconds: 1);

  /// Nano cambia stato di rado: si ricontrolla ogni tanto finché non è pronto.
  static const _nanoPollTicks = 5;

  Timer? _timer;
  int _ticks = 0;
  bool _polling = false;
  AndroidModelStatus? _status;
  NanoStatus? _nano;
  AndroidEngineMode? _mode;
  String? _message;
  bool _messageIsError = false;

  /// Verifica o eliminazione in corso.
  bool _busy = false;

  /// Eliminando il modello in uso non resta un motore con cui tornare al menu.
  bool _engineRemoved = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    unawaited(_poll());
    _timer = Timer.periodic(_pollInterval, (_) => unawaited(_poll()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      final status = await widget.models.status();
      if (!mounted) return;
      setState(() => _status = status);
      if (_nano != NanoStatus.available && _ticks % _nanoPollTicks == 0) {
        final nano = await widget.models.nanoStatus();
        if (!mounted) return;
        setState(() => _nano = nano);
      }
      _ticks++;
    } on PlatformException catch (_) {
      // Si riprova al prossimo giro: la schermata mostra l'ultimo stato noto.
    } finally {
      _polling = false;
    }
  }

  /// Scelta effettiva: senza una decisione vale quella consigliata, se possibile.
  AndroidEngineMode? get _selected {
    if (_mode != null) return _mode;
    final status = _status;
    if (status == null || _nano == null) return null;
    if (status.hasOpenCl) return AndroidEngineMode.standard;
    return _nano == NanoStatus.available ? AndroidEngineMode.nanoOnly : null;
  }

  /// Ciò che manca per avviare, oppure null se tutto è pronto.
  String? get _missing {
    final status = _status;
    if (status == null || _nano == null) return 'Controllo del telefono...';
    switch (_selected) {
      case null:
        return 'Questo telefono non ha né una GPU adatta né Gemini Nano pronto.';
      case AndroidEngineMode.nanoOnly:
        return _nano == NanoStatus.available
            ? null
            : 'Gemini Nano non è ancora pronto.';
      case AndroidEngineMode.standard:
        if (!status.hasOpenCl) return 'La GPU di questo telefono non è adatta.';
        if (status.isTransferring) return 'Il modello non è ancora pronto.';
        return status.present ? null : 'Serve il modello Gemma 4 E4B.';
    }
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    String? message = done;
    var failed = false;
    try {
      await action();
    } on PlatformException catch (e) {
      message = AndroidModelManager.errorMessage(e.code);
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
      _messageIsError = failed;
    });
    unawaited(_poll());
  }

  Future<void> _download(AndroidModelStatus status) async {
    final allowMetered =
        await confirmDownload(context, widget.models.file, status);
    if (allowMetered == null || !mounted) return;
    await _run(() => widget.models.download(allowMetered: allowMetered));
  }

  Future<void> _delete(AndroidModelStatus status) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const AndroidConfirmDialog(
        title: 'ELIMINARE IL MODELLO?',
        body: 'Libera lo spazio occupato da Gemma 4 E4B. '
            'Per usarlo di nuovo andrà riscaricato o importato. '
            'Partite e impostazioni restano.',
        actions: [('ELIMINA', true)],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (status.present && widget.initialMode == AndroidEngineMode.standard) {
      _engineRemoved = true;
    }
    await _run(widget.models.delete, done: 'Modello eliminato.');
  }

  Future<void> _deleteOriginal() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const AndroidConfirmDialog(
        title: 'ELIMINARE IL FILE ORIGINALE?',
        body: 'A.U.R.A. ha già la sua copia. Eliminando il file che hai scelto '
            'si liberano 3,5 GB. Non si può annullare.',
        actions: [('ELIMINA', true)],
      ),
    );
    if (confirmed != true || !mounted) return;
    var deleted = false;
    await _run(() async => deleted = await widget.models.deleteOriginal());
    if (!mounted) return;
    setState(() {
      _message = deleted
          ? 'File originale eliminato.'
          : 'Il file originale non si può eliminare da qui.';
      _messageIsError = !deleted;
    });
  }

  @override
  Widget build(BuildContext context) {
    final canCancel = widget.onCancel != null && !_engineRemoved;
    final missing = _missing;
    return MobileBackHandler(
      // Senza un motore pronto non c'è un menu a cui tornare.
      onBack: canCancel ? widget.onCancel! : moveAppToBackground,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const AndroidText('CONFIGURAZIONE DI A.U.R.A.',
                  size: 17, bold: true),
              const SizedBox(height: 20),
              ..._phone(),
              const SizedBox(height: 24),
              ..._engines(),
              ..._model(),
              if (_message != null) ...[
                const SizedBox(height: 16),
                AndroidText(_message!,
                    color: _messageIsError ? androidRed : androidAmber),
              ],
              const SizedBox(height: 28),
              if (missing != null) ...[
                AndroidText(missing, color: androidAmber),
                const SizedBox(height: 8),
              ],
              AndroidButton(
                'AVVIA A.U.R.A.',
                primary: true,
                onPressed: missing != null || _busy
                    ? null
                    : () => widget.onComplete(_selected!),
              ),
              if (canCancel) ...[
                const SizedBox(height: 8),
                AndroidButton('INDIETRO', onPressed: widget.onCancel),
              ],
              const SizedBox(height: 8),
              AndroidButton(
                'PRIVACY E LICENZE',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const AndroidLicensesScreen(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _phone() {
    final status = _status;
    if (status == null) return const [AndroidText('Controllo del telefono...')];
    final lowRam = status.ramBytes < AndroidModelManager.recommendedRamBytes;
    return [
      const AndroidTitle('QUESTO TELEFONO'),
      AndroidCheck(true, 'Android ${status.androidVersion}'),
      AndroidCheck(
          status.hasOpenCl,
          status.hasOpenCl
              ? 'GPU adatta a Gemma 4 E4B'
              : 'GPU non adatta a Gemma 4 E4B'),
      AndroidCheck(
        !lowRam,
        'Memoria ${(status.ramBytes / 1073741824).round()} GB'
        '${lowRam ? ': Gemma 4 E4B potrebbe non avviarsi (provato con 16 GB)' : ''}',
        warning: true,
      ),
      AndroidCheck(
        _nano == NanoStatus.available,
        switch (_nano) {
          null => 'Gemini Nano: controllo...',
          NanoStatus.available => 'Gemini Nano pronto',
          NanoStatus.downloadable =>
            'Gemini Nano: disponibile, ancora da scaricare',
          NanoStatus.downloading => 'Gemini Nano: download in corso',
          NanoStatus.unavailable => 'Gemini Nano non disponibile',
        },
        warning: true,
      ),
      AndroidCheck(true, 'Spazio libero ${formatSize(status.freeBytes)}'),
      if (_nano == NanoStatus.downloadable) ...[
        const SizedBox(height: 8),
        const AndroidText(
          'Gemini Nano lo scarica e lo aggiorna Android, che ne decide anche la '
          'dimensione. Nel frattempo Gemma 4 E4B può coprire entrambi i ruoli.',
        ),
        const SizedBox(height: 8),
        AndroidButton(
          'CHIEDI AD ANDROID DI SCARICARLO',
          onPressed: _busy
              ? null
              : () => _run(() async {
                    await widget.models.downloadNano();
                    _ticks = 0;
                  }, done: 'Richiesta inviata ad Android.'),
        ),
      ],
    ];
  }

  List<Widget> _engines() {
    final status = _status;
    if (status == null) return const [];
    final hasNano = _nano == NanoStatus.available;
    return [
      const AndroidTitle('MOTORE DI GIOCO'),
      _Choice(
        title: hasNano ? 'GEMINI NANO + GEMMA 4 E4B' : 'GEMMA 4 E4B',
        badge: '★ CONSIGLIATO',
        body: 'Le risposte migliori, circa ${hasNano ? 12 : 15} secondi a '
            'turno. Richiede un file da ${formatSize(AndroidModelSpec.sizeBytes)} e '
            '6 GB liberi.',
        selected: _selected == AndroidEngineMode.standard,
        onTap: status.hasOpenCl
            ? () => setState(() => _mode = AndroidEngineMode.standard)
            : null,
      ),
      const SizedBox(height: 8),
      _Choice(
        title: 'SOLO GEMINI NANO',
        badge: 'MODALITÀ VELOCE',
        body: 'Risposte meno curate, circa 5 secondi a turno. '
            'Nessun file da scaricare.',
        selected: _selected == AndroidEngineMode.nanoOnly,
        onTap: hasNano
            ? () => setState(() => _mode = AndroidEngineMode.nanoOnly)
            : null,
      ),
    ];
  }

  List<Widget> _model() {
    final status = _status;
    if (status == null) return const [];
    final inUse = status.present || status.bytes > 0 || status.isTransferring;
    if (_selected != AndroidEngineMode.standard && !inUse) return const [];
    const total = AndroidModelSpec.sizeBytes;
    final fraction = (status.bytes / total).clamp(0.0, 1.0).toDouble();
    final percent = (fraction * 100).floor();
    final enabled = !_busy;
    return [
      const SizedBox(height: 24),
      const AndroidTitle('MODELLO GEMMA 4 E4B'),
      if (status.isTransferring) ...[
        AndroidText(switch (status.phase) {
          ModelPhase.waiting =>
            'In attesa della rete. Già scaricati: $percent%',
          ModelPhase.verifying => 'Controllo del file scaricato...',
          ModelPhase.importing =>
            'Copia e controllo: $percent% (${formatSize(status.bytes)} su ${formatSize(total)})',
          _ =>
            'Download: $percent% (${formatSize(status.bytes)} su ${formatSize(total)})',
        }),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: fraction,
          color: androidGreen,
          backgroundColor: const Color(0xFF003311),
        ),
        if (status.phase != ModelPhase.importing) ...[
          const SizedBox(height: 8),
          const AndroidText(
              'Puoi uscire: il download continua con una notifica.'),
          const SizedBox(height: 8),
          AndroidButton('PAUSA',
              onPressed: enabled ? () => _run(widget.models.pause) : null),
        ],
      ] else if (status.present) ...[
        AndroidCheck(
            true,
            _busy
                ? 'Operazione in corso...'
                : 'Installato: ${formatSize(total)}'),
        if (status.canDeleteOriginal) ...[
          const SizedBox(height: 8),
          const AndroidText('Il file che hai importato occupa altri 3,5 GB.'),
          const SizedBox(height: 8),
          AndroidButton('ELIMINA IL FILE ORIGINALE',
              onPressed: enabled ? _deleteOriginal : null),
        ],
        const SizedBox(height: 8),
        AndroidButton('VERIFICA IL FILE',
            onPressed: enabled
                ? () => _run(widget.models.verify, done: 'Il file è integro.')
                : null),
        const SizedBox(height: 8),
        AndroidButton('ELIMINA IL MODELLO',
            onPressed: enabled ? () => _delete(status) : null),
      ] else ...[
        if (status.phase == ModelPhase.failed)
          AndroidText(AndroidModelManager.errorMessage(status.error),
              color: androidRed),
        if (status.bytes > 0)
          AndroidText('In pausa: già scaricato il $percent%.')
        else
          const AndroidText(
              'Scaricalo, oppure importa il file se lo hai già sul '
              'telefono.'),
        const SizedBox(height: 8),
        if (status.missingBytes > 0) ...[
          AndroidText(
              'Servono 6 GB liberi: libera ancora ${formatSize(status.missingBytes)}.',
              color: androidRed),
          const SizedBox(height: 8),
        ],
        AndroidButton(status.bytes > 0 ? 'RIPRENDI IL DOWNLOAD' : 'SCARICA',
            onPressed: enabled && status.missingBytes == 0
                ? () => _download(status)
                : null),
        const SizedBox(height: 8),
        AndroidButton('IMPORTA UN FILE',
            onPressed: enabled && status.missingBytes == 0
                ? () => _run(widget.models.import)
                : null),
        if (status.bytes > 0) ...[
          const SizedBox(height: 8),
          AndroidButton('ELIMINA LA PARTE SCARICATA',
              onPressed: enabled ? () => _delete(status) : null),
        ],
      ],
    ];
  }
}

class _Choice extends StatelessWidget {
  final String title;
  final String badge;
  final String body;
  final bool selected;
  final VoidCallback? onTap;

  const _Choice({
    required this.title,
    required this.badge,
    required this.body,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      child: Material(
        color: selected ? const Color(0xFF002B10) : const Color(0xFF001104),
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: selected ? androidGreen : const Color(0xFF005522),
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Opacity(
            opacity: enabled ? 1 : 0.5,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AndroidText('${selected ? '(x)' : '( )'} $title',
                      size: 14, bold: true),
                  const SizedBox(height: 4),
                  AndroidText(badge, color: androidAmber, size: 12),
                  const SizedBox(height: 4),
                  AndroidText(body),
                  if (!enabled) ...[
                    const SizedBox(height: 4),
                    const AndroidText('Non disponibile su questo telefono ora.',
                        color: androidAmber),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
