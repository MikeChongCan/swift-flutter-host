import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

void oval(Writer w, double x, double y, {double control = 0.5523}) {
  final dx = control * x, dy = control * y;
  w
    ..i32(10)
    ..u8(0)
    ..f32s([x, 0]);
  void arc(List<double> points) {
    w
      ..u8(1)
      ..f32s(points.take(2).toList())
      ..u8(3)
      ..f32s(points.sublist(2));
  }
  arc([x, 0, x + dx, 0, 2 * x, y - dy, 2 * x, y]);
  arc([2 * x, y, 2 * x, y + dy, x + dx, 2 * y, x, 2 * y]);
  arc([x, 2 * y, x - dx, 2 * y, 0, y + dy, 0, y]);
  arc([0, y, 0, y - dy, x - dx, 0, x, 0]);
  w.u8(4);
}

Scene shape(double width, double height, void Function(Writer) path, {double stroke = 0, double scale = 3, List<double> dashes = const []}) {
  final w = Writer();
  w.node(1, 5, [4, 4, width, height], () {
    path(w);
    w
      ..f32s([width, height])
      ..color(stroke == 0 ? red : null)
      ..color(stroke == 0 ? null : red)
      ..line(stroke, dashes: dashes);
  });
  w.children(0, [1]);
  return Scene()
    ..pixelRatio = scale
    ..apply(w.batch());
}

void main() {
  test('only intact circles use the direct circle shader', () {
    List<Symbol> calls(Scene scene) {
      final canvas = TestRecordingCanvas();
      scene.paint(canvas);
      expect(canvas.getSaveCount(), 0);
      return [for (final call in canvas.invocations) call.invocation.memberName];
    }

    for (final stroke in [0.0, 1.5]) {
      final circle = calls(shape(20, 20, (w) => oval(w, 10, 10), stroke: stroke));
      expect(circle, contains(#drawCircle));
      expect(circle, isNot(contains(#saveLayer)));
    }
    expect(calls(shape(20, 10, (w) => oval(w, 10, 5))), contains(#drawOval));
    final dashed = calls(shape(20, 20, (w) => oval(w, 10, 10), stroke: 1, dashes: [2, 2]));
    expect(dashed, contains(#drawPath));
    final custom = calls(shape(20, 20, (w) => oval(w, 10, 10, control: 0.6)));
    expect(custom, contains(#drawPath));
    expect(custom, isNot(contains(#saveLayer)));
    final large = calls(shape(1000, 500, (w) => oval(w, 500, 250, control: 0.6)));
    expect(large, contains(#drawPath));
    expect(large, isNot(contains(#saveLayer)));
  });

  test('snapping can turn a circle into an oval without scaling its stroke', () {
    final scene = shape(20, 20, (w) => oval(w, 10, 10), stroke: 1.5);
    final w = Writer()
      ..op(3, 1)
      ..f32s([4.1, 4.2, 20.1, 20.1]);
    scene.apply(w.batch());
    final canvas = TestRecordingCanvas();
    scene.paint(canvas);
    final call = canvas.invocations.singleWhere((c) => c.invocation.memberName == #drawOval).invocation;
    final bounds = call.positionalArguments.first;
    expect(bounds.width, closeTo(61 / 3, 1e-5));
    expect(bounds.height, closeTo(20, 1e-5));
    expect(call.positionalArguments.last.strokeWidth, 1.5);
  });

  test('circles have a smooth edge on both sides of a stroke', () async {
    for (final stroke in [0.0, 1.5]) {
      final at = await pixels(shape(20, 20, (w) => oval(w, 10, 10), stroke: stroke), scale: 3);
      final levels = <int>{};
      var area = 0.0;
      for (var x = 0; x < 84; x++) {
        for (var y = 0; y < 84; y++) {
          final alpha = at(x, y) >> 24;
          levels.add(alpha);
          area += alpha / 255;
        }
      }
      // iOS 27.3 at 3x gave 24 and 51 intermediate shades and these
      // coverage sums. Skia uses a different antialiasing ramp.
      expect(levels.length, greaterThan(8));
      expect(area, closeTo(stroke == 0 ? 2828.83 : 845.46, 20));
      expect(at(42, 42), stroke == 0 ? red : clear);
      expect(at(42, 12) >> 24, greaterThan(225));
    }
  });

  test('a cubic with the same bounds as a circle keeps its own controls', () async {
    final at = await pixels(shape(20, 20, (w) => oval(w, 10, 10, control: 0)), scale: 3);
    expect(at(23, 23), clear);
    expect(at(32, 32), red);
    expect(at(42, 42), red);
    expect(at(42, 73), clear);
  });

  test('a circle keeps a gradient in the coordinates of the shape', () async {
    final w = Writer();
    w.node(1, 5, [5, 4, 20, 20], () {
      oval(w, 10, 10);
      w
        ..f32s([20, 20])
        ..gradient(0, [0, 0, 1, 0], [(0, red), (1, blue)])
        ..color(null)
        ..line(0);
    });
    w.children(0, [1]);
    final scene = Scene()
      ..pixelRatio = 3
      ..apply(w.batch());
    final at = await pixels(scene, scale: 3);
    expect(at(15, 42), near(red, 15));
    expect(at(45, 42), near(0xFF800080));
    expect(at(74, 42), near(blue, 15));
    expect(at(75, 42), clear);
  });

  test('an oval stays in place and keeps the outside of its stroke', () async {
    final at = await pixels(shape(22, 12, (w) => oval(w, 11, 6), stroke: 2), scale: 3);
    for (final x in [7, 17, 45, 73, 82]) {
      expect(at(x, 30), clear, reason: 'x=$x');
    }
    for (final x in [10, 13, 76, 79]) {
      expect(at(x, 30) >> 24, greaterThan(230), reason: 'x=$x');
    }
  });
}
