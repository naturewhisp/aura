import 'package:flutter/material.dart';

/// Avviso pratico sopra il campo di scrittura: comando errato, partita non
/// salvata, messaggio non inviato. Non è una battuta di PANOPTICON.
class ChannelNoticeLine extends StatelessWidget {
  /// Crea l'avviso con il testo [notice].
  const ChannelNoticeLine({super.key, required this.notice});

  /// Testo per il giocatore, senza dettagli tecnici.
  final String notice;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('channel_notice'),
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12.0, 4.0, 12.0, 8.0),
        padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.9),
          border: Border.all(color: const Color(0xFFFFB000), width: 1.5),
        ),
        child: Text(
          notice,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 13.0,
            height: 1.4,
            color: Color(0xFFFFB000),
          ),
        ),
      ),
    );
  }
}
