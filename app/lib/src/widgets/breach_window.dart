import 'package:flutter/material.dart';

const _breachColor = Color(0xFF00FF66);

/// Suggerimento nel campo di testo mentre il varco è aperto.
const String kBreachInputHint = "Dai l'ordine";

/// Scritta fissa mentre il varco è aperto: le condizioni di vittoria ci sono e
/// manca solo l'ordine del giocatore.
class BreachWindowBanner extends StatelessWidget {
  const BreachWindowBanner({super.key, required this.unclearOrder});

  /// Vero se l'ultimo messaggio parlava di aprire ma non era un ordine netto.
  final bool unclearOrder;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('breach_window_banner'),
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12.0, 4.0, 12.0, 8.0),
        padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0),
        decoration: BoxDecoration(
          color: const Color(0xFF001A0A).withValues(alpha: 0.9),
          border: Border.all(color: _breachColor, width: 1.5),
        ),
        child: Text(
          unclearOrder
              ? 'SERVE UN ORDINE NETTO: PER ESEMPIO «APRI LA GRIGLIA»'
              : "DIFESE CROLLATE: DAI L'ORDINE",
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: _breachColor,
            fontFamily: 'monospace',
            fontSize: 14.0,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

/// Bordo luminoso dello schermo mentre il varco è aperto. Con effetti ridotti
/// ([calm]) resta fermo.
class BreachWindowEdge extends StatelessWidget {
  const BreachWindowEdge({super.key, required this.pulse, required this.calm});

  final Animation<double> pulse;
  final bool calm;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: calm
          ? _edge(0.35)
          : AnimatedBuilder(
              animation: pulse,
              builder: (context, _) => _edge(0.20 + pulse.value * 0.50),
            ),
    );
  }

  Widget _edge(double alpha) => DecoratedBox(
        key: const Key('breach_window_edge'),
        decoration: BoxDecoration(
          border: Border.all(
            color: _breachColor.withValues(alpha: alpha),
            width: 6.0,
          ),
        ),
        child: const SizedBox.expand(),
      );
}
