import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Forza la disposizione da telefono (o da PC) nei test.
@visibleForTesting
bool? debugMobileLayoutOverride;

/// Vero se l'app gira su un telefono: dita e tastiera a schermo invece di mouse e tasti.
///
/// Non dipende dalla larghezza: una finestra stretta su PC conserva il comportamento desktop.
bool get isMobileLayout => debugMobileLayoutOverride ?? Platform.isAndroid;

/// Sotto questa altezza la partita su Android non usa la disposizione da PC.
const double kMobileLowHeight = 600.0;

/// Vero con il telefono in orizzontale: largo ma basso. Un tablet o un portatile no.
///
/// Usa la misura della finestra, che non cambia quando si apre la tastiera.
bool isLandscapePhone(BuildContext context) {
  if (!isMobileLayout) return false;
  final size = MediaQuery.sizeOf(context);
  return size.width > size.height && size.height < kMobileLowHeight;
}

/// Lato minimo di un'area da toccare.
const double kMobileTapSize = 48.0;

/// Oltre questo ingrandimento del testo di sistema le schermate non crescono più.
const double kMobileMaxTextScale = 1.3;

const MethodChannel _appChannel = MethodChannel('aura/app');

/// Nasconde l'app senza chiuderla: riaprendola non si ripete il caricamento dei modelli.
Future<void> moveAppToBackground() async {
  try {
    await _appChannel.invokeMethod<void>('moveToBackground');
  } on PlatformException catch (_) {
    debugPrint('[APP] Passaggio in secondo piano non riuscito.');
  } on MissingPluginException catch (_) {
    debugPrint('[APP] Passaggio in secondo piano non disponibile.');
  }
}

/// Affida a [onBack] il tasto indietro di Android; su PC non cambia nulla.
class MobileBackHandler extends StatelessWidget {
  final FutureOr<void> Function() onBack;
  final Widget child;

  const MobileBackHandler({
    super.key,
    required this.onBack,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!isMobileLayout) return child;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onBack();
      },
      child: child,
    );
  }
}

/// Intestazione da telefono: ritorno a sinistra e titolo della schermata.
class MobileHeader extends StatelessWidget {
  final String title;
  final VoidCallback onBack;

  const MobileHeader({super.key, required this.title, required this.onBack});

  static const _green = Color(0xFF00FF66);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _green, width: 2.0)),
      ),
      child: Row(
        children: [
          IconButton(
            key: const Key('mobile_back'),
            tooltip: 'Indietro',
            constraints: const BoxConstraints(
              minWidth: kMobileTapSize,
              minHeight: kMobileTapSize,
            ),
            icon: const Icon(Icons.arrow_back, color: _green),
            onPressed: onBack,
          ),
          const SizedBox(width: 4.0),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontFamily: 'monospace',
                color: _green,
                fontSize: 16.0,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
