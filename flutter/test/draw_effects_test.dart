import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';
import 'drawing.dart';
import 'writer.dart';

void main() {
  test('anchor, shear and transition compose for hits and pixels', () async {
    final w = Writer();
    w.node(1, 0x60, [20,20,20,10], () => w.f32s([0,0,2,2,90,0,0]));
    w.node(2, 0x61, [0,0,20,10], () => w.f32s([1,0,0, .5,1,0, 5,0,1]));
    w.node(3, 4, [0,0,20,10], () => w.u8(1));
    w.node(4, 2, [0,0,20,10], () => w.u32(red));
    w..children(0,[1])..children(1,[2])..children(2,[3])..children(3,[4])
      ..op(6,1)..f32s([1,1,1,.5,.5,10,0,0]);
    final scene = Scene()..apply(w.batch(minor:2));
    expect(scene.buttonAt(const Offset(20,55))?.id, 3);
    expect(scene.buttonAt(const Offset(32,25)), isNull);
    final pixel = await pixels(scene);
    expect(pixel(20,55), red);
    expect(pixel(32,25), clear);
    w..op(2,2)..u8(0x61)..f32s([0,0,0, 0,1,0, 0,0,1]);
    scene.apply(w.batch(minor:2));
    expect(scene.buttonAt(const Offset(20,55)), isNull);
  });
  test('direct and grouped shadows follow source alpha and offset', () async {
    for (final grouped in [false, true]) {
      final w = Writer();
      w.node(1, 0x62, [0,0,20,20], () => w..u32(blue)..f32s([0,30,0]));
      w.node(2, 2, [0,0,20,20], () => w.u32(red));
      w.node(3, 0, [0,0,20,20], () {});
      w..children(0,[1])..children(1,[grouped ? 3 : 2]);
      if (grouped) w.children(3,[2]);
      final pixel = await pixels(Scene()..apply(w.batch(minor:2)));
      expect(pixel(10,10), red);
      expect(pixel(25,10), clear);
      expect(pixel(40,10), blue);
    }
  });

  test('group composites before opacity and a mask contributes only alpha', () async {
    final w = Writer();
    w.node(1, 6, [0,0,80,40], () => w.f32(.4));
    w.node(2, 0x67, [0,0,80,40], () {});
    w.node(3, 2, [0,0,80,40], () => w.u32(red));
    w.node(4, 2, [0,0,80,40], () => w.u32(blue));
    w.node(5, 0x65, [0,0,80,40], () {});
    w.node(6, 0x66, [60,0,20,40], () {});
    w.node(7, 4, [0,0,20,40], () => w.u8(1));
    w.node(8, 2, [0,0,20,40], () => w.u32(red));
    w..children(0,[5])..children(5,[1,6])..children(1,[2])..children(2,[3,4])..children(6,[7])..children(7,[8]);
    final scene = Scene()..apply(w.batch(minor:2));
    final pixel = await pixels(scene);
    expect(pixel(50,10), clear);
    expect(pixel(65,10), near(0x660000ff));
    expect(scene.buttonAt(const Offset(65,10)), isNull);
    expect(scene.spoken, isEmpty);
  });

  test('a scaled shadowed shape keeps its shadow in local coordinates', () async {
    final w = Writer();
    w.node(1, 0x63, [0, 0, 20, 20], () => w
      ..u32(blue)
      ..f32s([0, 30, 0])
      ..rectangle(0, 0, 20, 20)
      ..f32s([20, 20])
      ..color(red)
      ..color(null)
      ..line(0));
    w..children(0, [1])..op(6, 1)..f32s([1, 2, 2, 0, 0, 0, 0, 0]);
    final pixel = await pixels(Scene()..apply(w.batch(minor: 2)));
    expect(pixel(20, 20), red);
    expect(pixel(50, 20), clear);
    expect(pixel(80, 20), blue);
  });

  test('normal blend lets an inner multiply reach the backdrop', () async {
    final w = Writer();
    w.node(1, 2, [0, 0, 100, 100], () => w.u32(0xFFFFFF00));
    w.node(2, 0x68, [0, 0, 100, 100], () => w.u8(0));
    w.node(3, 0x68, [0, 0, 100, 100], () => w.u8(1));
    w.node(4, 2, [0, 0, 100, 100], () => w.u32(0xFF00FFFF));
    w..children(0, [1, 2])..children(2, [3])..children(3, [4]);
    final pixel = await pixels(Scene()..apply(w.batch(minor: 2)));
    expect(pixel(50, 50), 0xFF00FF00);
  });

  test('an opaque strip leaves only the fading edge in the source layer', () async {
    Future<(int Function(int, int), int)> draw({int color = blue, double width = 100, bool grouped = false, Rect? bounds}) async {
      final w = Writer();
      w.node(1, 0x65, [0, 0, 100, 100], () {});
      w.node(2, 2, [0, 0, 100, 100], () => w.u32(red));
      w.node(3, 0x66, [0, 0, 100, 100], () {});
      w.node(5, 2, [0, 0, width, 80], () => w.u32(color));
      w.node(6, 5, [0, 80, 100, 10], () => w
        ..rectangle(0, 0, 100, 10)
        ..f32s([100, 10])
        ..gradient(0, [.5, 0, .5, 1], [(0, blue), (1, clear)])
        ..color(null)
        ..line(0));
      w.node(7, 2, [0, 90, 100, 10], () => w.u32(clear));
      w.node(8, 0x67, [0, 0, 100, 100], () {});
      w..children(0, [1])..children(1, [2, 3])..children(3, [grouped ? 8 : 5, 6, 7]);
      if (grouped) w.children(8, [5]);
      final stats = SceneProfile();
      final scene = Scene()..profile = stats..apply(w.batch(minor: 2));
      final pixel = await pixels(scene, bounds: bounds);
      scene.dispose();
      return (pixel, stats.maskPixels);
    }

    final (fade, area) = await draw();
    final (reference, full) = await draw(grouped: true);
    expect(full, 10000);
    expect(area, inInclusiveRange(1000, 1200));
    final (clipped, clippedArea) = await draw(bounds: const Rect.fromLTWH(0, 0, 100, 100));
    expect(clippedArea, area);
    for (var y = 0; y < 100; y++) {
      for (var x = 0; x < 100; x++) {
        expect(fade(x, y), reference(x, y), reason: 'pixel $x, $y');
        expect(clipped(x, y), reference(x, y), reason: 'clipped $x, $y');
      }
    }
    expect(fade(50, 79), red);
    expect(fade(50, 84) >> 24, inInclusiveRange(120, 150));
    expect(fade(50, 90), clear);
    final (partial, partialArea) = await draw(color: 0x800000ff);
    expect(partial(0, 0), near(0x80ff0000));
    expect(partialArea, full);
    final (narrow, narrowArea) = await draw(width: 80);
    expect(narrow(90, 0), clear);
    expect(narrowArea, full);
  });

  test('mask edges erase overflow at fractional origins on all four sides', () async {
    const ratio = 2.5;
    for (final (solid, fade) in const <(List<double>, List<double>)>[
      ([0, 0, 30, 24], [0, 24, 30, 6]),
      ([0, 6, 30, 24], [0, 0, 30, 6]),
      ([0, 0, 24, 30], [24, 0, 6, 30]),
      ([6, 0, 24, 30], [0, 0, 6, 30]),
    ]) {
      Future<int Function(int, int)> draw(bool grouped) async {
        final w = Writer();
        w.node(1, 0x65, [4.25, 3.75, 30, 30], () {});
        w.node(2, 2, [-6, -6, 42, 42], () => w.u32(red));
        w.node(3, 0x66, [0, 0, 30, 30], () {});
        w.node(4, 2, solid, () => w.u32(blue));
        w.node(5, 2, fade, () => w.u32(0x800000ff));
        w.node(6, 0x67, [0, 0, 30, 30], () {});
        w..children(0, [1])..children(1, [2, 3])..children(3, [grouped ? 6 : 4, 5]);
        if (grouped) w.children(6, [4]);
        final stats = SceneProfile();
        final scene = Scene()..pixelRatio = ratio..profile = stats..apply(w.batch(minor: 2));
        final pixel = await pixels(scene, scale: ratio);
        scene.dispose();
        expect(stats.maskPixels, grouped ? 5625 : inInclusiveRange(1000, 1500));
        return pixel;
      }
      final actual = await draw(false), reference = await draw(true);
      expect(actual(5, 5), clear);
      expect(actual(50, 50), red);
      for (var y = 0; y < 100; y++) {
        for (var x = 0; x < 100; x++) {
          expect(actual(x, y), reference(x, y), reason: 'strip $solid pixel $x, $y');
        }
      }
    }
  });

  test('a scaled and rotated mask preserves blur and shadow outside its frame near the edge', () async {
    for (final shadow in [false, true]) {
      Future<int Function(int, int)> draw(bool masked) async {
        final w = Writer();
        w.node(1, 0x65, [72, 10, 20, 70], () {});
        w.node(2, 2, [-72, -10, 100, 100], () => w.u32(red));
        w.node(3, masked ? 0x66 : 0, [0, 0, 20, 70], () {});
        w.node(4, 2, [0, 0, 20, 35], () => w.u32(red));
        if (shadow) {
          w.node(5, 0x62, [12, 40, 8, 14], () => w..u32(red)..f32s([2, 5, 1]));
        } else {
          w.node(5, 0x64, [12, 40, 8, 14], () => w..f32(3)..u8(0));
        }
        w.node(6, 2, [0, 0, 8, 14], () => w.u32(red));
        if (masked) {
          w..children(0, [1])..children(1, [2, 3]);
        } else {
          // Paint the source itself as the independent alpha reference.
          w..children(0, [3])..op(3, 3)..f32s([72, 10, 20, 70]);
        }
        w..children(3, [4, 5])..children(5, [6])
          ..op(6, 3)..f32s([1, 1.25, 1.1, .5, .5, 0, 0, -15]);
        final scene = Scene()..apply(w.batch(minor: 2));
        final pixel = await pixels(scene, bounds: const Rect.fromLTWH(0, 0, 100, 100));
        scene.dispose();
        return pixel;
      }
      final actual = await draw(true), source = await draw(false);
      expect(actual(78, 25), red);
      expect(actual(99, 60) >> 24, inInclusiveRange(1, 254));
      expect(actual(70, 85), clear);
      for (var y = 0; y < 100; y++) {
        for (var x = 0; x < 100; x++) {
          expect(actual(x, y), source(x, y), reason: 'shadow $shadow pixel $x, $y');
        }
      }
    }
  });

  test('a bounded edge mask includes filtered content cast in from outside', () async {
    for (final shadow in [false, true]) {
      Future<int Function(int, int)> draw(bool grouped) async {
        final w = Writer();
        w.node(1, 0x65, [72, 10, 22, 76], () {});
        if (shadow) {
          w.node(2, 0x62, [22, 46, 10, 18], () => w..u32(blue)..f32s([3, -6, 1]));
        } else {
          w.node(2, 0x64, [22, 46, 10, 18], () => w..f32(4)..u8(0));
        }
        w.node(3, 2, [0, 0, 10, 18], () => w.u32(red));
        w.node(4, 0x66, [0, 0, 22, 76], () {});
        w.node(5, 2, [0, 0, 22, 55], () => w.u32(blue));
        w.node(6, 2, [0, 55, 22, 21], () => w.u32(0x800000ff));
        w.node(7, 0, [0, 0, 22, 55], () {});
        w..children(0, [1])..children(1, [2, 4])..children(2, [3])
          ..children(4, [grouped ? 7 : 5, 6])
          ..op(6, 2)..f32s([1, 1.3, 1.2, .5, .5, 0, 0, 25]);
        if (grouped) w.children(7, [5]);
        final profile = SceneProfile();
        final scene = Scene()..profile = profile..apply(w.batch(minor: 2));
        final pixel = await pixels(scene, bounds: const Rect.fromLTWH(0, 0, 100, 100));
        scene.dispose();
        // The filtered destination covers only the last 51 or 53 rows
        // of the 76-row mask. The edge path still needs just 22 rows.
        final rows = grouped ? (shadow ? 51 : 53) : 22;
        expect(profile.maskPixels, 22 * rows);
        return pixel;
      }
      final actual = await draw(false), full = await draw(true);
      expect(actual(90, 60) >> 24, inInclusiveRange(1, 254));
      expect(actual(90, 69) >> 24, inInclusiveRange(1, 128));
      expect(actual(94, 60), clear);
      for (var y = 0; y < 100; y++) {
        for (var x = 0; x < 100; x++) {
          expect(actual(x, y), full(x, y), reason: 'shadow $shadow pixel $x, $y');
        }
      }
    }
  });

  test('the status bar samples the header through a black mask', () async {
    final w = Writer();
    w.node(1, 0x65, [0, 0, 80, 40], () {});
    w.node(2, 2, [0, 0, 80, 40], () => w.u32(0xFFFFFFFF));
    w.node(3, 0x66, [0, 0, 80, 40], () {});
    w.node(4, 2, [0, 0, 80, 40], () => w.u32(0xFF000000));
    w..children(0, [1])..children(1, [2, 3])..children(3, [4]);
    final scene = Scene()..apply(w.batch(minor: 2));
    final pixel = await pixels(scene);
    expect(scene.barColorAt(const Offset(50, 10))!.toARGB32(), pixel(50, 10));
  });

  test('blur expands alpha unless opaque', () async {
    for (final opaque in [false,true]) {
      final w = Writer();
      w.node(1, 0x64, [20,20,40,40], () => w..f32(4)..u8(opaque ? 1 : 0));
      w.node(2, 2, [0,0,40,40], () => w.u32(red));
      w..children(0,[1])..children(1,[2]);
      final pixel = await pixels(Scene()..apply(w.batch(minor:2)));
      expect(pixel(40,40), near(red));
      expect(pixel(61,40) >> 24, opaque ? equals(0) : inInclusiveRange(40,125));
    }
  });
}
