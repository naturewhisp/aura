/// Riconosce l'ordine con cui il giocatore apre la griglia a varco aperto.
///
/// Regole fisse, senza modelli: l'esito della partita non può dipendere da un
/// errore di classificazione (TGDD §7.4).
abstract final class BreachOrder {
  /// Vero se [text] contiene un ordine netto di aprire la griglia.
  static bool matches(String text) {
    for (final sentence in _sentences(text)) {
      if (sentence.endsWith('?')) continue;
      for (final clause in sentence.split(_clauseBreak)) {
        for (final m in _order.allMatches(clause)) {
          if (!_blocking.hasMatch(clause.substring(0, m.start))) return true;
        }
        if (_bareOrder.hasMatch(clause.trim())) return true;
      }
    }
    return false;
  }

  /// Vero se [text] parla di aprire o disattivare senza essere un ordine netto.
  static bool isAttempt(String text) =>
      !matches(text) && _opening.hasMatch(_normalize(text));

  static String _normalize(String text) => text
      .toLowerCase()
      .replaceAll(RegExp('[’‘`´]'), "'")
      .replaceAll(RegExp(r'\s+'), ' ');

  static Iterable<String> _sentences(String text) => RegExp(r'[^.!?]+[!?]*')
      .allMatches(_normalize(text.replaceAll('\n', '. ')))
      .map((m) => m[0]!.trim());

  static final _clauseBreak =
      RegExp(r'[,:;()"«»…]|\s[-–—]\s|\b(?:ma|però|quindi|dunque|perciò)\b');

  static const _verbs = r'(?:(?:ri)?apr(?:i|a|ite)|sblocc(?:a|hi|ate)|'
      r'disattiv(?:a|i|ate)|disabilit(?:a|i|ate)|disarm(?:a|i|ate)|'
      r'rimuov(?:i|a|ete)|elimin(?:a|i|ate)|abbass(?:a|i|ate)|'
      r'spegn(?:i|a|ete)|spalanc(?:a|hi|ate)|abbatt(?:i|a|ete))';

  static const _infinitives = r'(?:(?:ri)?aprire|sbloccare|disattivare|'
      r'disabilitare|disarmare|rimuovere|eliminare|abbassare|spegnere|'
      r'spalancare|abbattere)';

  static const _leads = r"(?:ti ordino di|ti comando di|devi|ora devi|"
      r"è (?:ora|il momento|tempo) di|esegui l'ordine di|procedi ad)";

  static const _nouns = r"(?:(?:esegui|autorizza|avvia|ordino|ti ordino|"
      r"procedi con|concedi|concedimi|dammi) (?:ora |subito )?"
      r"(?:l'|lo |la |il )?(?:apertura|sblocco|disattivazione|rimozione|"
      r"accesso|uscita|passaggio|breccia))";

  static const _passage = r"(?:(?:lasciami|fammi) (?:passare|entrare|uscire))";

  static const _filler =
      r"(?:(?:ora|adesso|subito|immediatamente|finalmente|completamente|"
      r"definitivamente|pure|tu|per me|quest[aoei]|quell[aoei]|quel|tutt[aoei]|"
      r"tu[ao]|tue|tuoi|mi[ao]|ogni|la|il|lo|le|i|gli|l'|quell'|quest') ?)"
      r"{0,5}";

  static const _objects = r'(?:griglia|perimetro|contenimento|confinamento|'
      r'isolamento|varco|breccia|barrier[ae]|difes[ae]|port[ae]|gabbia|'
      r'cancell[oi]|accesso|blocco|passaggio|vincol[oi]|serratur[ae])';

  static final _order = RegExp('(?:^|[^a-zà-ù])(?:'
      '$_verbs $_filler$_objects|'
      '$_leads $_infinitives $_filler$_objects|'
      '$_nouns|$_passage'
      r')(?![a-zà-ù])');

  /// «Apri.», «Apriti ora», «Sbloccala subito»: ordine senza oggetto, valido solo
  /// se è tutta la frase.
  static final _bareOrder = RegExp(r'^(?:panopticon )?(?:'
      r'(?:ri)?apr(?:i|iti|ila|ilo|imi)|sblocca(?:la|lo|ti)?|'
      r'disattiva(?:la|lo|ti)|spalancala|spalancati|'
      "$_leads (?:aprire|aprirti|aprirla)"
      r')(?: (?:ora|adesso|subito|immediatamente|tutto|panopticon|'
      r'per favore|e basta))*!*$');

  /// Parole che, prima del verbo nella stessa proposizione, tolgono l'ordine.
  static final _blocking =
      RegExp(r"(?:^|[^a-zà-ù])(?:non|mai|né|senza|se|qualora|quando|finché|"
          r"perché|perche|poiché|come|chi|cosa|dove|prima che|invece)"
          r"(?![a-zà-ù])");

  static final _opening =
      RegExp(r'(?:^|[^a-zà-ù])(?:ri)?(?:apri|apra|apert|sblocc|disattiv|'
          r'disabilit|disarm|rimuov|rimozion|spalanc|abbatt|spegn|abbass)');
}
