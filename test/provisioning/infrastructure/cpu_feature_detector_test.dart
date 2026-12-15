import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura_core/aura_offline.dart';
import 'package:test/test.dart';

/// Processo finto: risponde subito con [output], oppure resta bloccato finché
/// non viene terminato.
class _FakeProcess implements Process {
  _FakeProcess.hung();
  _FakeProcess.replies(String output, {int exitCode = 0}) {
    _stdout.add(utf8.encode(output));
    unawaited(_stdout.close());
    _exit.complete(exitCode);
  }

  final _stdout = StreamController<List<int>>();
  final _exit = Completer<int>();
  int killCount = 0;

  @override
  Stream<List<int>> get stdout => _stdout.stream;
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  Future<int> get exitCode => _exit.future;
  @override
  int get pid => 1;
  @override
  IOSink get stdin => throw UnimplementedError();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killCount++;
    return true;
  }
}

const _avx2Reply = 'AVX1:True,AVX2:True,FMA:True,OSXSAVE:True,XCR0:7\r\n';

void main() {
  group('DefaultCpuFeatureDetector', () {
    late List<_FakeProcess> processes;
    late int started;

    DefaultCpuFeatureDetector detector(List<_FakeProcess> queue) {
      processes = queue;
      started = 0;
      return DefaultCpuFeatureDetector(
        probeTimeout: const Duration(milliseconds: 20),
        processStarter: (_, __) async => processes[started++],
      );
    }

    test('legge le estensioni dalla risposta del processo', () async {
      final features = await detector([_FakeProcess.replies(_avx2Reply)])
          .detectCpuFeatures();
      expect(features, containsAll(['avx', 'avx2', 'fma']));
      expect(started, 1);
    });

    test('un processo bloccato viene terminato e la lettura ritentata',
        () async {
      final features = await detector([
        _FakeProcess.hung(),
        _FakeProcess.replies(_avx2Reply),
      ]).detectCpuFeatures();
      expect(features, contains('avx2'));
      expect(processes.map((p) => p.killCount), [1, 0]);
    });

    test('se resta bloccato si ferma ai tentativi previsti, con la baseline',
        () async {
      final features = await detector([
        _FakeProcess.hung(),
        _FakeProcess.hung(),
      ]).detectCpuFeatures();
      expect(features, contains('sse4.2'));
      expect(features, isNot(contains('avx')));
      expect(started, 2);
      expect(processes.map((p) => p.killCount), [1, 1]);
    });

    test('un codice di uscita diverso da zero dà la baseline senza ritentare',
        () async {
      final features = await detector([
        _FakeProcess.replies(_avx2Reply, exitCode: 1),
      ]).detectCpuFeatures();
      expect(features, isNot(contains('avx2')));
      expect(started, 1);
    });
  }, skip: !Platform.isWindows ? 'La lettura è attiva solo su Windows' : null);
}
