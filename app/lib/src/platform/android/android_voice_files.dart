import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../speech/voice_service.dart';
import 'android_model_manager.dart';
import 'android_widgets.dart';

/// Download facoltativo della voce, mostrato nelle impostazioni audio.
class AndroidVoiceFiles extends StatefulWidget {
  final AndroidModelManager files;

  /// Voce da rendere disponibile quando il file arriva.
  final VoiceService voice;

  const AndroidVoiceFiles({
    super.key,
    required this.files,
    required this.voice,
  });

  @override
  State<AndroidVoiceFiles> createState() => _AndroidVoiceFilesState();
}

class _AndroidVoiceFilesState extends State<AndroidVoiceFiles> {
  Timer? _timer;
  bool _polling = false;
  bool _busy = false;
  AndroidModelStatus? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_poll());
    _timer =
        Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_poll()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    if (_polling || _busy) return;
    _polling = true;
    try {
      final status = await widget.files.status();
      if (!mounted || _busy) return;
      if (status.present && !(_status?.present ?? false)) {
        await widget.voice.setAvailable(true);
      }
      if (mounted) setState(() => _status = status);
    } on PlatformException catch (_) {
      // Si riprova al prossimo giro.
    } finally {
      _polling = false;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await action();
    } on PlatformException catch (e) {
      error = AndroidModelManager.errorMessage(e.code);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
    unawaited(_poll());
  }

  Future<void> _download(AndroidModelStatus status) async {
    final allowMetered =
        await confirmDownload(context, widget.files.file, status);
    if (allowMetered == null || !mounted) return;
    await _run(() => widget.files.download(allowMetered: allowMetered));
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AndroidConfirmDialog(
        title: 'ELIMINARE LA VOCE?',
        body: 'Libera ${formatSize(widget.files.file.sizeBytes)}. '
            'Per sentirla di nuovo andrà riscaricata.',
        actions: const [('ELIMINA', true)],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      // Prima si chiude il modello, poi si toglie il file.
      await widget.voice.setAvailable(false);
      await widget.files.delete();
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (status == null) return const SizedBox.shrink();
    final total = widget.files.file.sizeBytes;
    final fraction = (status.bytes / total).clamp(0.0, 1.0).toDouble();
    final percent = (fraction * 100).floor();
    return Padding(
      padding: const EdgeInsets.only(left: 12, right: 12, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (status.isTransferring) ...[
            AndroidText(switch (status.phase) {
              ModelPhase.waiting => 'In attesa della rete: $percent%',
              ModelPhase.verifying => 'Controllo del file scaricato...',
              _ => 'Download della voce: $percent%',
            }),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: fraction,
              color: androidGreen,
              backgroundColor: const Color(0xFF003311),
            ),
            const SizedBox(height: 8),
            AndroidButton('PAUSA',
                onPressed: _busy ? null : () => _run(widget.files.pause)),
          ] else if (status.present)
            AndroidButton('ELIMINA IL FILE DELLA VOCE',
                onPressed: _busy ? null : _delete)
          else ...[
            if (status.phase == ModelPhase.failed && _error == null)
              AndroidText(AndroidModelManager.errorMessage(status.error),
                  color: androidRed),
            AndroidText(status.bytes > 0
                ? 'Download in pausa: $percent%.'
                : 'La voce è facoltativa: serve un file da '
                    '${formatSize(total)}.'),
            const SizedBox(height: 8),
            if (status.missingBytes > 0)
              AndroidText(
                  'Spazio insufficiente: libera ancora '
                  '${formatSize(status.missingBytes)}.',
                  color: androidRed)
            else
              AndroidButton(
                  status.bytes > 0 ? 'RIPRENDI IL DOWNLOAD' : 'SCARICA LA VOCE',
                  onPressed: _busy ? null : () => _download(status)),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 8),
            AndroidText(error, color: androidRed),
          ],
        ],
      ),
    );
  }
}
