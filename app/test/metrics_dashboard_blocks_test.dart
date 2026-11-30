import 'package:aura_app/src/widgets/metrics_dashboard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  int blocks(double value, double display) =>
      MetricsDashboard.filledGaugeBlocks(value: value, displayValue: display);

  test('un’allerta maggiore di zero accende almeno un blocco', () {
    expect(blocks(0, 0), 0);
    expect(blocks(3, 3 / 85 * 100), 1);
    expect(blocks(1, 1.2), 1);
  });

  test('arrotondamento ordinario e nessun pieno prima del 100%', () {
    expect(blocks(50, 50), 5);
    expect(blocks(96, 96), 9);
    expect(blocks(100, 100), 10);
  });
}
