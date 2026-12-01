import 'package:aura_core/aura_core.dart';
import 'package:flutter/material.dart';

/// Manuale operativo (TGDD §7.9.4): raccoglie le note operative già viste in
/// partita. Le note non ancora incontrate restano oscurate.
class OperationalManualScreen extends StatelessWidget {
  const OperationalManualScreen({
    super.key,
    required this.seen,
    required this.onBack,
  });

  /// Note già mostrate al giocatore.
  final Set<OperationalNoteId> seen;
  final VoidCallback onBack;

  static const _green = Color(0xFF00FF66);
  static const _amber = Color(0xFFFFB000);

  @override
  Widget build(BuildContext context) {
    final order = OperationalNotes.manualOrder;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 12.0),
          decoration: BoxDecoration(
            border: Border.all(color: _green, width: 2.0),
            color: _green.withValues(alpha: 0.05),
          ),
          child: const Text(
            'MANUALE OPERATIVO',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'monospace',
              color: _green,
              fontSize: 18.0,
              fontWeight: FontWeight.bold,
              letterSpacing: 2.0,
            ),
          ),
        ),
        const SizedBox(height: 16.0),
        Row(
          children: [
            Expanded(
              child: Text(
                'NOTE DI ANALISI DEL CANALE RILEVATE: ${seen.length} / ${order.length} (ESC per tornare)',
                key: const Key('manual_progress'),
                style: const TextStyle(
                  fontFamily: 'monospace',
                  color: _green,
                  fontSize: 13.0,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            TextButton(
              onPressed: onBack,
              child: const Text(
                '< INDIETRO',
                style: TextStyle(fontFamily: 'monospace', color: _green),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4.0),
        const Text(
          "Le note compaiono una volta sola in partita, con l'assistenza canale attiva, e restano qui.",
          style: TextStyle(
            fontFamily: 'monospace',
            color: _amber,
            fontSize: 11.0,
          ),
        ),
        const SizedBox(height: 16.0),
        Expanded(
          child: ListView.separated(
            itemCount: order.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8.0),
            itemBuilder: (context, i) {
              final id = order[i];
              final unlocked = seen.contains(id);
              return Container(
                key: Key('manual_${id.code}'),
                padding: const EdgeInsets.all(12.0),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color: unlocked ? _amber : const Color(0xFF333333),
                      width: 2.0,
                    ),
                  ),
                  color: const Color(0xFF0A0A0A).withValues(alpha: 0.8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      unlocked
                          ? '${id.code} · ${OperationalNotes.titles[id]!.toUpperCase()}'
                          : '${id.code} · ░░░░░░░░░░░░',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12.0,
                        fontWeight: FontWeight.bold,
                        color: unlocked ? _amber : const Color(0xFF555555),
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    Text(
                      unlocked
                          ? OperationalNotes.manualText(id)
                          : 'Nota non ancora rilevata: comparirà quando accadrà in partita.',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12.0,
                        height: 1.4,
                        color: unlocked
                            ? const Color(0xFFE8D9B0)
                            : const Color(0xFF555555),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
