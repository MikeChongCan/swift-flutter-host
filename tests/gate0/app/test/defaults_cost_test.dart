import 'package:flutter_test/flutter_test.dart';
import 'package:gate0/defaults_cost.dart';

void main() {
  test('uses both middle samples, nearest rank p95 and maximum', () {
    final times = List.generate(200, (i) => (200 - i) * 1000000);
    expect(defaultsStatistics(times), 'median=100.500 p95=190.000 max=200.000 ms');
    expect(times.first, 200000000);
    expect(missedVsyncs([0, 16667, 50000, 100000], 60), 3);
    expect(missedVsyncs([0, 8333, 16667, 25000], 120), 0);
  });

  testWidgets('every tick writes once and the gap after the final write counts', (tester) async {
    final calls = <int>[], lines = <String>[], values = <int>[];
    final done = profileDefaults((step) {
      calls.add(step);
      return step == 0 ? 321 : 1000000;
    }, lines.add, values.add);
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(microseconds: 16667));
      expect(values, List.generate(i + 1, (n) => n + 1));
    }
    await tester.pump(const Duration(milliseconds: 50));
    await done;
    final single = List.generate(200, (i) => i + 1);
    expect(calls, [-5, ...single, 0, -200, ...single, 0, ...List.generate(60, (i) => 201 + i), 0]);
    expect(lines[0], contains('keys-5 PASS n=200'));
    expect(lines[1], contains('keys-200 PASS n=200'));
    expect(lines[2], contains('slider PASS n=60'));
    expect(lines[2], contains('missed=2 '));
    expect(lines.last, 'GATE defaults-cost DONE 3/3');
  });

  testWidgets('a short or stale plist cannot pass on setter timings alone', (tester) async {
    final lines = <String>[];
    final done = profileDefaults((step) => step == 0 ? -1 : 1, lines.add, (_) {});
    await tester.pumpAndSettle();
    await done;
    expect(lines.where((line) => line.contains(' FAIL ')), hasLength(3));
    expect(lines.last, 'GATE defaults-cost DONE 0/3');
  });
}
