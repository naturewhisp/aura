import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _GetDiskFreeSpaceNative = Int32 Function(
  Pointer<Utf16>,
  Pointer<Uint64>,
  Pointer<Uint64>,
  Pointer<Uint64>,
);
typedef _GetDiskFreeSpace = int Function(
  Pointer<Utf16>,
  Pointer<Uint64>,
  Pointer<Uint64>,
  Pointer<Uint64>,
);

/// Byte liberi per l'utente sul volume di [directory], che deve esistere.
/// `null` se non si può sapere o fuori da Windows.
int? freeDiskSpace(String directory) {
  if (!Platform.isWindows) return null;
  try {
    final getDiskFreeSpace = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<_GetDiskFreeSpaceNative, _GetDiskFreeSpace>(
      'GetDiskFreeSpaceExW',
    );
    return using((arena) {
      final path = directory.toNativeUtf16(allocator: arena);
      final free = arena<Uint64>();
      final ok = getDiskFreeSpace(path, free, nullptr, nullptr) != 0;
      return ok ? free.value : null;
    });
  } catch (_) {
    return null;
  }
}
