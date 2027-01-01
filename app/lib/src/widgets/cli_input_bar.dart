import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:aura_core/aura_core.dart';
import 'package:aura_app/src/audio/audio_manager.dart';
import 'package:aura_app/src/platform/mobile.dart';

/// Campo di input interattivo in stile retro-terminale per A.U.R.A.
///
/// Consente al giocatore di digitare messaggi o comandi speciali, gestisce l'auto-focus
/// dinamico quando abilitato/disabilitato, supporta la navigazione nello storico dei
/// comandi digitati (tramite frecce su/giù) e fornisce un menu a tendina per l'autocompletamento.
class CLIInputBar extends StatefulWidget {
  /// Specifica se il campo di input è disabilitato (es. durante l'inferenza).
  final bool isDisabled;

  /// Specifica se la partita è terminata (sconfitta o vittoria).
  final bool isGameOver;

  /// Abilita la presenza del menu a tendina per l'autocompletamento rapido.
  final bool autocompleteEnabled;

  /// Abilita la navigazione tra i comandi precedentemente inviati con le frecce su/giù.
  final bool historyNavigationEnabled;

  /// Nome visualizzato dell'utente da mostrare nel prompt del terminale.
  final String? userDisplayName;

  /// Frase consigliata dal tutorial: sul telefono un tocco la mette nel campo.
  final String? suggestedText;

  /// Testo guida del campo vuoto, al posto di quello abituale.
  final String? inputHint;

  /// Riga più bassa, per il telefono in orizzontale.
  final bool isLow;

  /// Campo senza margini: con la tastiera aperta in orizzontale lo spazio
  /// serve alla conversazione.
  final bool isTight;

  /// Callback invocato alla sottomissione del testo inserito.
  final ValueChanged<String> onSubmit;

  /// Costruisce una barra di input [CLIInputBar].
  const CLIInputBar({
    super.key,
    required this.isDisabled,
    this.isGameOver = false,
    this.autocompleteEnabled = true,
    this.historyNavigationEnabled = true,
    this.userDisplayName,
    this.suggestedText,
    this.inputHint,
    this.isLow = false,
    this.isTight = false,
    required this.onSubmit,
  });

  @override
  State<CLIInputBar> createState() => _CLIInputBarState();
}

