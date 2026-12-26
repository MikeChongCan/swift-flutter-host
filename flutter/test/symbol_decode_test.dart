import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/material_bounds.dart';

void main() {
  test('constant Material rows cover seven weights with nonempty ink', () {
    final clock = Stopwatch()..start();
    final row = materialBounds['star.fill'] ?? materialBounds['star']!;
    final left = row.codeUnitAt(0) - materialBias;
    clock.stop();
    print('first Material lookup ${clock.elapsedMicroseconds} us');
    expect(left, lessThan(row.codeUnitAt(2) - materialBias));
    for (final bounds in materialBounds.values) {
      expect(bounds.length, 28);
      for (var i = 0; i < bounds.length; i += 4) {
        expect(bounds.codeUnitAt(i), lessThan(bounds.codeUnitAt(i + 2)));
        expect(bounds.codeUnitAt(i + 1), lessThan(bounds.codeUnitAt(i + 3)));
      }
    }
  });
}
