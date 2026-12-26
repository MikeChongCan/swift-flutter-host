import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'capsule_test.dart' show capsule;
import 'curve_test.dart' show oval, shape;
import 'drawing.dart';
import 'writer.dart';

void rounded(Writer w) {
  w
    ..i32(10)
    ..u8(0)
    ..f32s([40, 10]);
  void corner(List<double> points) => w
    ..u8(1)
    ..f32s(points.sublist(0, 2))
    ..u8(3)
    ..f32s(points.sublist(2));
  corner([40, 15, 40, 17.761424, 37.761424, 20, 35, 20]);
  corner([5, 20, 2.238576, 20, 0, 17.761424, 0, 15]);
  corner([0, 5, 0, 2.238576, 2.238576, 0, 5, 0]);
  corner([35, 0, 37.761424, 0, 40, 2.238576, 40, 5]);
  w.u8(4);
}

Scene threeChildren() {
  final w = Writer();
  w.node(1, 7, [4, 4, 64, 20], () => capsule(w));
  for (final id in [2, 3, 4]) {
    w.node(id, 2, [0, 0, 64, 20], () => w.u32(red));
  }
  w
    ..children(1, [2, 3, 4])
    ..children(0, [1]);
  return Scene()..apply(w.batch());
}

void main() {
  test('ordinary shapes and clips need no extra canvas work', () {
    List<Symbol> calls(Scene scene) {
      final canvas = TestRecordingCanvas();
      scene.paint(canvas);
      expect(canvas.getSaveCount(), 0);
      return [for (final call in canvas.invocations) call.invocation.memberName];
    }

    // Count the root and the scene nodes, including saves and translations.
    // With filtered layers these took 11, 54 and 7 calls including transform reads.
    const enter = [#save, #translate];
    final rect = calls(shape(40, 20, rounded));
    expect(rect, [...enter, ...enter, #drawPath, #restore, #restore]); // 7
    final clip = calls(threeChildren());
    expect(clip, [
      ...enter, ...enter, #clipPath,
      for (var i = 0; i < 3; i++) ...[...enter, #drawRect, #restore],
      #restore, #restore,
    ]); // 19
    final circle = calls(shape(20, 20, (w) => oval(w, 10, 10)));
    expect(circle, [...enter, ...enter, #drawCircle, #restore, #restore]); // 7
  });
}
