import 'dart:ffi';

import 'package:aura_core/aura_offline.dart';
import 'package:test/test.dart';

void main() {
  group('DefaultCpuFeatureDetector', () {
    test('classifica le capacità lette dal processore', () async {
      final features = await DefaultCpuFeatureDetector(
        probe: () => const NativeCpuCapabilitySnapshot(
          avxBit: true,
          avx2Bit: true,
          fmaBit: true,
          osxsaveBit: true,
          xcr0Low: 7,
        ),
      ).detectCpuFeatures();
      expect(features, containsAll(['avx', 'avx2', 'fma']));
    });

    test('se la lettura fallisce resta la baseline', () async {
      final features = await DefaultCpuFeatureDetector(
        probe: () => throw ArgumentError('libreria assente'),
      ).detectCpuFeatures();
      expect(features, contains('sse4.2'));
      expect(features, isNot(contains('avx')));
    });

    test('la lettura diretta concorda con Windows, anche ripetuta', () async {
      // Fonte indipendente: IsProcessorFeaturePresent, PF_AVX = 39, PF_AVX2 = 40.
      final isPresent = DynamicLibrary.open('kernel32.dll')
          .lookupFunction<Int32 Function(Uint32), int Function(int)>(
              'IsProcessorFeaturePresent');
      for (var i = 0; i < 50; i++) {
        final features =
            await const DefaultCpuFeatureDetector().detectCpuFeatures();
        expect(features.contains('avx'), isPresent(39) != 0);
        expect(features.contains('avx2'), isPresent(40) != 0);
      }
    }, skip: Abi.current() != Abi.windowsX64 ? 'Richiede Windows x64' : null);

    test('fuori da Windows x64 resta la baseline', () async {
      final features =
          await const DefaultCpuFeatureDetector().detectCpuFeatures();
      expect(features, isNot(contains('avx')));
    }, skip: Abi.current() == Abi.windowsX64 ? 'Solo altre piattaforme' : null);
  });
}
