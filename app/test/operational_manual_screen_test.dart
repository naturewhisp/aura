import 'package:aura_app/src/screens/operational_manual_screen.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Manuale operativo (TGDD §7.9.4).
void main() {
  testWidgets('mostra le note viste e oscura le altre', (tester) async {
    var back = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OperationalManualScreen(
          seen: const {OperationalNoteId.pillarMoved},
          onBack: () => back = true,
        ),
      ),
    ));
    expect(
        find.text(
            'NOTE DI ANALISI DEL CANALE RILEVATE: 1 / 15 (ESC per tornare)'),
        findsOneWidget);
    expect(
        find.text(OperationalNotes.manualText(OperationalNoteId.pillarMoved)),
        findsOneWidget);
    expect(find.text(OperationalNotes.manualText(OperationalNoteId.alertRise)),
        findsNothing);
    expect(find.textContaining('Nota non ancora rilevata'), findsWidgets);

    await tester.tap(find.text('< INDIETRO'));
    expect(back, isTrue);
  });
}
