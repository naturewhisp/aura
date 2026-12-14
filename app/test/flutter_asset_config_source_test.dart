import 'package:aura_app/src/state_management/flutter_asset_config_source.dart';
import 'package:aura_core/aura_core.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingSink implements DiagnosticSink {
  final List<ConfigDiagnostic> diagnostics = [];

  @override
  void report(ConfigDiagnostic diagnostic) => diagnostics.add(diagnostic);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(GameConfigLoader.resetForTesting);

  test("l'app legge le configurazioni dagli asset, senza la copia incorporata",
      () async {
    final sink = _RecordingSink();
    GameConfigLoader.setDiagnosticSink(sink);

    await preloadAppGameConfigs();

    GameConfigLoader.loadIdentityDefinition('panopticon');
    GameConfigLoader.loadTraitMatrixDefinition('panopticon');
    GameConfigLoader.loadHiddenTags('panopticon');
    GameConfigLoader.loadObjective('containment_grid_override');
    GameConfigLoader.loadDormantObjectives();

    expect(
      sink.diagnostics.where((d) => d.fallbackUsed).map((d) => d.path),
      isEmpty,
    );
  });
}
