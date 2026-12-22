@TestOn('windows')
library;

import 'dart:async';

import 'package:aura_app/src/platform/windows/windows_desktop_window_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// window_manager salva lo stile della finestra prima dello schermo intero: se la
/// finestra è ancora nascosta, lo riscrive poi senza WS_VISIBLE.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');

  late List<String> calls;
  late bool visible;
  late bool showAsked;

  /// Letture di `isVisible` prima che `show` faccia effetto: nel plugin è
  /// asincrono (ShowWindowAsync). `null`: la finestra non diventa mai visibile.
  int? readsBeforeVisible;

  setUp(() {
    calls = [];
    visible = false;
    showAsked = false;
    readsBeforeVisible = 3;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'show':
          showAsked = true;
        case 'isVisible':
          final left = readsBeforeVisible;
          if (showAsked && left != null) {
            if (left == 0) visible = true;
            readsBeforeVisible = left - 1;
          }
          return visible;
        case 'getBounds':
          return {'x': 0.0, 'y': 0.0, 'width': 1280.0, 'height': 720.0};
        case 'isMinimized' || 'isMaximized' || 'isFullScreen':
          return false;
      }
      return true;
    });
  });

  tearDown(() =>
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  test('initialize termina solo dopo il primo fotogramma, a finestra visibile',
      () async {
    final firstFrame = Completer<void>();
    final controller = WindowsDesktopWindowController(
      waitForFirstFrame: () => firstFrame.future,
    );
    var done = false;
    final initialization = controller.initialize().then((_) => done = true);

    await pumpEventQueue();
    expect(done, isFalse);
    expect(calls, isNot(contains('show')));

    firstFrame.complete();
    await initialization;
    expect(visible, isTrue);

    await controller.enterBorderlessFullscreen();
    expect(calls.indexOf('setFullScreen'),
        greaterThan(calls.lastIndexOf('isVisible')));
    await controller.dispose();
  });

  test('una finestra già visibile non viene mostrata di nuovo', () async {
    visible = true;
    final controller = WindowsDesktopWindowController(
      waitForFirstFrame: () async {},
    );
    await controller.initialize();
    expect(calls, contains('isVisible'));
    expect(calls, isNot(contains('show')));
    await controller.dispose();
  });

  test('se la finestra non compare, initialize termina lo stesso', () async {
    readsBeforeVisible = null;
    final controller = WindowsDesktopWindowController(
      waitForFirstFrame: () async {},
    );
    await controller.initialize();
    expect(calls, contains('show'));
    expect(visible, isFalse);
    await controller.dispose();
  });
}
