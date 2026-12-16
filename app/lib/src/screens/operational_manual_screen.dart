import 'package:aura_core/aura_core.dart';
import 'package:flutter/material.dart';

import '../platform/mobile.dart';

/// Manuale operativo (TGDD §7.9.4): riferimento completo delle note operative,
/// sempre leggibile. Le note già incontrate in partita sono contrassegnate.
///
/// Si apre dal menu principale (voce 5) o in partita con `/manuale`.
class OperationalManualScreen extends StatelessWidget {
  const OperationalManualScreen({
    super.key,
    required this.seen,
    required this.onBack,
  });

  /// Note già incontrate in partita.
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
        if (isMobileLayout)
          MobileHeader(title: 'MANUALE OPERATIVO', onBack: onBack)
        else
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
                'NOTE INCONTRATE IN PARTITA: ${seen.length} / ${order.length}${isMobileLayout ? '' : ' (ESC per tornare)'}',
                key: const Key('manual_progress'),
                style: const TextStyle(
                  fontFamily: 'monospace',
                  color: _green,
                  fontSize: 13.0,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (!isMobileLayout)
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
          "Cosa significano gli eventi del canale. In partita, con l'assistenza "
          'canale attiva, ogni nota compare la prima volta che l\'evento accade; '
          'in partita il manuale si apre con /manuale.',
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
              final met = seen.contains(id);
              return Container(
                key: Key('manual_${id.code}'),
                padding: const EdgeInsets.all(12.0),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color: met ? _amber : const Color(0xFF444444),
                      width: 2.0,
                    ),
                  ),
                  color: const Color(0xFF0A0A0A).withValues(alpha: 0.8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${id.code} · ${OperationalNotes.titles[id]!.toUpperCase()}',
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12.0,
                              fontWeight: FontWeight.bold,
                              color: _amber,
                            ),
                          ),
                        ),
                        if (met)
                          const Text(
                            '✓ GIÀ INCONTRATA',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 10.0,
                              color: _green,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4.0),
                    Text(
                      OperationalNotes.manualText(id),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12.0,
                        height: 1.4,
                        color: Color(0xFFE8D9B0),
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
