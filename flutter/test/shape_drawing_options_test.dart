import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show BackdropFilterLayer, RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void triangle(Writer writer) => writer
  ..i32(4)
  ..u8(0)..f32s([10.15, 10.2])
  ..u8(1)..f32s([85.4, 26.7])
  ..u8(1)..f32s([20.2, 83.1])
  ..u8(4);

void material(Writer writer, int id, double y, int variant, int tint) {
  writer.node(id, 0x6d, [25, y, 50, 28], () => writer
    ..rectangle(0, 0, 50, 28)..f32s([50, 28])..u8(variant)
    ..i32(0)..f32(0)..i32(1)..i32(0)..u8(0)..u32(tint));
}

void main() {
  test('an even-odd clip cuts a hole in the drawing and in the hit region', () async {
    final writer = Writer();
    void ring() {
      writer.i32(10);
      for (final d in [0.0, 25.0]) {
        writer..u8(0)..f32s([d, d])..u8(1)..f32s([100 - d, d])..u8(1)..f32s([100 - d, 100 - d])
          ..u8(1)..f32s([d, 100 - d])..u8(4);
      }
    }

    writer
      ..node(1, 7, [0, 0, 100, 100], ring)
      ..op(0xb1, 1)..u8(1)
      ..node(2, 4, [0, 0, 100, 100], () => writer.u8(1))
      ..node(3, 2, [0, 0, 100, 100], () => writer.u32(red))
      ..children(0, [1])..children(1, [2])..children(2, [3]);
    final scene = Scene()..apply(writer.batch(minor: 13));
    addTearDown(scene.dispose);
    final pixel = await pixels(scene);
    expect(pixel(10, 10), red);
    expect(pixel(50, 50), clear);
    expect(scene.buttonAt(const Offset(10, 10))?.id, 2);
    expect(scene.buttonAt(const Offset(50, 50)), isNull);
    expect(scene.nodes[2]!.widgetClips.$1!.contains(const Offset(50, 50)), isFalse);
    writer..op(2, 1)..u8(7);
    ring();
    scene.apply(writer.batch(minor: 13));
    expect((await pixels(scene))(50, 50), red);
    expect(scene.buttonAt(const Offset(50, 50))?.id, 2);
  });

  test('disabling clip antialiasing preserves translucent child opacity on hard edges', () async {
    final writer = Writer();
    writer
      ..node(1, 7, [0, 0, 100, 100], () => triangle(writer))
      ..op(0xb1, 1)..u8(2)
      ..node(2, 2, [0, 0, 100, 100], () => writer.u32(0x80ff0000))
      ..children(0, [1])..children(1, [2]);
    final scene = Scene()..apply(writer.batch(minor: 13));
    addTearDown(scene.dispose);
    await scene.pendingShaders;
    final pixel = await pixels(scene);
    expect(scene.nodes[2]!.widgetClips.$2, isNotNull);
    expect({for (var y = 0; y < 100; y++) for (var x = 0; x < 100; x++) pixel(x, y) >>> 24}, {0, 128});
    writer..op(2, 1)..u8(7);
    triangle(writer);
    scene.apply(writer.batch(minor: 13));
    expect(scene.nodes[2]!.widgetClips.$2, isNull);
    final smooth = await pixels(scene);
    expect({for (var y = 0; y < 100; y++) for (var x = 0; x < 100; x++) smooth(x, y) >>> 24}.length, greaterThan(2));
  });

  test('a transformed clip reports a coverage limit and falls back to native clipping', () async {
    final writer = Writer();
    writer
      ..node(1, 7, [0, 0, 100, 100], () => triangle(writer))
      ..op(0xb1, 1)..u8(2)
      ..node(2, 2, [0, 0, 100, 100], () => writer.u32(red))
      ..children(0, [1])..children(1, [2]);
    final scene = Scene()..apply(writer.batch(minor: 13));
    addTearDown(scene.dispose);
    await scene.pendingShaders;
    final recorder = ui.PictureRecorder();
    scene.paint(ui.Canvas(recorder)..scale(64));
    recorder.endRecording().dispose();
    expect(scene.reports, ui.ImageFilter.isShaderFilterSupported
        ? contains('clipShape: hard edge exceeds the coverage capture size limit') : isEmpty);
  });

  test('an unsmoothed path has hard pixel edges in shapes and Canvas', () async {
    for (final canvas in [false, true]) {
      for (final color in [red, 0x80ff0000]) {
        for (final antialiased in [true, false]) {
          final writer = Writer();
          if (canvas) {
            writer.node(1, 0x78, [0, 0, 100, 100], () {
              writer..i32(1)..u8(1);
              triangle(writer);
              writer..color(color)..u8(antialiased ? 0 : 2);
            });
          } else {
            writer.node(1, 5, [0, 0, 100, 100], () {
              triangle(writer);
              writer..f32s([100, 100])..color(color)..color(null)..f32(0)..u8(antialiased ? 0 : 0x80)
                ..u8(0)..f32s([10, 0])..i32(0);
            });
          }
          writer.children(0, [1]);
          final scene = Scene()..apply(writer.batch(minor: 12));
          addTearDown(scene.dispose);
          await scene.pendingShaders;
          final pixel = await pixels(scene);
          expect(scene.reports, isEmpty);
          expect(pixel(35, 30), color);
          expect(pixel(85, 75), clear);
          final edgeAlpha = <int>{for (var y = 0; y < 100; y++) for (var x = 0; x < 100; x++) pixel(x, y) >>> 24};
          final hardEdges = {0, color >>> 24};
          expect(edgeAlpha, antialiased ? allOf(containsAll(hardEdges), hasLength(greaterThan(2))) : hardEdges,
              reason: 'Canvas $canvas, antialiased $antialiased, ARGB ${color.toRadixString(16)}');
        }
      }
    }
  });

  test('an unsmoothed stroke preserves its width, transparency and interior', () async {
    final writer = Writer();
    writer.node(1, 5, [0, 0, 100, 100], () {
      triangle(writer);
      writer..f32s([100, 100])..color(null)..color(0x80ff0000)..f32(4)..u8(0x80)..u8(0)..f32s([10, 0])..i32(0);
    });
    writer.children(0, [1]);
    final scene = Scene()..apply(writer.batch(minor: 12));
    addTearDown(scene.dispose);
    await scene.pendingShaders;
    final pixel = await pixels(scene);
    expect(scene.reports, isEmpty);
    expect(pixel(46, 18), 0x80ff0000);
    expect(pixel(35, 30), clear);
    final edgeAlpha = <int>{for (var y = 0; y < 100; y++) for (var x = 0; x < 100; x++) pixel(x, y) >>> 24};
    expect(edgeAlpha, {0, 128});
  });

  test('a transformed path reports when its Impeller coverage capture is too large', () async {
    final writer = Writer();
    writer.node(1, 5, [0, 0, 100, 100], () {
      triangle(writer);
      writer..f32s([100, 100])..color(red)..color(null)..f32(0)..u8(0x80)..u8(0)..f32s([10, 0])..i32(0);
    });
    writer.children(0, [1]);
    final scene = Scene()..apply(writer.batch(minor: 12));
    addTearDown(scene.dispose);
    await scene.pendingShaders;
    final recorder = ui.PictureRecorder();
    scene.paint(ui.Canvas(recorder)..scale(64));
    recorder.endRecording().dispose();
    expect(scene.reports, ui.ImageFilter.isShaderFilterSupported
        ? contains('antialiased(false): path exceeds the coverage capture size limit') : isEmpty);
  });

  test('changing the antialiasing flag supersedes the outline but keeps its soft shadow', () async {
    void shadowedTriangle(Writer writer, bool antialiased) {
      writer..u32(blue)..f32s([3, 18, 0]);
      triangle(writer);
      writer..f32s([100, 100])..color(red)..color(null)..f32(0)..u8(antialiased ? 0 : 0x80)
        ..u8(0)..f32s([10, 0])..i32(0);
    }
    final writer = Writer();
    writer.node(1, 0x63, [0, 0, 100, 100], () => shadowedTriangle(writer, true));
    writer.children(0, [1]);
    final scene = Scene()..apply(writer.batch(minor: 12));
    addTearDown(scene.dispose);
    for (final antialiased in [true, false, true]) {
      final update = Writer()..op(2, 1)..u8(0x63);
      shadowedTriangle(update, antialiased);
      scene.apply(update.batch(minor: 12));
      await scene.pendingShaders;
      final pixel = await pixels(scene);
      // This edge is left of the shifted shadow. Its red channel isolates the fill.
      final edge = <int>{for (var y = 15; y < 66; y++) for (var x = 5; x < 23; x++)
        if (pixel(x, y) & 0xff0000 != 0) pixel(x, y) >>> 24};
      expect(edge, antialiased ? hasLength(greaterThan(1)) : {255});
      expect(pixel(79, 40) & 0xffffff, 0xff);
      expect(pixel(90, 40) >>> 24, inExclusiveRange(0, 255));
    }
    expect(scene.reports, isEmpty);
  });

  test('an even-odd shape preserves its hole for painting and hit testing', () async {
    final writer = Writer();
    writer.node(1, 5, [0, 0, 100, 100], () {
      writer.i32(10);
      for (final rect in [[10.0, 10.0, 90.0, 90.0], [30.0, 30.0, 70.0, 70.0]]) {
        writer..u8(0)..f32s([rect[0], rect[1]])..u8(1)..f32s([rect[2], rect[1]])
          ..u8(1)..f32s([rect[2], rect[3]])..u8(1)..f32s([rect[0], rect[3]])..u8(4);
      }
      writer..f32s([100, 100])..color(red)..color(null)..f32(0)..u8(0x40)..u8(0)..f32s([10, 0])..i32(0);
    });
    writer.children(0, [1]);
    final scene = Scene()..apply(writer.batch(minor: 12));
    addTearDown(scene.dispose);
    final at = await pixels(scene);
    expect(at(25, 50), red);
    expect(at(50, 50), clear);
    final shape = scene.nodes[1]!.shape!;
    expect(shape.isFilledAt(const ui.Offset(25, 50), const ui.Size(100, 100)), isTrue);
    expect(shape.isFilledAt(const ui.Offset(50, 50), const ui.Size(100, 100)), isFalse);
  });

  test('a material used as a mask contributes its local tint alpha', () async {
    final writer = Writer();
    writer.node(1, 0x65, [0, 0, 100, 100], () {});
    writer.node(2, 2, [0, 0, 100, 100], () => writer.u32(red));
    writer.node(3, 0x66, [0, 0, 100, 100], () {});
    material(writer, 4, 14, 0x82, 0x80ffffff);
    writer.children(0, [1]);
    writer.children(1, [2, 3]);
    writer.children(3, [4]);
    final scene = Scene()..apply(writer.batch(minor: 12));
    addTearDown(scene.dispose);
    final pixel = await pixels(scene);
    expect(pixel(35, 25), 0x80ff0000);
    expect(pixel(10, 25), clear);
    expect(scene.reports, contains('Material: masks use the tint alpha without live backdrop blur'));
  });

  testWidgets('material samples the live backdrop and paints its own tint', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    tester.view..devicePixelRatio = 1..physicalSize = const Size(100, 100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final writer = Writer();
    writer.node(1, 2, [0, 0, 50, 100], () => writer.u32(0xff000000));
    writer.node(2, 2, [50, 0, 50, 100], () => writer.u32(0xffffffff));
    material(writer, 3, 14, 0x82, 0x33ffffff);
    material(writer, 4, 58, 0xc2, 0x99aaaaaa);
    writer.children(0, [1, 2, 3, 4]);
    final host = SwiftHost.attach(FakeLibrary(writer.batch(minor: 12)));
    addTearDown(host.close);
    const key = ValueKey('material');
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr,
      child: RepaintBoundary(key: key, child: SwiftView(host, background: null))));
    await tester.pump();
    expect(tester.layers.whereType<BackdropFilterLayer>().length, 2);
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    final values = (await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
      int channel(int x, int y) => bytes.getUint8(4 * (y * image.width + x));
      final result = [channel(47, 28), channel(53, 28), channel(47, 8), channel(53, 8), channel(47, 72)];
      image.dispose();
      return result;
    }))!;
    expect(values[0], greaterThan(75)); // The active tint alone gives 51 over black.
    expect(values[1], lessThan(245));
    expect(values[2], 0);
    expect(values[3], 255);
    expect((values[4] - values[0]).abs(), greaterThan(3));
  });
}
