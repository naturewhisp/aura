import 'dart:ffi';

/// Legge le capacità del processore; sostituibile nei test.
typedef CpuCapabilityProbe = NativeCpuCapabilitySnapshot Function();

/// DTO contenente lo snapshot immutabile delle feature CPUID e dello stato XCR0.
final class NativeCpuCapabilitySnapshot {
  final bool avxBit;
  final bool avx2Bit;
  final bool fmaBit;
  final bool osxsaveBit;
  final int xcr0Low;

  const NativeCpuCapabilitySnapshot({
    required this.avxBit,
    required this.avx2Bit,
    required this.fmaBit,
    required this.osxsaveBit,
    required this.xcr0Low,
  });

  /// Factory baseline fail-closed in caso di detection indeterminata o fallita.
  factory NativeCpuCapabilitySnapshot.baseline() {
    return const NativeCpuCapabilitySnapshot(
      avxBit: false,
      avx2Bit: false,
      fmaBit: false,
      osxsaveBit: false,
      xcr0Low: 0,
    );
  }
}

/// Trasforma lo snapshot delle feature CPUID/XCR0 nell'insieme di tag identificativi.
Set<String> classifyCpuFeatures(NativeCpuCapabilitySnapshot snapshot) {
  final stateEnabled = snapshot.osxsaveBit && (snapshot.xcr0Low & 0x6) == 0x6;

  final avxUsable = snapshot.avxBit && stateEnabled;
  final avx2Usable = snapshot.avx2Bit && avxUsable;
  final fmaUsable = snapshot.fmaBit && avxUsable;

  return Set.unmodifiable({
    'x64',
    'sse',
    'sse2',
    'sse3',
    'ssse3',
    'sse41',
    'sse4.1',
    'sse42',
    'sse4.2',
    if (avxUsable) 'avx',
    if (avx2Usable) 'avx2',
    if (fmaUsable) 'fma',
  });
}

/// Contratto astratto per la rilevazione hardware delle funzionalità e capability della CPU.
abstract interface class CpuFeatureDetector {
  /// Rileva ed estrae l'insieme delle estensioni vettoriali ed istruzioni supportate dalla CPU ospitante.
  Future<Set<String>> detectCpuFeatures();
}

/// Implementazione predefinita per Windows x64: esegue CPUID e XGETBV nel
/// processo dell'app (fail-closed).
///
/// Non avvia altri programmi: PowerShell, usato in precedenza, su un PC lento
/// poteva superare ogni attesa e far scartare tutte le varianti del runtime.
final class DefaultCpuFeatureDetector implements CpuFeatureDetector {
  const DefaultCpuFeatureDetector({CpuCapabilityProbe probe = _probeWindowsX64})
      : _probe = probe;

  final CpuCapabilityProbe _probe;

  @override
  Future<Set<String>> detectCpuFeatures() async {
    try {
      return classifyCpuFeatures(_probe());
    } catch (_) {
      return classifyCpuFeatures(NativeCpuCapabilitySnapshot.baseline());
    }
  }
}

/// `void cpuid(int leaf, int subleaf, uint32* out)`: out = eax, ebx, ecx, edx.
const _cpuidCode = [
  0x53, //                   push rbx
  0x89, 0xC8, //             mov eax, ecx
  0x89, 0xD1, //             mov ecx, edx
  0x0F, 0xA2, //             cpuid
  0x41, 0x89, 0x00, //       mov [r8], eax
  0x41, 0x89, 0x58, 0x04, // mov [r8+4], ebx
  0x41, 0x89, 0x48, 0x08, // mov [r8+8], ecx
  0x41, 0x89, 0x50, 0x0C, // mov [r8+12], edx
  0x5B, //                   pop rbx
  0xC3, //                   ret
];

