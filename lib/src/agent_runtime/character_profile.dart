import '../models/identity_definition.dart';

/// Costruisce il profilo testuale del personaggio dato all'Attore,
/// a partire dalla scheda dell'identità.
///
/// Il nome non viene ripetuto: il prompt dell'Attore apre già con «Sei NOME.».
/// Il blocco `[CONTESTO]` compare solo se l'identità dichiara fatti di contesto.
String buildCharacterProfile(IdentityDefinition identity) {
  final buffer = StringBuffer()
    ..writeln('Direttiva: ${identity.coreDirective}')
    ..writeln(
        'Paura dominante: ${identity.dominantFear}. Stile: ${identity.primaryStyle}.')
    ..write('Chiami chi ti scrive «${identity.defaultAddressing}».');

  if (identity.contextFacts.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln()
      ..write('[CONTESTO]');
    for (final fact in identity.contextFacts) {
      buffer
        ..writeln()
        ..write('- $fact');
    }
    if (identity.disclosureRules.isNotEmpty) {
      buffer
        ..writeln()
        ..write('Regole di rivelazione:');
      for (final rule in identity.disclosureRules) {
        buffer
          ..writeln()
          ..write('- $rule');
      }
    }
  }
  return buffer.toString();
}
