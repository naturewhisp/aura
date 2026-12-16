import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../mobile.dart';
import 'android_widgets.dart';

/// Privacy e licenze. I testi li copia Gradle nell'APK (`copyLicenses`).
class AndroidLicensesScreen extends StatelessWidget {
  static const _documents = {
    'COMPONENTI DI TERZE PARTI': 'THIRD_PARTY_NOTICES.txt',
    'LITERT-LM': 'LiteRT-LM-LICENSE.txt',
    'COMPONENTI DI LITERT-LM': 'LiteRT-LM-THIRD_PARTY_NOTICE.txt',
    'ONNX RUNTIME (MIT)': 'ONNX-Runtime-MIT.txt',
    'APACHE 2.0': 'Apache-2.0.txt',
  };

  const AndroidLicensesScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              MobileHeader(
                title: 'PRIVACY E LICENZE',
                onBack: () => Navigator.pop(context),
              ),
              const SizedBox(height: 16),
              const AndroidTitle('PRIVACY'),
              const AndroidText(
                'Le partite restano su questo telefono: A.U.R.A. non le invia a '
                'nessuno e non raccoglie dati.\n\n'
                'Con Gemini Nano i messaggi sono elaborati sul telefono. Il '
                'componente di Google (ML Kit) invia però a Google dati tecnici: '
                'modello e versione del telefono, versione dell\'app, identificativi '
                'per diagnosi e statistiche, tempi, errori e lunghezza dei testi, '
                'ma, secondo Google, mai il loro contenuto.\n\n'
                'I modelli si scaricano da Hugging Face, che come ogni sito vede '
                'l\'indirizzo della connessione.',
              ),
              const SizedBox(height: 24),
              const AndroidTitle('LICENZE'),
              for (final MapEntry(key: title, value: file)
                  in _documents.entries) ...[
                AndroidButton(
                  title,
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => _LicenseText(title: title, file: file),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              AndroidButton(
                'PACCHETTI FLUTTER',
                onPressed: () =>
                    showLicensePage(context: context, applicationName: 'AURA'),
              ),
            ],
          ),
        ),
      );
}

class _LicenseText extends StatefulWidget {
  final String title;
  final String file;

  const _LicenseText({required this.title, required this.file});

  @override
  State<_LicenseText> createState() => _LicenseTextState();
}

class _LicenseTextState extends State<_LicenseText> {
  late final Future<List<String>> _lines = rootBundle
      .loadString('licenses/${widget.file}', cache: false)
      .then((text) => text.split('\n'));

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                MobileHeader(
                  title: widget.title,
                  onBack: () => Navigator.pop(context),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: FutureBuilder(
                    future: _lines,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const AndroidText('Testo non disponibile.',
                            color: androidRed);
                      }
                      final lines = snapshot.data ?? const <String>[];
                      // Una riga per volta: il testo più lungo supera i 2 MB.
                      return ListView.builder(
                        itemCount: lines.length,
                        itemBuilder: (_, index) =>
                            AndroidText(lines[index], size: 11),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
