import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'curve_test.dart' show shape;
import 'drawing.dart';
import 'writer.dart';

/// A 64 by 20 continuous capsule from Swift. The short sides have no straight part.
void capsule(Writer w) {
  w
    ..i32(18)
    ..u8(0)
    ..f32s([64, 10]);
  void line(double x, double y) => w
    ..u8(1)
    ..f32s([x, y]);
  void curve(List<double> points) => w
    ..u8(3)
    ..f32s(points);

  line(64, 10);
  curve([64, 10.4, 64, 11.8, 63.250886, 13.68506]);
  curve([62.3094, 16.27176, 60.27176, 18.3094, 57.68506, 19.250886]);
  curve([55.31593, 20, 53.1151, 20, 48.713351, 20]);
  line(15.286649, 20);
  curve([10.8849, 20, 8.68407, 20, 6.31494, 19.250886]);
  curve([3.72824, 18.3094, 1.6906, 16.27176, 0.749114, 13.68506]);
  curve([0, 11.8, 0, 10.4, 0, 10]);
  line(0, 10);
  curve([0, 9.6, 0, 8.2, 0.749114, 6.31494]);
  curve([1.6906, 3.72824, 3.72824, 1.6906, 6.31494, 0.749114]);
  curve([8.68407, 0, 10.8849, 0, 15.286649, 0]);
  line(48.713351, 0);
  curve([53.1151, 0, 55.31593, 0, 57.68506, 0.749114]);
  curve([60.27176, 1.6906, 62.3094, 3.72824, 63.250886, 6.31494]);
  curve([64, 8.2, 64, 9.6, 64, 10]);
  w.u8(4);
}

Scene clipped(double scale, {double origin = 4, bool overlap = false, double width = 64}) {
  final w = Writer();
  w
    ..node(1, 7, [origin, origin, 64, 20], () => capsule(w))
    ..node(2, 2, [0, 0, 64, 20], () => w.u32(blue))
    ..node(3, 2, [0, 0, width, 20], () => w.u32(red))
    ..node(4, 4, [0, 0, 64, 20], () => w.u8(1))
    ..children(1, [if (overlap) 2, 3, 4])
    ..children(0, [1]);
  return Scene()
    ..pixelRatio = scale
    ..apply(w.batch());
}

void main() {
  test('a capsule clips to its filled edge, including overlapping children', () async {
    for (final scale in [1.0, 3.0]) {
      final filled = await pixels(shape(64, 20, capsule, scale: scale), scale: scale);
      final single = await pixels(clipped(scale), scale: scale);
      final pair = await pixels(clipped(scale, overlap: true), scale: scale);
      var coverageError = 0.0;
      var area = 0.0, overlap = 0.0;
      for (var y = 0; y < 100; y++) {
        for (var x = 0; x < 100; x++) {
          final color = filled(x, y);
          area += (color >> 24) / 255;
          // Skia rasterizes a clip and a fill separately. Compare coverage
          // on the same curve, allowing for their different edge rounding.
          final alpha = single(x, y) >> 24;
          coverageError += (alpha - (color >> 24)).abs() / 255;
          // On iOS a lower colour shows through an opaque one at the edge.
          final extra = (pair(x, y) >> 24) - alpha;
          overlap += extra;
          expect(extra, closeTo(alpha * (1 - alpha / 255), 1));
        }
      }
      if (scale == 1) expect(area, closeTo(1193.19, 5));
      expect(overlap, greaterThan(0));
      expect(coverageError, lessThan(1));
    }
  });

  test('the clip leaves uncovered pixels transparent', () async {
    final at = await pixels(clipped(1, width: 20));
    expect(at(14, 14), red);
    expect(at(44, 14), clear);
    expect(at(4, 4), clear);
  });

  test('a larger, rotated child cannot move the capsule', () async {
    final scene = clipped(1);
    final w = Writer()
      ..op(6, 3)
      ..f32s([1, 4, 4, 0.5, 0.5, 2, 0, 90]);
    scene.apply(w.batch());
    final at = await pixels(scene);
    final filled = await pixels(clipped(1));
    for (var x = 0; x < 72; x++) {
      for (var y = 0; y < 28; y++) {
        expect(at(x, y), near(filled(x, y), 1));
      }
    }
  });

  test('nested curved clips intersect and leave the next sibling alone', () async {
    final scene = clipped(1);
    final w = Writer();
    w
      ..node(5, 7, [8, 0, 64, 20], () => capsule(w))
      ..children(5, [3])
      ..children(1, [5])
      ..node(6, 2, [80, 10, 10, 10], () => w.u32(blue))
      ..children(0, [1, 6]);
    scene.apply(w.batch());
    final at = await pixels(scene);
    expect(at(12, 4), clear);
    expect(at(20, 14), red);
    expect(at(67, 4), clear);
    expect(at(70, 14), clear);
    expect(at(84, 14), blue);
  });

  test('scroll coverage follows the snapped fill', () {
    final scene = shape(64, 20, capsule);
    final w = Writer();
    w
      ..op(3, 1)
      ..f32s([4.2, 4.2, 64, 20])
      ..node(2, 10, [0, 0, 90, 90], () => w.scroll([90, 200]))
      ..children(0, [2, 1]);
    scene.apply(w.batch());
    expect(scene.scrollsAt(const Offset(4.26, 14)), isNotEmpty);
    expect(scene.scrollsAt(const Offset(4.4, 14)), isEmpty);
  });

  test('taps follow the snapped edge before the first paint', () {
    final scene = clipped(3, origin: 4.2);
    expect(scene.buttonAt(const Offset(4.26, 14)), isNull);
    expect(scene.buttonAt(const Offset(4.4, 14))?.id, 4);
    expect(scene.buttonAt(const Offset(6, 6)), isNull);
    expect(scene.nodes[4]!.visibleArea!.getBounds().left, closeTo(13 / 3, 0.0001));
  });
}
