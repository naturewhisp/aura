import 'dart:ffi';
import 'dart:io';

/// Vero se in questa sessione di Windows esiste il mutex [name]; falso fuori da
/// Windows o se non si può sapere. Non lo crea e non lo trattiene.
bool namedMutexExists(String name) {
  if (!Platform.isWindows) return false;
  try {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final alloc = kernel.lookupFunction<
        Pointer<Uint16> Function(Uint32, IntPtr),
        Pointer<Uint16> Function(int, int)>('LocalAlloc');
    final free = kernel.lookupFunction<Pointer<Void> Function(Pointer<Uint16>),
        Pointer<Void> Function(Pointer<Uint16>)>('LocalFree');
    final open = kernel.lookupFunction<
        IntPtr Function(Uint32, Int32, Pointer<Uint16>),
        int Function(int, int, Pointer<Uint16>)>('OpenMutexW');
    final close =
        kernel.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
            'CloseHandle');

    const zeroInitialized = 0x40; // LPTR: la stringa è già terminata.
    const synchronize = 0x00100000;
    final units = name.codeUnits;
    final text = alloc(zeroInitialized, (units.length + 1) * 2);
    if (text == nullptr) return false;
    try {
      for (var i = 0; i < units.length; i++) {
        text[i] = units[i];
      }
      final handle = open(synchronize, 0, text);
      if (handle == 0) return false;
      close(handle);
      return true;
    } finally {
      free(text);
    }
  } catch (_) {
    return false;
  }
}
