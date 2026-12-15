import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_offline.dart';
import 'package:test/test.dart';

/// Il catalogo incluso nell'app e quello firmato per i rilasci hanno sorgenti
/// separate: questi test impediscono che elenchino file diversi.
void main() {
  late Map<String, dynamic> sources;
  late List<Map<String, dynamic>> models;

  setUp(() async {
    sources = jsonDecode(
      await File('tool/catalog/catalog_sources.json').readAsString(),
    ) as Map<String, dynamic>;
    models = (sources['artifacts'] as List).cast<Map<String, dynamic>>();
  });

  test('ogni modello dell\'app è nelle sorgenti del catalogo dei rilasci', () {
    for (final artifact in CatalogManifest.initialDefault().artifacts) {
      final source = models.singleWhere(
        (m) => m['filename'] == artifact.fileName,
        orElse: () => fail('${artifact.fileName} manca in catalog_sources'),
      );
      expect(source['repository'], artifact.metadata['repository']);
      expect(source['revision'], artifact.metadata['revision']);
      expect(source['quantization'], artifact.quantization);
      expect(source['displayName'], artifact.displayName);
      expect(source['sharedVramMiB'], artifact.sharedVramMiB);
    }
  });

  test('il modello leggero ha la stessa identità nei due cataloghi', () {
    final artifact = CatalogManifest.initialDefault().lightweightArtifact!;
    final source =
        models.singleWhere((m) => m['role'] == artifact.metadata['role']);
    expect(source['logicalModelId'], artifact.artifactId);
    expect(source['version'], artifact.version);
    expect(source['buildId'], artifact.buildId);
    expect(source['capabilities'], artifact.capabilities);
  });

  test('la revisione supera quella del catalogo a tre modelli', () {
    expect(sources['catalogRevision'], greaterThan(1));
  });
}
