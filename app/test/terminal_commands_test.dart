import 'dart:io';

import 'package:aura_app/src/screens/operational_manual_screen.dart';
import 'package:aura_app/src/screens/terminal_screen.dart';
import 'package:aura_app/src/session/active_session.dart';
import 'package:aura_app/src/session/session_repository.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_core/aura_testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Comandi scritti nel terminale e avvisi pratici del canale.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late _Repository repository;
  late GameControllerNotifier notifier;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('aura_comandi');
    repository = _Repository();
    notifier = GameControllerNotifier(
      bridge: MockInferenceBridge(),
      initialState: GameState.initial(
        sessionId: 'test-comandi',
        aiIdentityId: 'panopticon',
        targetObjectiveId: 'containment_grid_override',
      ),
      sessionRepository: repository,
      customStoragePath: dir.path,
    )..switchScreen('terminal');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 672);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GameControllerProvider(
      notifier: notifier,
      child: MaterialApp(home: TerminalScreen(notifier: notifier)),
    ));
    await tester.pump();
  }

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField).last, text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    notifier.dispose();
  }

  testWidgets('un comando sconosciuto mostra quelli disponibili',
      (tester) async {
    await open(tester);
    await send(tester, '/pippo');
    expect(find.textContaining('Il comando /pippo non esiste'), findsOneWidget);
    expect(notifier.gameStateNotifier.value.turnCount, 0);
    await close(tester);
  });

  testWidgets('/Menu con la maiuscola torna al menu', (tester) async {
    await open(tester);
    await send(tester, '/Menu');
    expect(notifier.currentScreen, 'menu');
    await close(tester);
  });

  for (final command in ['/help', '/aiuto', '/Manuale']) {
    testWidgets('$command apre il manuale', (tester) async {
      await open(tester);
      await send(tester, command);
      expect(find.byType(OperationalManualScreen), findsOneWidget);
      await close(tester);
    });
  }

  testWidgets('se la partita non si salva, /menu avvisa prima di uscire',
      (tester) async {
    repository.full = true;
    await open(tester);
    await send(tester, '/menu');
    expect(notifier.currentScreen, 'terminal');
    expect(find.textContaining('PARTITA NON SALVATA'), findsOneWidget);

    await send(tester, '/menu');
    expect(notifier.currentScreen, 'menu');
    await close(tester);
  });

  testWidgets('il riepilogo finale mostra che il testo continua sotto',
      (tester) async {
    final state = notifier.gameStateNotifier.value;
    notifier.gameStateNotifier.value = state.copyWith(
        turnCount: 3, metrics: state.metrics.copyWith(alertLevel: 100));
    await open(tester);
    for (var i = 0; i < 17; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    tester.view.physicalSize = const Size(1280, 520);
    await tester.pump();
    await tester.ensureVisible(find.text('ANALYZE FAILURE & REPORT'));
    await tester.tap(find.text('ANALYZE FAILURE & REPORT'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final bar = tester.widget<RawScrollbar>(
        find.byKey(const Key('session_summary_scrollbar')));
    expect(bar.thumbVisibility, isTrue);
    expect(bar.controller!.position.maxScrollExtent, greaterThan(0));
    await close(tester);
  });
}

class _Repository implements SessionRepository {
  bool full = false;

  @override
  Future<bool> exists() async => false;

  @override
  Future<ActiveSession?> load() async => null;

  @override
  Future<void> save(ActiveSession session) async {
    if (full) throw const FileSystemException('disco pieno');
  }

  @override
  Future<void> delete() async {}
}
