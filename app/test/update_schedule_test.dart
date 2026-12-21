import 'package:aura_app/src/updates/update_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 21, 12);

  String ago(Duration d) => now.subtract(d).toIso8601String();

  group('isUpdateCheckDue', () {
    test('mai controllato: dovuto', () {
      expect(isUpdateCheckDue(lastCheckAt: null, now: now), isTrue);
    });

    test('23 ore fa: non dovuto', () {
      expect(
        isUpdateCheckDue(lastCheckAt: ago(const Duration(hours: 23)), now: now),
        isFalse,
      );
    });

    test('25 ore fa: dovuto', () {
      expect(
        isUpdateCheckDue(lastCheckAt: ago(const Duration(hours: 25)), now: now),
        isTrue,
      );
    });

    test('data nel futuro (orologio spostato): dovuto', () {
      expect(
        isUpdateCheckDue(
            lastCheckAt: now.add(const Duration(hours: 2)).toIso8601String(),
            now: now),
        isTrue,
      );
    });

    test('data non interpretabile: dovuto', () {
      expect(isUpdateCheckDue(lastCheckAt: 'xyz', now: now), isTrue);
    });
  });
}
