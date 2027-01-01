import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/shape.dart';
import 'package:swift_host/src/text.dart' show WireReader;
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

/// One shape that fills the scene.
Scene shape(void Function(Writer writer) content, {List<double> frame = const [0, 0, 100, 100]}) {
  final writer = Writer();
  writer.node(1, 5, frame, () => content(writer));
  writer.children(0, [1]);
  return Scene()..apply(writer.batch());
}

void main() {
  test('scrolling reuses a wire outline only at the same source and snapped sizes', () {
    final writer = Writer()..rectangle(0, 0, 20, 10);
    final outline = WirePath.read(WireReader(writer.body()));
    const source = Size(20, 10), snapped = Size(20.25, 10);
    final first = outline.inSize(source, snapped);
    expect(first.path.getBounds().width, 20.25);
    expect(outline.inSize(source, snapped), same(first));
    outline.fillType = ui.PathFillType.evenOdd;
    expect(outline.inSize(source, snapped).path.fillType, ui.PathFillType.evenOdd);
    expect(outline.inSize(const Size(40, 10), snapped).path.getBounds().width, 10.125);
    expect(outline.inSize(source, const Size(16, 8)).path.getBounds().width, 16);
    expect(outline.inSize(source, source), same(outline));

    final mutable = ui.Path()..addRect(Offset.zero & source);
    final native = WirePath.native(mutable);
    expect(native.inSize(source, snapped).path.getBounds().width, 20.25);
    mutable.lineTo(40, 0);
    expect(native.inSize(source, snapped).path.getBounds().width, 40.5);
  });

  test('a colour snaps both absolute edges once through nested opacity', () async {
    final writer = Writer();
    writer
      ..node(1, 6, [0.1, 0.1, 30, 30], () => writer.f32(0.5))
      ..node(2, 6, [0.1, 0.1, 30, 30], () => writer.f32(0.5))
      ..node(3, 2, [13, 13, 10.2, 10.2], () => writer.u32(red))
      ..children(2, [3])
      ..children(1, [2])
      ..children(0, [1]);
    final scene = Scene()
      ..pixelRatio = 3
      ..apply(writer.batch());
    final at = await pixels(scene, scale: 3);
    // 39.6 to 70.2 pixels. Rounding width alone gives 31 instead of 30.
    expect(at(39, 50), clear);
    expect(at(40, 50), near(0x40FF0000));
    expect(at(69, 50), near(0x40FF0000));
    expect(at(70, 50), clear);
    expect(scene.nodes[3]!.position.dx, closeTo(13.2, 0.0001));
  });

  test('a half-pixel origin rounds up for colours, filled shapes, borders and clips', () async {
    for (final kind in [2, 5, 7]) {
      final writer = Writer();
      writer.node(1, kind, [19 + 1 / 6, 19 + 5 / 6, 10, 10], () {
        if (kind == 2) {
          writer.u32(red);
        } else if (kind == 5) {
          writer
            ..rectangle(0.5, 0.5, 9.5, 9.5)
            ..f32s([10, 10])
            ..color(blue)
            ..color(red)
            ..line(1);
        } else {
          writer.rectangle(0, 0, 10, 10);
        }
      });
      if (kind == 7) {
        writer
          ..node(2, 2, [-5, -5, 20, 20], () => writer.u32(red))
          ..children(1, [2]);
      }
      writer.children(0, [1]);
      final scene = Scene()
        ..pixelRatio = 3
        ..apply(writer.batch());
      final at = await pixels(scene, scale: 3);
      expect(at(57, 72), clear);
      expect(at(58, 72), red);
      expect(at(65, 59), clear);
      expect(at(65, 60), red);
      expect(at(65, 68), kind == 5 ? blue : red);
      expect(at(87, 72), red);
      expect(at(88, 72), clear);
    }
  });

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

    test('a NaN stop followed by a finite stop decodes without throwing', () async {
      expect(double.nan.clamp(0.0, 1.0), 1.0);
      final at = await painted(0, [0, .5, 1, .5], [(double.nan, red), (1, blue)]);
      expect(at(1, 50), isNot(clear));
    });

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
      // The middle of this pixel is 30.5 from the centre: 52.5 % of the way from 20 to 40.
      expect(at(80, 50), near(0xFF790086, 2));
      expect(at(95, 50), blue);
    });

    test('around a point, over the direction where Flutter begins', () async {
      // Clockwise from up to down: gap [90°, 270°] splits at 180° (left).
      final at = await painted(2, [0.5, 0.5, -math.pi / 2, math.pi / 2]);
      expect(at(52, 5), near(red, 8));
      expect(at(95, 50), near(0xFF7F0080));
      expect(at(52, 95), near(blue, 8));
      expect(at(10, 40), near(red, 8));
      expect(at(10, 60), near(blue, 8));
    });

    test('angular gradient partial, reversed, zero, full and over-360° ranges match iOS', () async {
      const green = 0xFF00FF00;
      const yellow = 0xFFFFFF00;
      // -90°..180°: seam splits [180°, 270°] at 225° (top-left).
      final partial = await painted(2, [0.5, 0.5, -math.pi / 2, math.pi], const [(0, blue), (1, yellow)]);
      expect(partial(55, 5), near(blue, 12)); // ~275°
      expect(partial(5, 50), near(yellow, 12)); // 180°
      expect(partial(15, 30), near(yellow, 12)); // ~205° (second half of gap)
      expect(partial(30, 15), near(blue, 12)); // ~245° (first half of gap)

      // Reversed 180°..-90°: runs counter-clockwise from 180° (blue) to 270° (yellow); seam at 225°.
      final rev = await painted(2, [0.5, 0.5, math.pi, -math.pi / 2], const [(0, blue), (1, yellow)]);
      expect(rev(5, 50), near(blue, 12)); // 180°
      expect(rev(15, 30), near(blue, 12)); // ~205°
      expect(rev(30, 15), near(yellow, 12)); // ~245°
      expect(rev(55, 5), near(yellow, 12)); // ~275°

      // Zero span 90°..90°: 270°..90° is first colour, 90°..270° is last colour.
      final zero = await painted(2, [0.5, 0.5, math.pi / 2, math.pi / 2], const [(0, blue), (1, yellow)]);
      expect(zero(90, 50), near(blue)); // 0°
      expect(zero(10, 50), near(yellow)); // 180°

      // Stops 0.25..0.75 over 0°..180°: seam at 270°, blue until 45°, yellow from 135°.
      final stops = await painted(2, [0.5, 0.5, 0, math.pi], const [(0.25, blue), (0.75, yellow)]);
      expect(stops(90, 60), near(blue, 8)); // ~14°
      expect(stops(10, 60), near(yellow, 8)); // ~166°
      expect(stops(30, 10), near(yellow, 8)); // ~243°
      expect(stops(70, 10), near(blue, 8)); // ~297°

      // Over 360° (0°..540°, [red, green, blue]): last 360° ending at 180° wins -> 270° is pure green, 180° is blue.
      final over = await painted(2, [0.5, 0.5, 0, 3 * math.pi], const [(0, red), (0.5, green), (1, blue)]);
      expect(over(50, 5), near(green, 8)); // 270° (t = 0.5)
      expect(over(5, 55), near(blue, 12)); // ~174° (near end = 180°, t ≈ 1)

      // Reversed over 360° (540°..0°): last 360° ending at 0° wins -> 0° is blue, 270° is pure green.
      final overRev = await painted(2, [0.5, 0.5, 3 * math.pi, 0], const [(0, red), (0.5, green), (1, blue)]);
      expect(overRev(95, 55), near(blue, 12)); // ~6° (near end = 0°, t ≈ 1)
      expect(overRev(50, 5), near(green, 8)); // 270° (t = 0.5)
    });

    test('in an ellipse as large as the node', () async {
      final at = await painted(3, [0.5, 0.5, 0, 1]);
      expect(at(50, 50), near(red));
      expect(at(75, 50), near(0xFF7F0080));
      expect(at(2, 2), blue);
    });

    test('with one stop, with none, and with stops that go back', () async {
      expect((await painted(0, [0, 0, 1, 0], [(0.5, red)]))(50, 50), red);
      // An empty SwiftUI gradient leaves the background visible.
      expect((await painted(0, [0, 0, 1, 0], []))(50, 50), clear);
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

  test('an opacity fades each part by itself, so the lower one shines through the upper one', () async {
    final writer = Writer();
    writer
      ..node(1, 6, [10, 10, 60, 60], () => writer.f32(0.5))
      ..node(2, 2, [0, 0, 40, 40], () => writer.u32(blue))
      ..node(3, 2, [20, 20, 40, 40], () => writer.u32(red))
      ..children(1, [2, 3])
      ..children(0, [1]);
    final at = await pixels(Scene()..apply(writer.batch()));
    expect(at(15, 15), near(0x800000FF));
    expect(at(60, 60), near(0x80FF0000));
    // Half red over half blue: three quarters are covered, two of them by the red one.
    expect(at(40, 40), near(0xBFAA0055));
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

  test('a hit path restricts taps without clipping the filling', () async {
    final scene = inside(12, (writer) => writer
      ..rectangle(0, 0, 30, 60)
      ..u8(0));
    expect(scene.buttonAt(const Offset(30, 30))?.id, 3);
    expect(scene.buttonAt(const Offset(50, 30)), isNull);
    expect((await pixels(scene))(50, 30), red);
    scene.apply((Writer()..op(2, 1)..u8(0)).batch());
    expect(scene.buttonAt(const Offset(50, 30))?.id, 3);
  });

  test('an outer tap target honors the transformed hit path, holes and clips', () {
    final writer = Writer();
    final outer = (Writer()..rectangle(0, 0, 40, 40)).body();
    final hole = (Writer()..rectangle(10, 10, 30, 30)).body();
    writer
      ..node(1, 4, [5, 5, 80, 80], () => writer.u8(1))
      ..node(2, 7, [0, 0, 80, 80], () => writer.rectangle(0, 0, 60, 80))
      ..node(3, 12, [0, 0, 40, 40], () => writer
        ..i32(10)
        ..bytes(outer.sublist(4))
        ..bytes(hole.sublist(4))
        ..u8(1))
      ..op(6, 3)
      ..f32s([1, 2, 2, 0, 0, 0, 0, 0])
      ..node(4, 2, [0, 0, 40, 40], () => writer.u32(clear))
      ..children(0, [1])
      ..children(1, [2])
      ..children(2, [3])
      ..children(3, [4]);
    final scene = Scene()..apply(writer.batch());
    expect(scene.buttonAt(const Offset(15, 15))?.id, 1);
    expect(scene.buttonAt(const Offset(35, 35)), isNull, reason: 'inside the even-odd hole');
    expect(scene.buttonAt(const Offset(75, 15)), isNull, reason: 'outside the clip');
    scene.apply((Writer()..op(2, 1)..u8(4)..u8(0)).batch());
    expect(scene.buttonAt(const Offset(15, 15)), isNull, reason: 'disabled');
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
