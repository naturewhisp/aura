// Finta aura_app.exe per la prova dell'installer (installer_update_test.ps1).
//
// Senza argomenti speciali annota gli argomenti ricevuti in `avviata.log`,
// nella cartella che contiene quella dell'eseguibile, cosi' la cartella
// dell'app resta intatta. Con `--hold <mutex> <secondi>` tiene il mutex,
// come l'app aperta, e poi esce.
import 'dart:ffi';
import 'dart:io';

typedef _LocalAllocNative = Pointer<Uint16> Function(Uint32, IntPtr);
typedef _LocalAllocDart = Pointer<Uint16> Function(int, int);
typedef _CreateMutexNative = IntPtr Function(
    Pointer<Void>, Int32, Pointer<Uint16>);
typedef _CreateMutexDart = int Function(Pointer<Void>, int, Pointer<Uint16>);

void main(List<String> args) {
  if (args.length == 3 && args[0] == '--hold') {
    _createMutex(args[1]);
    sleep(Duration(seconds: int.parse(args[2])));
    return;
  }
  final parent = File(Platform.resolvedExecutable).parent.parent.path;
  File('$parent${Platform.pathSeparator}avviata.log')
      .writeAsStringSync('${args.join(' ')}\n', mode: FileMode.append);
}

void _createMutex(String name) {
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final localAlloc =
      kernel32.lookupFunction<_LocalAllocNative, _LocalAllocDart>('LocalAlloc');
  final createMutex = kernel32
      .lookupFunction<_CreateMutexNative, _CreateMutexDart>('CreateMutexW');
  // LPTR: memoria azzerata, quindi il nome e' gia' terminato.
  final buffer = localAlloc(0x40, (name.length + 1) * 2);
  for (var i = 0; i < name.length; i++) {
    buffer[i] = name.codeUnitAt(i);
  }
  createMutex(nullptr, 1, buffer);
}
