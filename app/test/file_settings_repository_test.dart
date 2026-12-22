import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:aura_app/src/settings/app_settings.dart';
import 'package:aura_app/src/settings/file_settings_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late FileSettingsRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('aura_settings_test_');
    repo = FileSettingsRepository(basePath: tempDir.path);
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('FileSettingsRepository', () {
    test('1. load restituisce null se settings.json non esiste', () async {
      final result = await repo.load();
      expect(result, isNull);
    });

    test('2. save crea la directory se non esiste', () async {
      final subDir = Directory('${tempDir.path}/sub/dir');
      final repoInSub = FileSettingsRepository(basePath: subDir.path);

      await repoInSub.save(AppSettings.defaults());

      expect(subDir.existsSync(), isTrue);
    });

    test('3. save crea settings.json', () async {
      await repo.save(AppSettings.defaults());

      final file = File('${tempDir.path}/settings.json');
      expect(file.existsSync(), isTrue);
    });

    test('4. load dopo save restituisce lo stesso aggregate', () async {
      const original = AppSettings(
        evaluatorModelId: 'test/evaluator',
        actorModelId: 'test/actor',
        reasoningEnabled: true,
        conciseReasoning: false,
        shaderEnabled: false,
        audioEnabled: false,
        defaultDifficulty: 'hard',
        userCustomizedModels: true,
      );

      await repo.save(original);
      final loaded = await repo.load();

      expect(loaded, equals(original));
    });

    test('5. File legacy con solo difficulty_level', () async {
      final file = File('${tempDir.path}/settings.json');
      await file.writeAsString('{"difficulty_level":"easy"}');

      final loaded = await repo.load();
      expect(loaded, isNotNull);
      expect(loaded!.defaultDifficulty, equals('easy'));
    });

    test('6. JSON malformato propaga FormatException', () async {
      final file = File('${tempDir.path}/settings.json');
      await file.writeAsString('{ invalid json }');

      expect(
        () async => await repo.load(),
        throwsA(isA<FormatException>()),
      );
    });

    test('7a. Root JSON array [] propaga FormatException', () async {
      final file = File('${tempDir.path}/settings.json');
      await file.writeAsString('[1, 2, 3]');

      expect(
        () async => await repo.load(),
        throwsA(isA<FormatException>()),
      );
    });

    test('7b. Root JSON stringa propaga FormatException', () async {
      final file = File('${tempDir.path}/settings.json');
      await file.writeAsString('"solo una stringa"');

      expect(
        () async => await repo.load(),
        throwsA(isA<FormatException>()),
      );
    });

    test('7c. Root JSON numero propaga FormatException', () async {
      final file = File('${tempDir.path}/settings.json');
      await file.writeAsString('123');

      expect(
        () async => await repo.load(),
        throwsA(isA<FormatException>()),
      );
    });

    test('8. Tipo errato di una chiave propaga FormatException', () async {
      final file = File('${tempDir.path}/settings.json');
      await file.writeAsString('{"shader_enabled": "yes"}');

      expect(
        () async => await repo.load(),
        throwsA(isA<FormatException>()),
      );
    });

    test('9. Sovrascrittura di un file esistente', () async {
      final first = AppSettings.defaults();
      await repo.save(first);

      final second = first.copyWith(defaultDifficulty: 'hard');
      await repo.save(second);

      final loaded = await repo.load();
      expect(loaded!.defaultDifficulty, equals('hard'));
    });

    group('salvataggi sovrapposti e interrotti', () {
      AppSettings numbered(int i) =>
          AppSettings.defaults().copyWith(evaluatorModelId: 'modello-$i');

      File settingsFile() => File('${tempDir.path}/settings.json');
      List<String> names() => [
            for (final entry in tempDir.listSync())
              entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty)
          ];

      test('vince l\'ultimo, e ogni salvataggio si conclude', () async {
        await Future.wait([
          // Lunghezze diverse: una scrittura mista darebbe JSON non valido.
          for (var i = 0; i < 20; i++)
            repo.save(
                numbered(i).copyWith(actorModelId: 'x' * (4000 - i * 200)))
        ]);
        expect((await repo.load())!.evaluatorModelId, 'modello-19');
        expect(names(), ['settings.json']);
      });

      test('si salva lo stato di quando è stato chiesto, in ordine', () async {
        final order = <int>[];
        await Future.wait([
          for (var i = 0; i < 5; i++)
            repo.save(numbered(i)).then((_) => order.add(i))
        ]);
        expect(order, [0, 1, 2, 3, 4]);
      });

      test('scrittura non riuscita: il file resta quello di prima', () async {
        await repo.save(numbered(1));
        // Una cartella al posto del file temporaneo impedisce di scriverlo.
        final obstacle = Directory('${settingsFile().path}.tmp')..createSync();
        await expectLater(
            repo.save(numbered(2)), throwsA(isA<FileSystemException>()));
        expect((await repo.load())!.evaluatorModelId, 'modello-1');

        obstacle.deleteSync();
        await repo.save(numbered(3));
        expect((await repo.load())!.evaluatorModelId, 'modello-3');
      });

      test('un salvataggio fallito non blocca quelli in coda', () async {
        // La destinazione è una cartella non vuota: non si può sostituire.
        final obstacle = Directory(settingsFile().path)..createSync();
        File('${obstacle.path}/x').createSync();
        final first = repo.save(numbered(1));
        final second = repo.save(numbered(2));
        final removed = first.then<void>((_) => fail('doveva fallire'),
            onError: (_) => obstacle.deleteSync(recursive: true));
        await removed;
        await second;
        expect((await repo.load())!.evaluatorModelId, 'modello-2');
        expect(names(), ['settings.json']);
      });

      test('file tenuto aperto da un altro programma: errore, poi si riprende',
          () async {
        await repo.save(numbered(1));
        final reader = await settingsFile().open();
        try {
          await expectLater(
              repo.save(numbered(2)), throwsA(isA<PathAccessException>()));
          expect((await repo.load())!.evaluatorModelId, 'modello-1');
        } finally {
          await reader.close();
        }
        await repo.save(numbered(3));
        expect((await repo.load())!.evaluatorModelId, 'modello-3');
        expect(names(), ['settings.json']);
      },
          skip: Platform.isWindows
              ? false
              : 'Solo Windows impedisce di sostituire un file aperto');

      test('un file temporaneo rimasto da un\'interruzione è innocuo',
          () async {
        await repo.save(numbered(1));
        final leftover = File('${settingsFile().path}.tmp')
          ..writeAsStringSync('{"evaluator_mod');
        expect((await repo.load())!.evaluatorModelId, 'modello-1');
        await repo.save(numbered(2));
        expect((await repo.load())!.evaluatorModelId, 'modello-2');
        expect(leftover.existsSync(), isFalse);
      });
    });
  });
}
