import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:aura_core/aura_core.dart';
import 'package:aura_app/src/session/active_session.dart';
import 'package:aura_app/src/session/file_session_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late FileSessionRepository repo;
  late GameState sampleState;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('aura_session_test_');
    repo = FileSessionRepository(basePath: tempDir.path);
    sampleState = GameState.initial(
      sessionId: 'repo-session-xyz',
      aiIdentityId: 'panopticon',
      targetObjectiveId: 'containment_grid_override',
    );
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('FileSessionRepository', () {
    test('1. exists false se file assente', () async {
      final exists = await repo.exists();
      expect(exists, isFalse);
    });

    test('2. load null se file assente', () async {
      final result = await repo.load();
      expect(result, isNull);
    });

    test('3. save crea directory', () async {
      final subDir = Directory('${tempDir.path}/deep/nested/dir');
      final nestedRepo = FileSessionRepository(basePath: subDir.path);

      final session = ActiveSession.current(
        state: sampleState,
        difficultyLevel: 'standard',
        hintsUsed: 0,
      );

      await nestedRepo.save(session);
      expect(subDir.existsSync(), isTrue);
    });

    test('4. save crea active_session.json', () async {
      final session = ActiveSession.current(
        state: sampleState,
        difficultyLevel: 'hard',
        hintsUsed: 1,
      );

      await repo.save(session);

      final file = File('${tempDir.path}/active_session.json');
      expect(file.existsSync(), isTrue);
    });

    test('5. il JSON scritto contiene schema_version = 1', () async {
      final session = ActiveSession.current(
        state: sampleState,
        difficultyLevel: 'hard',
        hintsUsed: 1,
      );

      await repo.save(session);

      final file = File('${tempDir.path}/active_session.json');
      final content = await file.readAsString();
      final json = jsonDecode(content) as Map<String, dynamic>;

      expect(json['schema_version'], equals(1));
      expect(json['difficulty_level'], equals('hard'));
      expect(json['hints_used'], equals(1));
    });

    test('6. save/load round-trip', () async {
      final session = ActiveSession.current(
        state: sampleState.copyWith(turnCount: 12),
        difficultyLevel: 'easy',
        hintsUsed: 4,
      );

      await repo.save(session);
      final loaded = await repo.load();

      expect(loaded, isNotNull);
      expect(loaded!.schemaVersion, equals(1));
      expect(loaded.state.sessionId, equals(sampleState.sessionId));
      expect(loaded.state.turnCount, equals(12));
      expect(loaded.difficultyLevel, equals('easy'));
      expect(loaded.hintsUsed, equals(4));
    });

    test('7. sovrascrittura file esistente', () async {
      final first = ActiveSession.current(
        state: sampleState,
        difficultyLevel: 'standard',
        hintsUsed: 0,
      );
      await repo.save(first);

      final second = ActiveSession.current(
        state: sampleState.copyWith(turnCount: 2),
        difficultyLevel: 'hard',
        hintsUsed: 5,
      );
      await repo.save(second);

      final loaded = await repo.load();
      expect(loaded!.state.turnCount, equals(2));
      expect(loaded.difficultyLevel, equals('hard'));
      expect(loaded.hintsUsed, equals(5));
    });

    test('8. delete file esistente', () async {
      final session = ActiveSession.current(
        state: sampleState,
        difficultyLevel: 'standard',
        hintsUsed: 0,
      );
      await repo.save(session);

      final file = File('${tempDir.path}/active_session.json');
      expect(file.existsSync(), isTrue);

      await repo.delete();
      expect(file.existsSync(), isFalse);
      expect(await repo.exists(), isFalse);
    });

    test('9. delete idempotente (file assente non lancia errori)', () async {
      final file = File('${tempDir.path}/active_session.json');
      expect(file.existsSync(), isFalse);

      await expectLater(repo.delete(), completes);
    });

    test('10. envelope legacy caricato correttamente', () async {
      final legacyEnvelope = {
        'state': sampleState.toJson(),
        'difficulty_level': 'easy',
        'hints_used': 2,
      };

      final file = File('${tempDir.path}/active_session.json');
      await file.writeAsString(jsonEncode(legacyEnvelope));

      final loaded = await repo.load();
      expect(loaded, isNotNull);
      expect(loaded!.schemaVersion, equals(1));
      expect(loaded.state.sessionId, equals(sampleState.sessionId));
      expect(loaded.difficultyLevel, equals('easy'));
      expect(loaded.hintsUsed, equals(2));
    });

    test('11. raw GameState legacy caricato correttamente', () async {
      final file = File('${tempDir.path}/active_session.json');
      await file.writeAsString(jsonEncode(sampleState.toJson()));

      final loaded = await repo.load();
      expect(loaded, isNotNull);
      expect(loaded!.schemaVersion, equals(1));
      expect(loaded.state.sessionId, equals(sampleState.sessionId));
      expect(loaded.difficultyLevel, equals('standard'));
      expect(loaded.hintsUsed, equals(0));
    });

    test('12. JSON malformato propaga FormatException', () async {
      final file = File('${tempDir.path}/active_session.json');
      await file.writeAsString('{ malformed json ');

      expect(
        () async => await repo.load(),
        throwsA(isA<FormatException>()),
      );
    });

    test('13a. Root JSON array [] propaga FormatException', () async {
      final file = File('${tempDir.path}/active_session.json');
      await file.writeAsString('[1, 2, 3]');

      expect(
        () async => await repo.load(),
        throwsA(isA<FormatException>()),
      );
    });

    test('13b. Root JSON stringa propaga FormatException', () async {
      final file = File('${tempDir.path}/active_session.json');
      await file.writeAsString('"active-session-text"');

      expect(
        () async => await repo.load(),
        throwsA(isA<FormatException>()),
      );
    });

    test('13c. Root JSON numero propaga FormatException', () async {
      final file = File('${tempDir.path}/active_session.json');
      await file.writeAsString('12345');

      expect(
        () async => await repo.load(),
        throwsA(isA<FormatException>()),
      );
    });

    test('14. versione futura propaga FormatException', () async {
      final file = File('${tempDir.path}/active_session.json');
      final futureEnvelope = {
        'schema_version': 2,
        'state': sampleState.toJson(),
      };
      await file.writeAsString(jsonEncode(futureEnvelope));

      expect(
        () async => await repo.load(),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Unsupported active session schema version: 2'),
          ),
        ),
      );
    });
  });

  group('salvataggi interrotti e sovrapposti', () {
    ActiveSession atTurn(int turn, {int padding = 0}) => ActiveSession.current(
          state: sampleState.copyWith(
              turnCount: turn, sessionId: 'sessione-${'x' * padding}'),
          difficultyLevel: 'standard',
          hintsUsed: 0,
        );

    File sessionFile() => File('${tempDir.path}/active_session.json');
    List<String> names() => [
          for (final entry in tempDir.listSync())
            entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty)
        ];

    test('memoria piena a metà scrittura: resta la partita di prima', () async {
      await repo.save(atTurn(1));

      final disk = _FullDisk();
      await IOOverrides.runWithIOOverrides(
          () => expectLater(
              repo.save(atTurn(2)), throwsA(isA<FileSystemException>())),
          disk);
      expect(disk.writes, 1);
      expect((await repo.load())!.state.turnCount, 1);

      // Liberato lo spazio si torna a salvare.
      await repo.save(atTurn(3));
      expect((await repo.load())!.state.turnCount, 3);
      expect(names(), ['active_session.json']);
    });

    test('salvataggi concorrenti: finiscono in ordine e vince l\'ultimo',
        () async {
      final order = <int>[];
      await Future.wait([
        // Lunghezze diverse: una scrittura mista darebbe JSON non valido.
        for (var i = 0; i < 20; i++)
          repo
              .save(atTurn(i, padding: 200000 - i * 10000))
              .then((_) => order.add(i))
      ]);
      expect(order, [for (var i = 0; i < 20; i++) i]);
      expect((await repo.load())!.state.turnCount, 19);
      expect(names(), ['active_session.json']);
    });

    test('un salvataggio fallito non blocca quelli in coda', () async {
      // La destinazione è una cartella non vuota: non si può sostituire.
      final obstacle = Directory(sessionFile().path)..createSync();
      File('${obstacle.path}/x').createSync();
      final first = repo.save(atTurn(1));
      final second = repo.save(atTurn(2));
      await first.then<void>((_) => fail('doveva fallire'),
          onError: (_) => obstacle.deleteSync(recursive: true));
      await second;
      expect((await repo.load())!.state.turnCount, 2);
    });

    test('eliminazione durante un salvataggio: la partita non riappare',
        () async {
      await repo.save(atTurn(1));
      final saving = repo.save(atTurn(2, padding: 2000000));
      final deleting = repo.delete();
      await Future.wait([saving, deleting]);
      expect(await repo.exists(), isFalse);
      expect(names(), isEmpty);
    });

    test('salvataggio chiesto dopo l\'eliminazione: la partita nuova resta',
        () async {
      await repo.save(atTurn(1));
      await Future.wait([repo.delete(), repo.save(atTurn(2))]);
      expect((await repo.load())!.state.turnCount, 2);
    });

    test('eliminazione bloccata un attimo da un altro programma: si riprova',
        () async {
      await repo.save(atTurn(1));
      final disk = _BusyFile();
      await IOOverrides.runWithIOOverrides(() => repo.delete(), disk);
      expect(disk.refusals, 1);
      expect(await repo.exists(), isFalse);
    });

    test('l\'eliminazione toglie anche i resti di un salvataggio interrotto',
        () async {
      await repo.save(atTurn(1));
      await IOOverrides.runWithIOOverrides(
          () => expectLater(
              repo.save(atTurn(2)), throwsA(isA<FileSystemException>())),
          _FullDisk());
      await repo.delete();
      expect(await repo.exists(), isFalse);
      expect(await repo.load(), isNull);
      expect(names(), isEmpty);
    });
  });
}

