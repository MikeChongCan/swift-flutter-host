import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:flutter/widgets.dart' show Matrix4;
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'curve_test.dart' show oval;
import 'drawing.dart';
import 'drawing_test.dart' as drawing;
import 'writer.dart';

// A real canvas tracks the clip and transform stack. Charge the recorded
// saveLayer rectangles in device pixels, including each nested offscreen pass.
class LayerCanvas extends TestRecordingCanvas {
  LayerCanvas(double ratio) {
    state = ui.Canvas(recorder, screen)..scale(ratio);
  }

  static const screen = ui.Rect.fromLTWH(0, 0, 1440, 2960);
  final recorder = ui.PictureRecorder();
  late final ui.Canvas state;
  final areas = <ui.Rect>[];

  @override
  ui.Rect getLocalClipBounds() => state.getLocalClipBounds();

  @override
  ui.Rect getDestinationClipBounds() => state.getDestinationClipBounds();

  @override
  Float64List getTransform() => state.getTransform();

  @override
  void save() {
    state.save();
    super.save();
  }

  @override
  void restore() {
    state.restore();
    super.restore();
  }

  @override
  void saveLayer(ui.Rect? bounds, ui.Paint paint) {
    final rect = bounds == null ? screen : MatrixUtils.transformRect(Matrix4.fromFloat64List(getTransform()), bounds);
    areas.add(rect);
    state.saveLayer(bounds, paint);
    super.saveLayer(bounds, paint);
  }

