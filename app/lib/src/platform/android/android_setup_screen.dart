import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../mobile.dart';
import 'android_inference_bridge.dart';
import 'android_model_manager.dart';

const _green = Color(0xFF00FF66);
const _soft = Color(0xFF88FFB0);
const _amber = Color(0xFFFFB000);
const _red = Color(0xFFFF5555);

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
    final left = AndroidModelSpec.sizeBytes - status.bytes;
    final allowMetered = await showDialog<bool>(
      context: context,
      builder: (context) => _ConfirmDialog(
        title: status.bytes > 0 ? 'RIPRENDERE IL DOWNLOAD?' : 'SCARICARE?',
        body: 'File: ${AndroidModelSpec.fileName}\n'
            'Fonte: Hugging Face, ${AndroidModelSpec.repository}\n'
            'Licenza: Apache 2.0\n'
            'Da scaricare: ${_gb(left)} su ${_gb(AndroidModelSpec.sizeBytes)}\n\n'
            '${status.metered ? 'ATTENZIONE: ora sei su una rete a consumo, di solito i dati mobili.' : 'Il download usa solo il Wi-Fi: se cade, aspetta e poi riprende.'}',
        actions: [
          (status.metered ? 'ASPETTA IL WI-FI' : 'SCARICA', false),
          if (status.metered) ('USA I DATI MOBILI', true),
        ],
      ),
    );
    if (allowMetered == null || !mounted) return;
    await _run(() => widget.models.download(allowMetered: allowMetered));
  }

  Future<void> _delete(AndroidModelStatus status) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const _ConfirmDialog(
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
      builder: (_) => const _ConfirmDialog(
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
              const _Line('CONFIGURAZIONE DI A.U.R.A.', size: 17, bold: true),
              const SizedBox(height: 20),
              ..._phone(),
              const SizedBox(height: 24),
              ..._engines(),
              ..._model(),
              if (_message != null) ...[
                const SizedBox(height: 16),
                _Line(_message!, color: _messageIsError ? _red : _amber),
              ],
              const SizedBox(height: 28),
              if (missing != null) ...[
                _Line(missing, color: _amber),
                const SizedBox(height: 8),
              ],
              _Button(
                'AVVIA A.U.R.A.',
                primary: true,
                onPressed: missing != null || _busy
                    ? null
                    : () => widget.onComplete(_selected!),
              ),
              if (canCancel) ...[
                const SizedBox(height: 8),
                _Button('INDIETRO', onPressed: widget.onCancel),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _phone() {
    final status = _status;
    if (status == null) return const [_Line('Controllo del telefono...')];
    final lowRam = status.ramBytes < AndroidModelManager.recommendedRamBytes;
    return [
      const _Title('QUESTO TELEFONO'),
      _Check(true, 'Android ${status.androidVersion}'),
      _Check(
          status.hasOpenCl,
          status.hasOpenCl
              ? 'GPU adatta a Gemma 4 E4B'
              : 'GPU non adatta a Gemma 4 E4B'),
      _Check(
        !lowRam,
        'Memoria ${(status.ramBytes / 1073741824).round()} GB'
        '${lowRam ? ': Gemma 4 E4B potrebbe non avviarsi (provato con 16 GB)' : ''}',
        warning: true,
      ),
      _Check(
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
      _Check(true, 'Spazio libero ${_gb(status.freeBytes)}'),
      if (_nano == NanoStatus.downloadable) ...[
        const SizedBox(height: 8),
        const _Line(
          'Gemini Nano lo scarica e lo aggiorna Android, che ne decide anche la '
          'dimensione. Nel frattempo Gemma 4 E4B può coprire entrambi i ruoli.',
        ),
        const SizedBox(height: 8),
        _Button(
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
      const _Title('MOTORE DI GIOCO'),
      _Choice(
        title: hasNano ? 'GEMINI NANO + GEMMA 4 E4B' : 'GEMMA 4 E4B',
        badge: '★ CONSIGLIATO',
        body: 'Le risposte migliori, circa ${hasNano ? 12 : 15} secondi a '
            'turno. Richiede un file da ${_gb(AndroidModelSpec.sizeBytes)} e '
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
      const _Title('MODELLO GEMMA 4 E4B'),
      if (status.isTransferring) ...[
        _Line(switch (status.phase) {
          ModelPhase.waiting =>
            'In attesa della rete. Già scaricati: $percent%',
          ModelPhase.verifying => 'Controllo del file scaricato...',
          ModelPhase.importing =>
            'Copia e controllo: $percent% (${_gb(status.bytes)} su ${_gb(total)})',
          _ => 'Download: $percent% (${_gb(status.bytes)} su ${_gb(total)})',
        }),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: fraction,
          color: _green,
          backgroundColor: const Color(0xFF003311),
        ),
        if (status.phase != ModelPhase.importing) ...[
          const SizedBox(height: 8),
          const _Line('Puoi uscire: il download continua con una notifica.'),
          const SizedBox(height: 8),
          _Button('PAUSA',
              onPressed: enabled ? () => _run(widget.models.pause) : null),
        ],
      ] else if (status.present) ...[
        _Check(true,
            _busy ? 'Operazione in corso...' : 'Installato: ${_gb(total)}'),
        if (status.canDeleteOriginal) ...[
          const SizedBox(height: 8),
          const _Line('Il file che hai importato occupa altri 3,5 GB.'),
          const SizedBox(height: 8),
          _Button('ELIMINA IL FILE ORIGINALE',
              onPressed: enabled ? _deleteOriginal : null),
        ],
        const SizedBox(height: 8),
        _Button('VERIFICA IL FILE',
            onPressed: enabled
                ? () => _run(widget.models.verify, done: 'Il file è integro.')
                : null),
        const SizedBox(height: 8),
        _Button('ELIMINA IL MODELLO',
            onPressed: enabled ? () => _delete(status) : null),
      ] else ...[
        if (status.phase == ModelPhase.failed)
          _Line(AndroidModelManager.errorMessage(status.error), color: _red),
        if (status.bytes > 0)
          _Line('In pausa: già scaricato il $percent%.')
        else
          const _Line('Scaricalo, oppure importa il file se lo hai già sul '
              'telefono.'),
        const SizedBox(height: 8),
        if (status.missingBytes > 0) ...[
          _Line(
              'Servono 6 GB liberi: libera ancora ${_gb(status.missingBytes)}.',
              color: _red),
          const SizedBox(height: 8),
        ],
        _Button(status.bytes > 0 ? 'RIPRENDI IL DOWNLOAD' : 'SCARICA',
            onPressed: enabled && status.missingBytes == 0
                ? () => _download(status)
                : null),
        const SizedBox(height: 8),
        _Button('IMPORTA UN FILE',
            onPressed: enabled && status.missingBytes == 0
                ? () => _run(widget.models.import)
                : null),
        if (status.bytes > 0) ...[
          const SizedBox(height: 8),
          _Button('ELIMINA LA PARTE SCARICATA',
              onPressed: enabled ? () => _delete(status) : null),
        ],
      ],
    ];
  }
}

/// Dimensione in GB decimali, con la virgola.
String _gb(int bytes) =>
    '${(bytes / 1000000000).toStringAsFixed(1).replaceAll('.', ',')} GB';

class _Line extends StatelessWidget {
  final String text;
  final Color color;
  final double size;
  final bool bold;

  const _Line(this.text,
      {this.color = _soft, this.size = 13, this.bold = false});

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: TextStyle(
          fontFamily: 'monospace',
          color: bold ? _green : color,
          fontSize: size,
          height: 1.4,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
      );
}

class _Title extends StatelessWidget {
  final String text;

  const _Title(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: _Line(text, size: 15, bold: true),
      );
}

/// Riga di controllo: spunta, avviso (il gioco resta possibile) o mancanza.
class _Check extends StatelessWidget {
  final bool ok;
  final String text;
  final bool warning;

  const _Check(this.ok, this.text, {this.warning = false});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: _Line(
          ok ? '[OK] $text' : '[!] $text',
          color: ok ? _soft : (warning ? _amber : _red),
        ),
      );
}

class _Button extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool primary;

  const _Button(this.label, {this.onPressed, this.primary = false});

  @override
  Widget build(BuildContext context) {
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(48),
      foregroundColor: primary ? Colors.black : _green,
      backgroundColor: primary && onPressed != null ? _green : null,
      disabledForegroundColor: const Color(0xFF4D9966),
      side: BorderSide(
          color: onPressed == null ? const Color(0xFF004D1F) : _green),
      shape: const RoundedRectangleBorder(),
      textStyle: const TextStyle(
        fontFamily: 'monospace',
        fontSize: 14,
        fontWeight: FontWeight.bold,
      ),
    );
    return OutlinedButton(
      style: style,
      onPressed: onPressed,
      child: Text(label, textAlign: TextAlign.center),
    );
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
            color: selected ? _green : const Color(0xFF005522),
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
                  _Line('${selected ? '(x)' : '( )'} $title',
                      size: 14, bold: true),
                  const SizedBox(height: 4),
                  _Line(badge, color: _amber, size: 12),
                  const SizedBox(height: 4),
                  _Line(body),
                  if (!enabled) ...[
                    const SizedBox(height: 4),
                    const _Line('Non disponibile su questo telefono ora.',
                        color: _amber),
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

/// Conferma con una o più scelte; «Annulla» restituisce null.
class _ConfirmDialog extends StatelessWidget {
  final String title;
  final String body;
  final List<(String, bool)> actions;

  const _ConfirmDialog({
    required this.title,
    required this.body,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: const Color(0xFF001104),
        shape: const RoundedRectangleBorder(side: BorderSide(color: _green)),
        title: _Line(title, size: 16, bold: true),
        content: SingleChildScrollView(child: _Line(body)),
        actions: [
          for (final (label, value) in actions)
            TextButton(
              onPressed: () => Navigator.pop(context, value),
              child: Text(label),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('ANNULLA'),
          ),
        ],
      );
}