/// Disco che si riempie: ogni scrittura si ferma a metà con un errore.
final class _FullDisk extends IOOverrides {
  int writes = 0;

  @override
  File createFile(String path) => _FullDiskFile(super.createFile(path), this);
}

final class _FullDiskFile extends _FileProxy {
  _FullDiskFile(super.file, this._disk);

  final _FullDisk _disk;

  @override
  Future<File> writeAsString(String contents,
      {FileMode mode = FileMode.write,
      Encoding encoding = utf8,
      bool flush = false}) async {
    _disk.writes++;
    await _file.writeAsString(contents.substring(0, contents.length ~/ 2));
    throw FileSystemException('Spazio esaurito', path);
  }
}

/// File che il sistema rifiuta di eliminare la prima volta.
final class _BusyFile extends IOOverrides {
  int refusals = 0;

  @override
  File createFile(String path) => _BusyFileProxy(super.createFile(path), this);
}

final class _BusyFileProxy extends _FileProxy {
  _BusyFileProxy(super.file, this._disk);

  final _BusyFile _disk;

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    if (_disk.refusals == 0) {
      _disk.refusals++;
      throw PathAccessException(path, const OSError('File in uso', 32));
    }
    return _file.delete(recursive: recursive);
  }
}

/// File vero di cui le sottoclassi cambiano una sola operazione.
base class _FileProxy implements File {
  _FileProxy(this._file);

  final File _file;

  @override
  String get path => _file.path;

  @override
  Directory get parent => _file.parent;

  @override
  Future<bool> exists() => _file.exists();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
