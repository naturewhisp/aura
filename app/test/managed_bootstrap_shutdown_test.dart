import 'dart:async';
import 'dart:io';

import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_core/aura_offline.dart' hide BootstrapFallbackPolicy;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _FakeBootstrap bootstrap;
  late GameControllerNotifier notifier;
  late LocalInferenceServices services;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('aura_boot_shutdown_');
    bootstrap = _FakeBootstrap();
    notifier = GameControllerNotifier(
      initialState: GameState.initial(
        sessionId: 'boot-shutdown',
        aiIdentityId: 'panopticon',
        targetObjectiveId: 'tabula_rasa',
      ),
      customStoragePath: root.path,
      bootstrapFactory: _FakeFactory(bootstrap),
    );
    services = LocalInferenceServiceProvider.create(
      environment: AuraCliEnvironment(
        appManagedRoot: '${root.path}${Platform.pathSeparator}store',
        bundledRoot: '${root.path}${Platform.pathSeparator}bundled',
      ),
    );
  });
  tearDown(() => root.delete(recursive: true));

  Future<void> start(List<String> logs) => notifier.performManagedBootstrap(
        fallbackPolicy: BootstrapFallbackPolicy.allowRuleBased,
        services: services,
        onProgress: (_, log) => logs.add(log),
      );

  test('chiudere durante il caricamento ferma i processi in avvio', () async {
    final logs = <String>[];
    final boot = start(logs);
    await bootstrap.started.future;

    notifier.beginShutdown();
    var closed = false;
    final shutdown = notifier.shutdown().then((_) => closed = true);
    await bootstrap.disposeAsked.future;
    await pumpEventQueue();
    expect(closed, isFalse, reason: 'deve aspettare i processi');

    bootstrap.finishDispose();
    await shutdown;
    await boot;
    expect(bootstrap.disposals, 1);
    expect(logs.where((log) => log.contains('STARTUP FAILED')), isEmpty);
  });

  test('chiudere prima dei processi non ne fa partire nessuno', () async {
    final boot = start([]);
    notifier.beginShutdown();
    await notifier.shutdown();

    await boot;
    expect(bootstrap.started.isCompleted, isFalse);
  });

  test('un avvio fallito si può ripetere e chiudere', () async {
    final first = start([]);
    await bootstrap.started.future;
    bootstrap.fail();
    await first;

    bootstrap.reset();
    final second = start([]);
    await bootstrap.started.future;
    bootstrap.finishDispose();
    await notifier.shutdown();
    await second;
    expect(bootstrap.disposals, 1);
  });
}

class _FakeFactory implements ApplicationBootstrapFactory {
  const _FakeFactory(this.bootstrap);

  final ApplicationBootstrap bootstrap;

  @override
  ApplicationBootstrap create() => bootstrap;
}

/// Avvio che resta a metà finché non viene fermato o fatto fallire.
class _FakeBootstrap implements ApplicationBootstrap {
  Completer<void> started = Completer<void>();
  Completer<void> disposeAsked = Completer<void>();
  Completer<void> _disposeDone = Completer<void>();
  Completer<ApplicationBootstrapResult> _result = Completer();
  int disposals = 0;

  void finishDispose() => _disposeDone.complete();

  void fail() => _result.completeError(StateError('avvio fallito'));

  void reset() {
    started = Completer<void>();
    disposeAsked = Completer<void>();
    _disposeDone = Completer<void>();
    _result = Completer();
    disposals = 0;
  }

  @override
  Future<ApplicationBootstrapResult> bootstrap(
      ApplicationBootstrapRequest request) {
    started.complete();
    return _result.future;
  }

  @override
  Future<void> dispose() async {
    disposals++;
    disposeAsked.complete();
    await _disposeDone.future;
    _result.completeError(StateError('avvio interrotto'));
  }
}
