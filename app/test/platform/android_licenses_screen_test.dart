import 'dart:convert';

import 'package:aura_app/src/platform/android/android_licenses_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('dichiara i dati inviati a Google e apre i testi delle licenze',
      (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final requested = <String>[];
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final key = utf8.decode(message!.buffer.asUint8List(
        message.offsetInBytes,
        message.lengthInBytes,
      ));
      requested.add(key);
      if (key != 'licenses/ONNX-Runtime-MIT.txt') return null;
      return ByteData.sublistView(utf8.encode('MIT License\nriga due'));
    });
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: AndroidLicensesScreen()));
    expect(find.textContaining('invia però a Google dati tecnici'),
        findsOneWidget);

    await tester.tap(find.text('ONNX RUNTIME (MIT)'));
    await tester.pumpAndSettle();
    expect(find.text('riga due'), findsOneWidget);
    expect(requested, contains('licenses/ONNX-Runtime-MIT.txt'));

    await tester.tap(find.byKey(const Key('mobile_back')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LITERT-LM'));
    await tester.pumpAndSettle();
    expect(find.text('Testo non disponibile.'), findsOneWidget);
  });
}
