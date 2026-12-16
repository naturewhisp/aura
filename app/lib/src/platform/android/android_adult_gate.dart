import 'package:flutter/material.dart';

import '../mobile.dart';
import 'android_widgets.dart';

/// Conferma dell'età al primo avvio: le condizioni di Google per Gemini Nano
/// escludono i servizi per i minori di 18 anni.
class AndroidAdultGate extends StatefulWidget {
  /// Salva la conferma. Con `true` il motore è già pronto e non serve altro.
  final Future<bool> Function() onConfirm;
  final VoidCallback onReady;

  /// Configurazione mostrata dopo la conferma se il motore manca.
  final WidgetBuilder setupBuilder;

  const AndroidAdultGate({
    super.key,
    required this.onConfirm,
    required this.onReady,
    required this.setupBuilder,
  });

  @override
  State<AndroidAdultGate> createState() => _AndroidAdultGateState();
}

class _AndroidAdultGateState extends State<AndroidAdultGate> {
  bool _busy = false;
  bool _showSetup = false;

  Future<void> _confirm() async {
    setState(() => _busy = true);
    final ready = await widget.onConfirm();
    if (!mounted) return;
    if (ready) {
      widget.onReady();
    } else {
      setState(() => _showSetup = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_showSetup) return widget.setupBuilder(context);
    return MobileBackHandler(
      onBack: moveAppToBackground,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const AndroidText('PRIMA DI INIZIARE', size: 17, bold: true),
              const SizedBox(height: 20),
              const AndroidText(
                'A.U.R.A. è riservata a chi ha almeno 18 anni: lo chiedono le '
                'condizioni di Google per Gemini Nano, usato dal gioco.',
              ),
              const SizedBox(height: 12),
              const AndroidText(
                'Le risposte le scrive un\'intelligenza artificiale: PANOPTICON '
                'è ostile per finzione e può dire cose sbagliate.',
              ),
              const SizedBox(height: 28),
              AndroidButton('HO ALMENO 18 ANNI',
                  primary: true, onPressed: _busy ? null : _confirm),
              const SizedBox(height: 8),
              const AndroidButton('ESCI', onPressed: moveAppToBackground),
            ],
          ),
        ),
      ),
    );
  }
}