/// `void xgetbv0(int unused, uint32* out)`: out = XCR0 basso, XCR0 alto.
const _xgetbvCode = [
  0x49, 0x89, 0xD0, //       mov r8, rdx (xgetbv sovrascrive rdx)
  0x31, 0xC9, //             xor ecx, ecx
  0x0F, 0x01, 0xD0, //       xgetbv
  0x41, 0x89, 0x00, //       mov [r8], eax
  0x41, 0x89, 0x50, 0x04, // mov [r8+4], edx
  0xC3, //                   ret
];

const _pageSize = 4096;
const _xgetbvOffset = 64;
const _memCommitReserve = 0x3000;
const _memRelease = 0x8000;
const _pageReadWrite = 0x04;
const _pageExecuteRead = 0x20;

NativeCpuCapabilitySnapshot _probeWindowsX64() {
  // Il codice macchina vale solo per Windows x64.
  if (Abi.current() != Abi.windowsX64) {
    return NativeCpuCapabilitySnapshot.baseline();
  }

  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final virtualAlloc = kernel32.lookupFunction<
      Pointer<Uint8> Function(Pointer<Void>, IntPtr, Uint32, Uint32),
      Pointer<Uint8> Function(Pointer<Void>, int, int, int)>('VirtualAlloc');
  final virtualProtect = kernel32.lookupFunction<
      Int32 Function(Pointer<Uint8>, IntPtr, Uint32, Pointer<Uint32>),
      int Function(
          Pointer<Uint8>, int, int, Pointer<Uint32>)>('VirtualProtect');
  final virtualFree = kernel32.lookupFunction<
      Int32 Function(Pointer<Uint8>, IntPtr, Uint32),
      int Function(Pointer<Uint8>, int, int)>('VirtualFree');

  final code =
      virtualAlloc(nullptr, _pageSize, _memCommitReserve, _pageReadWrite);
  final data =
      virtualAlloc(nullptr, _pageSize, _memCommitReserve, _pageReadWrite);
  try {
    if (code == nullptr || data == nullptr) {
      return NativeCpuCapabilitySnapshot.baseline();
    }
    final bytes = code.asTypedList(_pageSize);
    bytes.setAll(0, _cpuidCode);
    bytes.setAll(_xgetbvOffset, _xgetbvCode);
    final out = data.cast<Uint32>();
    // La pagina non è mai scrivibile ed eseguibile insieme.
    if (virtualProtect(code, _pageSize, _pageExecuteRead, out) == 0) {
      return NativeCpuCapabilitySnapshot.baseline();
    }

    final cpuid = code
        .cast<NativeFunction<Void Function(Int32, Int32, Pointer<Uint32>)>>()
        .asFunction<void Function(int, int, Pointer<Uint32>)>();
    final xgetbv = (code + _xgetbvOffset)
        .cast<NativeFunction<Void Function(Int32, Pointer<Uint32>)>>()
        .asFunction<void Function(int, Pointer<Uint32>)>();

    cpuid(0, 0, out);
    final maxLeaf = out[0];
    cpuid(1, 0, out);
    final leaf1Ecx = out[2];
    var leaf7Ebx = 0;
    if (maxLeaf >= 7) {
      cpuid(7, 0, out);
      leaf7Ebx = out[1];
    }
    // Senza OSXSAVE l'istruzione XGETBV farebbe terminare il processo.
    final osxsave = leaf1Ecx & (1 << 27) != 0;
    var xcr0Low = 0;
    if (osxsave) {
      xgetbv(0, out);
      xcr0Low = out[0];
    }

    return NativeCpuCapabilitySnapshot(
      avxBit: leaf1Ecx & (1 << 28) != 0,
      avx2Bit: leaf7Ebx & (1 << 5) != 0,
      fmaBit: leaf1Ecx & (1 << 12) != 0,
      osxsaveBit: osxsave,
      xcr0Low: xcr0Low,
    );
  } finally {
    if (code != nullptr) virtualFree(code, 0, _memRelease);
    if (data != nullptr) virtualFree(data, 0, _memRelease);
  }
}