  @override
  void noSuchMethod(Invocation call) {
    final args = call.positionalArguments;
    switch (call.memberName) {
      case #translate:
        state.translate(args[0], args[1]);
      case #transform:
        state.transform(args.first);
      case #clipRect:
        state.clipRect(args.first, clipOp: call.namedArguments[#clipOp] ?? ui.ClipOp.intersect,
            doAntiAlias: call.namedArguments[#doAntiAlias] ?? true);
      case #clipPath:
        state.clipPath(args.first, doAntiAlias: call.namedArguments[#doAntiAlias] ?? true);
    }
    super.noSuchMethod(call);
  }

  int get pixels => areas.fold(0, (sum, area) => sum +
      (area.right.ceil() - area.left.floor()) * (area.bottom.ceil() - area.top.floor()));

  void close() {
    recorder.endRecording().dispose();
    expect(getSaveCount(), 0);
  }
}

Scene _scene(Writer w, [double ratio = 1]) {
  final scene = Scene()..pixelRatio = ratio..apply(w.batch(minor: 2));
  addTearDown(scene.dispose);
  return scene;
}

LayerCanvas _record(Scene scene) {
  final canvas = LayerCanvas(scene.pixelRatio);
  scene.paint(canvas);
  canvas.close();
  return canvas;
}

// Same 4 x 8 arrangement, sizes, offsets and alternating opacity as Gate 0.
Scene _grid(double ratio, {bool overlap = false, bool translucent = false}) {
  final w = Writer();
  final roots = <int>[];
  for (var row = 0; row < 4; row++) {
    for (var column = 0; column < 8; column++) {
      final id = 1 + roots.length * 5;
      roots.add(id);
      w.node(id, 0x65, [24.0 * column, 20.0 * row, 20, 16], () {});
      w.node(id + 1, 2, [0, 0, 20, 16], () => w.u32(red));
      w.node(id + 2, 0x66, [4, 2, 12, 12], () {});
      w.node(id + 3, 5, [0, 0, 12, 12], () {
        oval(w, 6, 6);
        w..f32s([12, 12])..color(translucent ? 0x80000000 : 0xff000000)..color(null)..line(0);
      });
      if (overlap) w.node(id + 4, 2, [0, 0, 20, 16], () => w.u32(blue));
      w..children(id, [id + 1, if (overlap) id + 4, id + 2])..children(id + 2, [id + 3]);
      if ((row + column).isEven) w..op(6, id)..f32s([.5, 1, 1, .5, .5, 0, 0, 0]);
    }
  }
  w.children(0, roots);
  return _scene(w, ratio);
}

void main() {
  test('32 masked icons allocate no full-page targets, even when faded', () {
    for (final ratio in [1.0, 2.625, 3.5]) {
      final visible = 32 * math.pi * math.pow(6 * ratio, 2);
      for (final (overlap, translucent, layers) in [(false, false, 0), (true, false, 32), (true, true, 64)]) {
        final canvas = _record(_grid(ratio, overlap: overlap, translucent: translucent));
        expect(canvas.pixels, lessThanOrEqualTo(4 * visible),
            reason: '32 circles at ${ratio}x, overlap=$overlap, translucent=$translucent');
        expect(canvas.areas, hasLength(layers));
        expect(canvas.areas.every((area) => area.isFinite && !area.isEmpty), isTrue);
        final calls = canvas.invocations.map((entry) => entry.invocation).toList();
        if (!overlap) {
          // At fractional scales the two snapped diameters can differ by one pixel.
          final circles = calls.where((call) => call.memberName == #drawCircle).length;
          final ovals = calls.where((call) => call.memberName == #drawOval).length;
          expect(circles + ovals, 32);
          if (ratio != 2.625) expect(circles, 32);
          expect(calls.any((call) => call.memberName == #clipPath), isFalse);
        }
        for (final (index, call) in calls.indexed) {
          if (call.memberName != #saveLayer) continue;
          final before = calls[index - 1];
          expect(before.memberName, #clipRect);
          expect(before.namedArguments[#doAntiAlias], isFalse);
          expect(before.positionalArguments.first, call.positionalArguments.first);
        }
      }
    }
  });

  test('direct mask draws intersect the shifted color and preserve alpha', () async {
    for (final circle in [false, true]) {
      final w = Writer();
      w.node(1, 0x65, [20, 15, 12, 12], () {});
      w.node(2, 2, [5, 2, 10, 10], () => w.u32(0x80ff0000));
      w.node(3, 0x66, [7, 1, 12, 12], () {});
      w.node(4, circle ? 5 : 2, [-3, 2, 12, 12], () {
        if (circle) {
          oval(w, 6, 6);
          w..f32s([12, 12])..color(blue)..color(null)..line(0);
        } else {
          w.u32(blue);
        }
      });
      w..children(0, [1])..children(1, [2, 3])..children(3, [4])
        ..op(6, 1)..f32s([.5, 1, 1, .5, .5, 0, 0, 0]);
      final scene = _scene(w);
      expect(_record(scene).areas, isEmpty);
      final pixel = await pixels(scene);
      expect(pixel(30, 23), near(0x40ff0000));
      expect(pixel(30, 17), clear);
      expect(pixel(30, 27), clear);
      expect(pixel(24, 23), clear);
      expect(pixel(35, 23), clear);
      expect(pixel(25, 18), circle ? clear : near(0x40ff0000));
    }
  });

  test('transparent and disjoint masks erase content without affecting a sibling', () async {
    for (final alpha in [0, 128]) {
      final w = Writer();
      w.node(1, 0x65, [20, 15, 80, 20], () {});
      w.node(2, 2, [0, 0, 80, 20], () => w.u32(red));
      w.node(3, 0x66, [0, 0, 80, 20], () {});
      w.node(4, 2, [4, 0, 6, 20], () => w.u32(alpha << 24));
      w.node(5, 2, [60, 0, 6, 20], () => w.u32(alpha << 24));
      w.node(6, 2, [24, 60, 4, 4], () => w.u32(blue));
      w..children(0, [1, 6])..children(1, [2, 3])..children(3, [4, 5]);
      final scene = _scene(w);
      final pixel = await pixels(scene);
      for (final x in [21, 41, 77, 94]) {
        expect(pixel(x, 22), clear, reason: 'x=$x');
      }
      for (final x in [25, 82]) {
        expect(pixel(x, 22), alpha == 0 ? clear : near(0x80ff0000));
      }
      expect(pixel(26, 62), blue);
    }
  });

  test('overlap receives the circle edge and inherited fade exactly once', () async {
    final color = await pixels(_grid(1, overlap: true));
    expect(color(1, 2), clear);
    expect(color(10, 8), near(0x800000ff));
    expect(color(34, 8), blue);
    final half = await pixels(_grid(1, overlap: true, translucent: true));
    expect(half(10, 8), near(0x400000ff));
    expect(half(34, 8), near(0x800000ff));
    for (var y = 0; y < 16; y++) {
      for (var x = 0; x < 20; x++) {
        expect(color(x, y) >> 16 & 255, 0, reason: 'lower red fill visible at $x, $y');
      }
    }
  });

  test('opacity follows text and Canvas ink in large frames, including overlapping draws', () async {
    final w = Writer();
    w.node(1, 6, [0, 0, 400, 8000], () => w.f32(.5));
    w.node(2, 1, [0, 0, 400, 8000], () => w
      ..f32(14)..u16(400)..u8(0)..u8(0)..u8(0)..u32(red)..i32(0)..u8(0)..f32(0)..f32(0)..string('A'));
    w.node(3, 0x78, [0, 0, 400, 8000], () {
      w.i32(2);
      drawing.fill(w, red, [20, 25, 48, 60]);
      drawing.fill(w, blue, [30, 20, 50, 58]);
    });
    w..children(0, [1])..children(1, [2, 3]);
    final scene = _scene(w);
    final canvas = _record(scene);
    expect(canvas.areas, hasLength(2));
    expect(canvas.areas.first.width, lessThan(60));
    expect(canvas.areas.first.height, lessThan(60));
    expect(canvas.areas.last, const ui.Rect.fromLTRB(19, 19, 51, 61));
    final pixel = await pixels(scene);
    expect(pixel(21, 44), near(0x80ff0000));
    expect(pixel(36, 44), near(0x800000ff));
    expect(pixel(50, 60), clear);
  });

  test('groups, blends, blur and shadows follow transformed overflow instead of the layout box', () async {
    final w = Writer();
    w.node(1, 0x67, [2, 2, 1, 1], () {});
    w.node(2, 0x68, [1, 2, 1, 1], () => w.u8(1));
    w.node(3, 0x64, [4, 4, 1, 1], () => w..f32(2)..u8(0));
    w.node(4, 0x62, [20, 15, 10, 10], () => w..u32(blue)..f32s([1, 14, 0]));
    w.node(5, 2, [0, 0, 8, 10], () => w.u32(red));
    w.node(6, 2, [6, 0, 4, 10], () => w.u32(red));
    w..children(0, [1])..children(1, [2])..children(2, [3])..children(3, [4])..children(4, [5, 6])
      ..op(6, 4)..f32s([1, 2, 1, .5, .5, 0, 0, 0]);
    final scene = _scene(w);
    final canvas = _record(scene);
    expect(canvas.areas, hasLength(4));
    for (final area in canvas.areas) {
      expect(area.width, lessThan(80));
      expect(area.height, lessThan(34));
    }
    final pixel = await pixels(scene);
    expect(pixel(30, 28) >> 24, greaterThan(240));
    expect(pixel(50, 28) & 255, greaterThan(220));
    expect(pixel(21, 28) >> 24, inInclusiveRange(1, 127));
    expect(pixel(7, 28), clear);
  });
}
