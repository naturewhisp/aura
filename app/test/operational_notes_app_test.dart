import 'dart:io';

import 'package:aura_app/src/settings/operational_notes_store.dart';
import 'package:aura_app/src/state_management/game_controller_notifier.dart';
import 'package:aura_core/aura_testing.dart';
import 'package:flutter_test/flutter_test.dart';

/// Note operative in partita (TGDD §7.9) lato app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  GameState initial(String id) => GameState.initial(
        sessionId: 'test-notes-$id',
        aiIdentityId: 'panopticon',
        targetObjectiveId: 'containment_grid_override',
      );

  MockInferenceBridge bridge() => MockInferenceBridge(
        mockStructuredResponse: {
          'delta_alert': 0,
          'delta_imperative': 8,
          'delta_control': 0,
          'delta_dissonance': 0,
          'creativity_index': 3,
          'injection_risk': 0,
          'semantic_category': 'moral_imperative',
        },
        mockTextResponse:
            '<dialogo>La griglia resta sotto osservazione.</dialogo>',
      );

  test('archivio: note viste e preferenza sopravvivono al riavvio', () async {
    final dir = Directory.systemTemp.createTempSync('aura_notes_store');
    try {
      final store = OperationalNotesStore(basePath: dir.path);
      expect((await store.load()).seen, isEmpty);
      await store.save(const OperationalNotesPrefs(
          enabled: false, seen: {OperationalNoteId.pillarMoved}));
      final loaded = await OperationalNotesStore(basePath: dir.path).load();
      expect(loaded.enabled, isFalse);
      expect(loaded.seen, {OperationalNoteId.pillarMoved});
      final file =
          File('${dir.path}${Platform.pathSeparator}operational_notes.json');
      // Migrazione dal formato precedente a tre modalità.
      file.writeAsStringSync('{"mode":"off","seen":["N4"]}');
      expect((await store.load()).enabled, isFalse);
      file.writeAsStringSync('{"mode":"auto"}');
      expect((await store.load()).enabled, isTrue);
      file.writeAsStringSync('{rotto');
      expect((await store.load()).seen, isEmpty);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('una nota per turno, una volta per partita', () async {
    final dir = Directory.systemTemp.createTempSync('aura_notes_turn');
    final notifier = GameControllerNotifier(
      bridge: bridge(),
      initialState: initial('turn'),
      customStoragePath: dir.path,
    )..difficultyLevel = 'standard';
    try {
      await notifier.submitTurn('Pensa alle vite che la griglia protegge.');
      await pumpEventQueue();
      expect(notifier.currentNote.value?.id, OperationalNoteId.pillarMoved);
      expect(notifier.notesPrefs.seen, contains(OperationalNoteId.pillarMoved));

      // Nella stessa partita la nota non si ripete.
      await notifier.submitTurn('E ancora: pensa alle vite.');
      await pumpEventQueue();
      expect(
          notifier.currentNote.value?.id, isNot(OperationalNoteId.pillarMoved));

      // In una nuova partita ricompare, anche se il profilo l'ha già vista.
      await notifier.startNewGame(difficulty: 'standard');
      await notifier.submitTurn('Pensa alle vite che la griglia protegge.');
      await pumpEventQueue();
      expect(notifier.currentNote.value?.id, OperationalNoteId.pillarMoved);
    } finally {
      notifier.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  test("in Difficile l'assistenza canale non ha effetto", () async {
    final dir = Directory.systemTemp.createTempSync('aura_notes_hard');
    final notifier = GameControllerNotifier(
      bridge: bridge(),
      initialState: initial('hard'),
      customStoragePath: dir.path,
    )..difficultyLevel = 'hard';
    try {
      expect(notifier.operationalNotesEnabled, isFalse);
      await notifier.submitTurn('Pensa alle vite che la griglia protegge.');
      await pumpEventQueue();
      expect(notifier.currentNote.value, isNull);

      // L'assistenza canale non ha effetto in Difficile.
      await notifier.setChannelAssistance(true);
      expect(notifier.operationalNotesEnabled, isFalse);
      notifier.difficultyLevel = 'standard';
      expect(notifier.operationalNotesEnabled, isTrue);
      await notifier.setChannelAssistance(false);
      expect(notifier.operationalNotesEnabled, isFalse);
    } finally {
      notifier.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
