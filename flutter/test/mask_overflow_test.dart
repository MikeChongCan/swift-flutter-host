import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

void main() {
  test('a mask preserves the intersection of two overflowing children', () async {
    // A 140 pt strip centered in a 40 pt frame with a 120 pt mask.
    // On iOS the full 120 pt intersection is visible.
    final w = Writer();
    w.node(1, 0x65, [80, 8, 40, 26], () {});
    w.node(2, 2, [-50, 0, 140, 26], () => w.u32(red));
    w.node(3, 0x66, [-40, 0, 120, 26], () {});
    w.node(4, 2, [0, 0, 120, 26], () => w.u32(0xffffffff));
    w..children(0, [1])..children(1, [2, 3])..children(3, [4]);
    final sample = await pixels(Scene()..apply(w.batch(minor: 2)), scale: 0.5);
    for (var x = 0; x < 100; x++) {
      expect(sample(x, 10), x >= 20 && x < 80 ? red : clear, reason: 'x=$x');
    }
  });

  test('an offset mask can reveal content entirely outside the layout frame', () async {
    // On iOS a 108 pt strip inside a 16 pt frame extends 54 pt each way.
    // A 36 pt mask centered 44 pt to the left reveals the range -54 to -26.
    final w = Writer();
    w.node(1, 0x65, [92, 8, 16, 26], () {});
    w.node(2, 2, [-46, 0, 108, 26], () => w.u32(blue));
    w.node(3, 0x66, [-54, 0, 36, 26], () {});
    w.node(4, 2, [0, 0, 36, 26], () => w.u32(0xffffffff));
    w..children(0, [1])..children(1, [2, 3])..children(3, [4]);
    final sample = await pixels(Scene()..apply(w.batch(minor: 2)), scale: 0.5);
    for (var x = 0; x < 100; x++) {
      expect(sample(x, 10), x >= 23 && x < 37 ? blue : clear, reason: 'x=$x');
    }
  });
}
