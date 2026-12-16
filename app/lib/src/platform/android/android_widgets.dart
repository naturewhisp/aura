import 'package:flutter/material.dart';

import 'android_model_manager.dart';

const androidGreen = Color(0xFF00FF66);
const androidSoft = Color(0xFF88FFB0);
const androidAmber = Color(0xFFFFB000);
const androidRed = Color(0xFFFF5555);

/// Dimensione con la virgola: GB decimali, oppure MB sotto il gigabyte.
String formatSize(int bytes) => bytes < 1000000000
    ? '${(bytes / 1000000).round()} MB'
    : '${(bytes / 1000000000).toStringAsFixed(1).replaceAll('.', ',')} GB';

/// Chiede il consenso al download di [file]: null se l'utente rinuncia, altrimenti
/// se si possono usare anche i dati mobili.
Future<bool?> confirmDownload(
    BuildContext context, AndroidDownload file, AndroidModelStatus status) {
  final left = file.sizeBytes - status.bytes;
  return showDialog<bool>(
    context: context,
    builder: (context) => AndroidConfirmDialog(
      title: status.bytes > 0 ? 'RIPRENDERE IL DOWNLOAD?' : 'SCARICARE?',
      body: 'File: ${file.fileName}\n'
          'Fonte: Hugging Face, ${file.repository}\n'
          'Licenza: Apache 2.0\n'
          'Da scaricare: ${formatSize(left)} su ${formatSize(file.sizeBytes)}\n\n'
          '${status.metered ? 'ATTENZIONE: ora sei su una rete a consumo, di solito i dati mobili.' : 'Il download usa solo il Wi-Fi: se cade, aspetta e poi riprende.'}',
      actions: [
        (status.metered ? 'ASPETTA IL WI-FI' : 'SCARICA', false),
        if (status.metered) ('USA I DATI MOBILI', true),
      ],
    ),
  );
}

class AndroidText extends StatelessWidget {
  final String text;
  final Color color;
  final double size;
  final bool bold;

  const AndroidText(this.text,
      {super.key, this.color = androidSoft, this.size = 13, this.bold = false});

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: TextStyle(
          fontFamily: 'monospace',
          color: bold ? androidGreen : color,
          fontSize: size,
          height: 1.4,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
      );
}

class AndroidTitle extends StatelessWidget {
  final String text;

  const AndroidTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: AndroidText(text, size: 15, bold: true),
      );
}

/// Riga di controllo: spunta, avviso (il gioco resta possibile) o mancanza.
class AndroidCheck extends StatelessWidget {
  final bool ok;
  final String text;
  final bool warning;

  const AndroidCheck(this.ok, this.text, {super.key, this.warning = false});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: AndroidText(
          ok ? '[OK] $text' : '[!] $text',
          color: ok ? androidSoft : (warning ? androidAmber : androidRed),
        ),
      );
}

class AndroidButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool primary;

  const AndroidButton(this.label,
      {super.key, this.onPressed, this.primary = false});

  @override
  Widget build(BuildContext context) {
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size.fromHeight(48),
      foregroundColor: primary ? Colors.black : androidGreen,
      backgroundColor: primary && onPressed != null ? androidGreen : null,
      disabledForegroundColor: const Color(0xFF4D9966),
      side: BorderSide(
          color: onPressed == null ? const Color(0xFF004D1F) : androidGreen),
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

/// Conferma con una o più scelte; «Annulla» restituisce null.
class AndroidConfirmDialog extends StatelessWidget {
  final String title;
  final String body;
  final List<(String, bool)> actions;

  const AndroidConfirmDialog({
    super.key,
    required this.title,
    required this.body,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: const Color(0xFF001104),
        shape:
            const RoundedRectangleBorder(side: BorderSide(color: androidGreen)),
        title: AndroidText(title, size: 16, bold: true),
        content: SingleChildScrollView(child: AndroidText(body)),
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
