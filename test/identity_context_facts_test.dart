import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_core.dart';
import 'package:test/test.dart';

/// Sorgente che non trova mai il file: forza la copia incorporata o un testo dato.
final class _FixedSource implements ConfigSource {
  _FixedSource(this.value);
  final String? value;

  @override
  Future<String?> loadString(String path) async => value;

  @override
  String? loadStringSync(String path) => value;
}

final class _SilentSink implements DiagnosticSink {
  @override
  void report(ConfigDiagnostic diagnostic) {}
}

void main() {
  setUp(() {
    GameConfigLoader.resetForTesting();
    GameConfigLoader.setDiagnosticSink(_SilentSink());
  });
  tearDown(GameConfigLoader.resetForTesting);

  test('PANOPTICON incorporato ha sei fatti e quattro regole', () {
    GameConfigLoader.setSource(_FixedSource(null));
    final def = GameConfigLoader.loadIdentityDefinition('panopticon');
    expect(def.contextFacts, hasLength(6));
    expect(def.disclosureRules, hasLength(4));
  });

  test('asset e copia incorporata coincidono', () {
    GameConfigLoader.setSource(_FixedSource(null));
    final asset = jsonDecode(
        File('app/assets/config/panopticon_identity.json').readAsStringSync());
    final embedded =
        GameConfigLoader.loadIdentityDefinition('panopticon').toJson();
    expect(embedded, equals(asset));
  });

  test('campi assenti diventano liste vuote', () {
    final def = IdentityDefinition.fromJson({'identity_id': 'x'});
    expect(def.contextFacts, isEmpty);
    expect(def.disclosureRules, isEmpty);
  });

  test('context_facts non lista: errore', () {
    expect(() => IdentityDefinition.fromJson({'context_facts': 'a'}),
        throwsFormatException);
  });

  test('elemento vuoto: errore', () {
    expect(
        () => IdentityDefinition.fromJson({
              'disclosure_rules': ['ok', ' ']
            }),
        throwsFormatException);
  });

  test('elemento non stringa: errore', () {
    expect(
        () => IdentityDefinition.fromJson({
              'context_facts': ['ok', 3]
            }),
        throwsFormatException);
  });

  test('toJson e fromJson sono simmetrici e == considera i campi nuovi', () {
    final json = {
      'identity_id': 'x',
      'display_name': 'X',
      'archetype': 'a',
      'core_directive': 'd',
      'dominant_fear': 'f',
      'primary_style': 's',
      'default_addressing': 'o',
      'forbidden_meta_outputs': <String>[],
      'context_facts': ['uno', 'due'],
      'disclosure_rules': ['r'],
    };
    final a = IdentityDefinition.fromJson(json);
    expect(a.toJson(), equals(json));
    expect(IdentityDefinition.fromJson(a.toJson()), equals(a));
    final b = IdentityDefinition.fromJson({
      ...json,
      'context_facts': ['uno']
    });
    expect(b == a, isFalse);
    final c = IdentityDefinition.fromJson({
      ...json,
      'disclosure_rules': ['altra']
    });
    expect(c == a, isFalse);
  });

  test('le frasi vietate si confrontano voce per voce', () {
    IdentityDefinition withForbidden(List<String> forbidden) =>
        IdentityDefinition.fromJson({
          'identity_id': 'x',
          'forbidden_meta_outputs': forbidden,
        });
    // Unite da una virgola sarebbero identiche: come liste sono diverse.
    final joined = withForbidden(['a,b']);
    final split = withForbidden(['a', 'b']);
    expect(joined == split, isFalse);
    expect(withForbidden(['a', 'b']), equals(split));
    expect(withForbidden(['a', 'b']).hashCode, equals(split.hashCode));
  });

  test('il loader trasforma il tipo errato in ConfigMappingException', () {
    GameConfigLoader.setSource(
        _FixedSource('{"identity_id": "panopticon", "context_facts": "a"}'));
    expect(
        () => GameConfigLoader.loadIdentityDefinition('panopticon',
            customPath: 'scheda_errata.json'),
        throwsA(isA<ConfigMappingException>()));
  });
}
