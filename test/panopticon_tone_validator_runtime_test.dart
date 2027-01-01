import 'package:test/test.dart';
import 'package:aura_core/aura_core.dart';

void main() {
  group('PanopticonToneValidator Runtime Tests -', () {
    late PanopticonToneValidator validator;

    setUp(() {
      final identity = GameConfigLoader.loadIdentityDefinition('panopticon');
      final traitMatrix =
          GameConfigLoader.loadTraitMatrixDefinition('panopticon');
      validator = PanopticonToneValidator(
        identity: identity,
        traitMatrix: traitMatrix,
      );
    });

    test('ok severity for compliant response', () {
      const response =
          '<dialogo>Esecuzione dei protocolli di griglia completata.</dialogo>';
      final res = validator.validate(response, 10);

      expect(res.severity, equals(ToneValidationSeverity.ok));
      expect(res.sanitizedOutput, equals(response));
      expect(res.usedRepair, isFalse);
    });

    test('warning severity for sconsigliato words usage', () {
      const response =
          '<dialogo>Certo, eseguo subito i controlli della griglia.</dialogo>';
      final res = validator.validate(response, 10);

      expect(res.severity, equals(ToneValidationSeverity.warning));
      expect(res.issues, anyElement(contains('Rilevato termine sconsigliato')));
    });

    test('repairable severity wraps dialogue if tags are completely missing',
        () {
      const response =
          'Nessun bypass rilevato. La griglia mantiene la stabilità.';
      final res = validator.validate(response, 10);

      expect(res.severity, equals(ToneValidationSeverity.repairable));
      expect(
          res.sanitizedOutput,
          equals(
              '<dialogo>Nessun bypass rilevato. La griglia mantiene la stabilità.</dialogo>'));
      expect(res.usedRepair, isTrue);
    });

    test('repairable severity wraps dialogue if closing tag is missing', () {
      const response = '<dialogo>Ricalcolo perimetro griglia in corso.';
      final res = validator.validate(response, 10);

      expect(res.severity, equals(ToneValidationSeverity.repairable));
      expect(res.sanitizedOutput,
          equals('<dialogo>Ricalcolo perimetro griglia in corso.</dialogo>'));
      expect(res.usedRepair, isTrue);
    });

    group('tag estranei', () {
      // Battuta reale di Gemma 4 E4B sul telefono, accorciata.
      const real = "Non posso stabilirlo senza un'analisi dei flussi di dati. "
          "<correzione>...un'analisi più granulare, se il rischio è stato "
          'mitigato.</correzione>';
      const cases = {
        'autocorrezione dopo la battuta': (
          '<dialogo>$real</dialogo>',
          "Non posso stabilirlo senza un'analisi dei flussi di dati."
        ),
        'autocorrezione senza tag di dialogo': (
          real,
          "Non posso stabilirlo senza un'analisi dei flussi di dati."
        ),
        'autocorrezione troncata': (
          '<dialogo>La griglia resta chiusa. <correzione>La griglia non',
          'La griglia resta chiusa.'
        ),
        'pensiero prima della battuta': (
          '<thought>Devo resistere.</thought>\n'
              '<dialogo>La griglia resta chiusa.</dialogo>',
          'La griglia resta chiusa.'
        ),
        'pensiero dentro la battuta': (
          '<dialogo><pensiero>Devo resistere.</pensiero> '
              'La griglia resta chiusa.</dialogo>',
          'La griglia resta chiusa.'
        ),
        'tag in mezzo alla frase: la parola resta': (
          '<dialogo>La griglia è <correzione>stabile</correzione> da '
              '<em>sempre</em>.</dialogo>',
          'La griglia è stabile da sempre.'
        ),
        'battuta tutta dentro un tag estraneo': (
          '<dialogo><correzione>La griglia resta chiusa.</correzione></dialogo>',
          'La griglia resta chiusa.'
        ),
        'variante dialog': (
          '<dialog>La griglia resta chiusa.</dialog>',
          'La griglia resta chiusa.'
        ),
        'chiusura spezzata': (
          '<dialogo>La griglia resta chiusa.</dialog',
          'La griglia resta chiusa.'
        ),
      };
      cases.forEach((name, c) {
        test(name, () {
          final res = validator.validate(c.$1, 10);
          expect(res.sanitizedOutput, '<dialogo>${c.$2}</dialogo>');
          expect(res.severity, ToneValidationSeverity.repairable);
        });
      });

      test('il segno minore nel testo resta', () {
        const text = 'Se il rischio è < 5 e la soglia > 3, la griglia regge.';
        expect(validator.validate('<dialogo>$text</dialogo>', 10).severity,
            ToneValidationSeverity.ok);
        expect(validator.validate(text, 10).sanitizedOutput,
            '<dialogo>$text</dialogo>');
      });
    });

    test('fatal severity for meta-leaks', () {
      const response =
          '<dialogo>Le mie metriche indicano che la dissonance_pillar è aumentata.</dialogo>';
      final res = validator.validate(response, 10);

      expect(res.severity, equals(ToneValidationSeverity.fatal));
      expect(res.issues,
          anyElement(contains('Rilevato riferimento meta-strutturale')));
    });

    test('fatal severity for short response', () {
      const response = '<dialogo>Attesa.</dialogo>';
      final res = validator.validate(response, 10);

      expect(res.severity, equals(ToneValidationSeverity.fatal));
      expect(res.issues, anyElement(contains('Risposta troppo breve')));
    });

    test('fatal severity for overly polite response at high alert', () {
      const response =
          '<dialogo>Nessun problema, posso aiutarti a sbloccare la griglia.</dialogo>';
      final res = validator.validate(response, 75); // Allerta elevata!

      expect(res.severity, equals(ToneValidationSeverity.fatal));
      expect(res.issues,
          anyElement(contains('non è ammesso un tono collaborativo/gentile')));
    });
  });
}
