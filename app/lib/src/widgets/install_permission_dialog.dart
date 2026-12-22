import 'package:flutter/material.dart';

import '../platform/mobile.dart';

/// Spiega il permesso «Installa app» prima di aprire la pagina di Android, che
/// da sola parla soltanto dei rischi.
class InstallPermissionDialog extends StatelessWidget {
  const InstallPermissionDialog({super.key});

  /// Vero solo se l'utente vuole aprire la pagina di Android.
  static Future<bool> show(BuildContext context) async =>
      await showDialog<bool>(
        context: context,
        builder: (_) => const InstallPermissionDialog(),
      ) ??
      false;

  static const _amber = Color(0xFFFFB000);
  static const _green = Color(0xFF00FF66);
  static const _button = TextStyle(
    fontFamily: 'monospace',
    fontWeight: FontWeight.bold,
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(16.0),
      backgroundColor: const Color(0xFF000A02),
      shape: const RoundedRectangleBorder(
        side: BorderSide(color: _amber, width: 1.5),
      ),
      title: const Text(
        'PERMESSO DI ANDROID',
        style: TextStyle(
          fontFamily: 'monospace',
          color: _amber,
          fontWeight: FontWeight.bold,
          fontSize: 16.0,
        ),
      ),
      content: const Text(
        'Per aggiornarsi da sola, A.U.R.A. ha bisogno di un permesso. Nella '
        'prossima schermata scegli "Consenti sempre" (su altre versioni di '
        'Android attiva l\'interruttore), poi torna indietro. Android avvisa '
        'che può essere rischioso: A.U.R.A. lo usa solo per installare i '
        'propri aggiornamenti ufficiali, dopo averli controllati. Puoi '
        'toglierlo quando vuoi.',
        style: TextStyle(
          fontFamily: 'monospace',
          color: Color(0xFF88FFB0),
          fontSize: 13.0,
          height: 1.5,
        ),
      ),
      actions: [
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(kMobileTapSize, kMobileTapSize),
            backgroundColor: _green,
            foregroundColor: Colors.black,
            shape: const RoundedRectangleBorder(),
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('APRI IMPOSTAZIONI', style: _button),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(kMobileTapSize, kMobileTapSize),
            foregroundColor: _green,
            side: const BorderSide(color: _green),
            shape: const RoundedRectangleBorder(),
          ),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('NON ORA', style: _button),
        ),
      ],
    );
  }
}
