import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/shape.dart';
import 'package:swift_host/swift_host.dart';

import 'writer.dart';

const red = 0xFFFF0000, blue = 0xFF0000FF, clear = 0x00000000;

extension on Writer {
  void u32(int value) => bytes((ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List());
  void f32s(List<double> values) => values.forEach(f32);

  void rectangle(double left, double top, double right, double bottom) {
    i32(5);
    for (final (index, point) in [(left, top), (right, top), (right, bottom), (left, bottom)].indexed) {
      u8(index == 0 ? 0 : 1);
      f32s([point.$1, point.$2]);
    }
    u8(4);
  }

  void color(int? value) {
    u8(value == null ? 0 : 1);
    if (value != null) u32(value);
  }

  /// `numbers`: a point, and two more.
  void gradient(int kind, List<double> numbers, List<(double, int)> stops) {
    u8(2);
    u8(kind);
    f32s(numbers);
    i32(stops.length);
    for (final (at, color) in stops) {
      f32(at);
      u32(color);
    }
  }

  void line(double width, {List<double> dashes = const [], double phase = 0}) {
    f32(width);
    u8(0);
    u8(0);
    f32s([10, phase]);
    i32(dashes.length);
    f32s(dashes);
  }

  void node(int id, int kind, List<double> frame, void Function() content) {
    op(1, id);
    op(2, id);
    u8(kind);
    content();
    op(3, id);
    f32s(frame);
  }

  void children(int id, List<int> ids) {
    op(4, id);
    i32(ids.length);
    ids.forEach(i32);
  }
}

/// The colour of one pixel of a scene of 100 x 100.
Future<int Function(int x, int y)> pixels(Scene scene) async {
  final recorder = ui.PictureRecorder();
  scene.paint(ui.Canvas(recorder));
  final image = await recorder.endRecording().toImage(100, 100);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
  return (x, y) {
    final at = 4 * (y * 100 + x);
    return bytes.getUint8(at + 3) << 24 | bytes.getUint8(at) << 16 | bytes.getUint8(at + 1) << 8 | bytes.getUint8(at + 2);
  };
}

Matcher near(int color, [int distance = 4]) => predicate<int>(
  (value) => [0, 8, 16, 24].every((shift) => ((value >> shift & 255) - (color >> shift & 255)).abs() <= distance),
  'is near 0x${color.toRadixString(16)}',
);

/// One shape that fills the scene.
Scene shape(void Function(Writer writer) content, {List<double> frame = const [0, 0, 100, 100]}) {
  final writer = Writer();
  writer.node(1, 5, frame, () => content(writer));
  writer.children(0, [1]);
  return Scene()..apply(writer.batch());
}

void main() {
  test('the inside and the line of a shape', () async {
    final at = await pixels(shape((writer) => writer
      ..rectangle(20, 20, 80, 80)
      ..f32s([100, 100])
      ..color(red)
      ..color(blue)
      ..line(10)));
    expect(at(50, 50), red);
    expect(at(17, 50), blue);
    expect(at(23, 50), blue);
    expect(at(10, 50), clear);
  });

  test('a path grows with its node, its line does not', () async {
    final at = await pixels(shape((writer) => writer
      ..rectangle(10, 10, 40, 40)
      ..f32s([50, 50])
      ..color(red)
      ..color(blue)
      ..line(4)));
    expect(at(50, 50), red);
    expect(at(19, 50), blue);
    expect(at(24, 50), red);
    expect(at(15, 50), clear);
  });

  test('a line without a width is not drawn', () async {
    final at = await pixels(shape((writer) => writer
      ..rectangle(20, 20, 80, 80)
      ..f32s([100, 100])
      ..color(null)
      ..color(blue)
      ..line(0)));
    expect(at(20, 50), clear);
  });

  test('dashes begin with the pattern and its phase', () {
    final path = ui.Path()
      ..moveTo(0, 0)
      ..lineTo(100, 0);
    List<(double, double)> parts(List<double> dashes, double phase) =>
        [for (final part in WireShape.dashed(path, dashes, phase).computeMetrics()) (part.getTangentForOffset(0)!.position.dx.roundToDouble(), part.length.roundToDouble())];
    expect(parts([30, 20], 0), [(0.0, 30.0), (50.0, 30.0)]);
    expect(parts([30, 20], 10), [(0.0, 20.0), (40.0, 30.0), (90.0, 10.0)]);
    expect(parts([30, 20], 35), [(15.0, 30.0), (65.0, 30.0)]);
    // One length is the line and the gap.
    expect(parts([40], 0), [(0.0, 40.0), (80.0, 20.0)]);
    expect(parts([0, 0], 0), [(0.0, 100.0)]);
  });

  group('a gradient', () {
    Future<int Function(int, int)> painted(int kind, List<double> numbers, [List<(double, int)> stops = const [(0, red), (1, blue)]]) => pixels(shape((writer) => writer
      ..rectangle(0, 0, 100, 100)
      ..f32s([100, 100])
      ..gradient(kind, numbers, stops)
      ..color(null)
      ..line(0)));

    test('along a line', () async {
      final at = await painted(0, [0, 0.5, 1, 0.5]);
      expect(at(1, 50), near(red));
      expect(at(50, 10), near(0xFF7F0080));
      expect(at(98, 50), near(blue));
    });

    test('from a circle to another', () async {
      final at = await painted(1, [0.5, 0.5, 20, 40]);
      expect(at(50, 50), red);
      expect(at(66, 50), red);
      expect(at(80, 50), near(0xFF7F0080));
      expect(at(95, 50), blue);
    });

    test('around a point, over the direction where Flutter begins', () async {
      // Clockwise from up to down.
      final at = await painted(2, [0.5, 0.5, -math.pi / 2, math.pi / 2]);
      expect(at(52, 5), near(red, 8));
      expect(at(95, 50), near(0xFF7F0080));
      expect(at(52, 95), near(blue, 8));
    });

    test('in an ellipse as large as the node', () async {
      final at = await painted(3, [0.5, 0.5, 0, 1]);
      expect(at(50, 50), near(red));
      expect(at(75, 50), near(0xFF7F0080));
      expect(at(2, 2), blue);
    });

    test('with one stop, with none, and with stops that go back', () async {
      expect((await painted(0, [0, 0, 1, 0], [(0.5, red)]))(50, 50), red);
      expect((await painted(0, [0, 0, 1, 0], []))(50, 50), 0xFF000000);
      expect((await painted(0, [0, 0, 1, 0], [(0.6, red), (0.4, blue)]))(90, 50), blue);
    });
  });

  /// A container of `kind` at 10, 10 with a red area of 60 x 60 and a button of the same size in it.
  Scene inside(int kind, void Function(Writer writer) content) {
    final writer = Writer();
    writer
      ..node(1, kind, [10, 10, 60, 60], () => content(writer))
      ..node(2, 2, [0, 0, 60, 60], () => writer.u32(red))
      ..node(3, 4, [0, 0, 60, 60], () => writer.u8(1))
      ..children(1, [2, 3])
      ..children(0, [1]);
    return Scene()..apply(writer.batch());
  }

  test('an opacity fades what is in it, and with 0 it takes no tap', () async {
    final half = inside(6, (writer) => writer.f32(0.5));
    expect((await pixels(half))(30, 30), near(0x80FF0000));
    expect(half.buttonAt(const Offset(30, 30))?.id, 3);
    final none = inside(6, (writer) => writer.f32(0));
    expect((await pixels(none))(30, 30), clear);
    expect(none.buttonAt(const Offset(30, 30)), isNull);
  });

  test('a clip cuts what is in it, also for taps', () async {
    final scene = inside(7, (writer) => writer.rectangle(0, 0, 30, 60)), at = await pixels(scene);
    expect(at(30, 30), red);
    expect(at(50, 30), clear);
    expect(scene.buttonAt(const Offset(30, 30))?.id, 3);
    expect(scene.buttonAt(const Offset(50, 30)), isNull);
    // The node becomes a container again.
    scene.apply((Writer()
          ..op(2, 1)
          ..u8(0))
        .batch());
    expect((await pixels(scene))(50, 30), red);
    expect(scene.buttonAt(const Offset(50, 30))?.id, 3);
  });

  test('the visible area of a node is what all clips around it leave', () {
    final writer = Writer();
    writer
      ..node(1, 7, [10, 10, 60, 60], () => writer.rectangle(0, 0, 40, 40))
      ..node(2, 7, [20, 20, 60, 60], () => writer.rectangle(0, 0, 40, 40))
      ..node(3, 0, [0, 0, 60, 60], () {})
      ..children(2, [3])
      ..children(1, [2])
      ..children(0, [1]);
    final scene = Scene()..apply(writer.batch());
    expect(scene.nodes[3]!.visibleArea!.getBounds(), const Rect.fromLTRB(30, 30, 50, 50));
    expect(scene.nodes[1]!.visibleArea, isNull);
  });
}
