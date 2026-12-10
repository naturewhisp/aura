import 'package:aura_app/src/screens/operational_manual_screen.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Manuale operativo (TGDD §7.9.4).
void main() {
  testWidgets('mostra tutte le note e segna quelle incontrate', (tester) async {
    var back = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OperationalManualScreen(
          seen: const {OperationalNoteId.pillarMoved},
          onBack: () => back = true,
        ),
      ),
    ));
    expect(find.text('NOTE INCONTRATE IN PARTITA: 1 / 15 (ESC per tornare)'),
        findsOneWidget);
    expect(
        find.text(OperationalNotes.manualText(OperationalNoteId.pillarMoved)),
        findsOneWidget);
    // Anche le note non ancora incontrate sono leggibili.
    expect(find.text(OperationalNotes.manualText(OperationalNoteId.alertRise)),
        findsOneWidget);
    expect(find.text('✓ GIÀ INCONTRATA'), findsOneWidget);

    await tester.tap(find.text('< INDIETRO'));
    expect(back, isTrue);
  });
}