/// Stato associato alla barra di input del terminale [CLIInputBar].
class _CLIInputBarState extends State<CLIInputBar> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  // Buffer locale dei comandi digitati per la navigazione dello storico
  final List<String> _history = [];
  int _historyIndex = -1;

  @override
  void initState() {
    super.initState();
    // Sul telefono la tastiera coprirebbe la conversazione: si apre solo toccando il campo.
    if (isMobileLayout) return;
    // Richiede automaticamente il focus sulla barra di input all'avvio se non disabilitata
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.isDisabled && !widget.isGameOver) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant CLIInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (isMobileLayout) return;
    // Recupera automaticamente il focus quando l'inferenza finisce ed il terminale viene riabilitato
    if (!widget.isDisabled &&
        !widget.isGameOver &&
        (oldWidget.isDisabled || oldWidget.isGameOver)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _focusNode.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// Elabora la sottomissione del testo inserito dall'utente.
  void _handleSubmit() {
    if (isMobileLayout) _focusNode.unfocus();
    final text = _controller.text.trim();
    if (text.isEmpty) {
      _controller.clear();
      widget.onSubmit("");
      return;
    }

    // Aggiunge il comando allo storico e resetta l'indice di navigazione
    _history.add(text);
    _historyIndex = -1;

    _controller.clear();
    widget.onSubmit(text);
  }

  /// Seleziona il comando precedente nello storico (freccia su).
  void _handleHistoryUp() {
    if (_history.isEmpty) return;

    setState(() {
      if (_historyIndex == -1) {
        _historyIndex = _history.length - 1;
      } else if (_historyIndex > 0) {
        _historyIndex--;
      }
      _controller.text = _history[_historyIndex];
      // Sposta il cursore del testo alla fine
      _controller.selection = TextSelection.fromPosition(
        TextPosition(offset: _controller.text.length),
      );
    });
  }

  /// Seleziona il comando successivo nello storico (freccia giù).
  void _handleHistoryDown() {
    if (_history.isEmpty || _historyIndex == -1) return;

    setState(() {
      if (_historyIndex < _history.length - 1) {
        _historyIndex++;
        _controller.text = _history[_historyIndex];
      } else {
        _historyIndex = -1;
        _controller.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // Configurazione stili grafici in base allo stato del terminale
    final textStyle = TextStyle(
      fontFamily: 'monospace',
      fontSize: 16.0,
      fontWeight: FontWeight.bold,
      color: widget.isGameOver
          ? Colors.red.shade700
          : widget.isDisabled
              ? Colors.orange.shade700
              : const Color(0xFF00FF66), // Verde fosforo
    );

    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: 16.0, vertical: widget.isLow ? 0.0 : 8.0),
      decoration: BoxDecoration(
        color: Colors.black,
        border: Border(
          top: BorderSide(
            color: widget.isGameOver
                ? Colors.red.shade900.withValues(alpha: 0.5)
                : widget.isDisabled
                    ? Colors.orange.shade900.withValues(alpha: 0.5)
                    : const Color(0xFF005522),
            width: 2.0,
          ),
        ),
      ),
      child: KeyboardListener(
        focusNode: FocusNode(
            skipTraversal:
                true), // Intercetta i tasti direzionali prima del focus manager di sistema
        onKeyEvent: (KeyEvent event) {
          if (!widget.historyNavigationEnabled) return;
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
              _handleHistoryUp();
            } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
              _handleHistoryDown();
            }
          }
        },
        child: _withSuggestion(Row(
          children: [
            if (!widget.isGameOver && widget.autocompleteEnabled) ...[
              Theme(
                data: Theme.of(context).copyWith(
                  cardColor: Colors.black,
                ),
                child: PopupMenuButton<String>(
                  enabled: !widget.isDisabled,
                  icon: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6.0, vertical: 2.0),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: widget.isDisabled
                            ? const Color(0xFF005522)
                            : const Color(0xFF00FF66),
                        width: 1.0,
                      ),
                    ),
                    child: Text(
                      "[=]",
                      style: TextStyle(
                        fontFamily: 'monospace',
                        color: widget.isDisabled
                            ? const Color(0xFF005522)
                            : const Color(0xFF00FF66),
                        fontWeight: FontWeight.bold,
                        fontSize: 12.0,
                      ),
                    ),
                  ),
                  tooltip: "Comandi terminale",
                  onSelected: (cmd) {
                    if (cmd == "/menu") {
                      _controller.text = "/menu";
                      _handleSubmit();
                    } else if (cmd == "/override") {
                      setState(() {
                        _controller.text = "/override ";
                        _focusNode.requestFocus();
                        _controller.selection = TextSelection.fromPosition(
                          TextPosition(offset: _controller.text.length),
                        );
                      });
                    } else if (cmd == "/hint") {
                      _controller.text = "/hint";
                      _handleSubmit();
                    } else if (cmd == "/manuale") {
                      _controller.text = "/manuale";
                      _handleSubmit();
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: "/menu",
                      child: Text(
                        "/menu  [Menu Principale]",
                        style: TextStyle(
                            fontFamily: 'monospace', color: Color(0xFF00FF66)),
                      ),
                    ),
                    const PopupMenuItem(
                      value: "/hint",
                      child: Text(
                        "/hint  [Suggerimento]",
                        style: TextStyle(
                            fontFamily: 'monospace', color: Color(0xFF00FF66)),
                      ),
                    ),
                    const PopupMenuItem(
                      value: "/manuale",
                      child: Text(
                        "/manuale  [Manuale operativo]",
                        style: TextStyle(
                            fontFamily: 'monospace', color: Color(0xFF00FF66)),
                      ),
                    ),
                    const PopupMenuItem(
                      value: "/override",
                      child: Text(
                        "/override <prompt> [Forza griglia]",
                        style: TextStyle(
                            fontFamily: 'monospace', color: Color(0xFF00FF66)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8.0),
            ],
            if (isMobileLayout)
              ..._buildMobileField(textStyle)
            else ...[
              Text(
                widget.isGameOver
                    ? "AURA_DISCONNECTED> "
                    : widget.isDisabled
                        ? "PANOPTICON_SYS> "
                        : "${UserProfile.resolve(widget.userDisplayName).toUpperCase()}> ",
                style: textStyle,
              ),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focusNode,
                  enabled: !widget.isDisabled && !widget.isGameOver,
                  cursorColor: const Color(0xFF00FF66),
                  style: textStyle,
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    hintText: widget.isDisabled || widget.isGameOver
                        ? null
                        : widget.inputHint,
                    hintStyle: textStyle.copyWith(
                      color: textStyle.color!.withValues(alpha: 0.6),
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                  onChanged: (_) {
                    AudioManager().playClick();
                  },
                  onSubmitted: (_) => _handleSubmit(),
                ),
              ),
              if (widget.isDisabled)
                const SizedBox(
                  width: 14.0,
                  height: 14.0,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.0,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.orange),
                  ),
                ),
            ],
          ],
        )),
      ),
    );
  }

  /// Sul telefono riscrivere a mano la frase del tutorial è scomodo: finché il
  /// campo è vuoto, un pulsante la inserisce. L'invio resta al giocatore.
  Widget _withSuggestion(Widget input) {
    final suggestion = widget.suggestedText;
    if (!isMobileLayout ||
        suggestion == null ||
        widget.isDisabled ||
        widget.isGameOver) {
      return input;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) => value.text.isNotEmpty
              ? const SizedBox.shrink()
              : OutlinedButton(
                  key: const Key('mobile_suggestion'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(kMobileTapSize),
                    foregroundColor: const Color(0xFFFFB000),
                    side: const BorderSide(color: Color(0xFFFFB000)),
                    shape: const RoundedRectangleBorder(),
                    textStyle:
                        const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  ),
                  onPressed: () => _controller.value = TextEditingValue(
                    text: suggestion,
                    selection:
                        TextSelection.collapsed(offset: suggestion.length),
                  ),
                  child: const Text(
                    'INSERISCI LA FRASE SUGGERITA',
                    textAlign: TextAlign.center,
                  ),
                ),
        ),
        input,
      ],
    );
  }

  /// Campo da telefono: cresce fino a quattro righe (due se è basso) e ha un pulsante di invio.
  List<Widget> _buildMobileField(TextStyle textStyle) {
    final enabled = !widget.isDisabled && !widget.isGameOver;
    final hint = widget.isGameOver
        ? 'CONNESSIONE CHIUSA'
        : widget.isDisabled
            ? 'PANOPTICON ELABORA...'
            : widget.inputHint ?? 'Scrivi a PANOPTICON';
    return [
      Expanded(
        child: TextField(
          key: const Key('mobile_input_field'),
          controller: _controller,
          focusNode: _focusNode,
          enabled: enabled,
          minLines: 1,
          maxLines: widget.isLow ? 2 : 4,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.send,
          textCapitalization: TextCapitalization.sentences,
          cursorColor: const Color(0xFF00FF66),
          style: textStyle,
          decoration: InputDecoration(
            border: InputBorder.none,
            isDense: true,
            contentPadding:
                EdgeInsets.symmetric(vertical: widget.isTight ? 4.0 : 14.0),
            hintText: hint,
            hintMaxLines: 1,
            hintStyle: textStyle.copyWith(
              color: textStyle.color!.withValues(alpha: 0.6),
              fontWeight: FontWeight.normal,
              fontSize: 14.0,
            ),
          ),
          onChanged: (_) => AudioManager().playClick(),
          onSubmitted: (_) => _handleSubmit(),
        ),
      ),
      SizedBox.square(
        dimension: kMobileTapSize,
        child: widget.isDisabled && !widget.isGameOver
            ? const Padding(
                padding: EdgeInsets.all(15.0),
                child: CircularProgressIndicator(
                  strokeWidth: 2.0,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.orange),
                ),
              )
            : IconButton(
                key: const Key('mobile_send'),
                tooltip: 'Invia',
                color: const Color(0xFF00FF66),
                icon: const Icon(Icons.send),
                onPressed: enabled ? _handleSubmit : null,
              ),
      ),
    ];
  }
}
