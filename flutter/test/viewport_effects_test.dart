import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show BackdropFilterLayer, ClipPathLayer, RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'fake_library.dart';
import 'writer.dart';

void glass(Writer writer, int id, List<double> frame, {int container = 1, int union = 5,
    int variant = 1, int shape = 1, int transition = 1, double spacing = 0}) {
  writer.node(id, 0x6d, frame, () => writer
    ..rectangle(0, 0, frame[2], frame[3])
    ..f32s([frame[2], frame[3]])
    ..u8(variant)..i32(container)..f32(spacing)..i32(shape)..i32(union)..u8(transition)..u32(clear));
}

void main() {
  testWidgets('reduced glass stays opaque and separate from translucent members of a union', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    final writer = Writer();
    glass(writer, 1, [10, 10, 30, 30], transition: 16);
    glass(writer, 2, [50, 10, 30, 30], transition: 0);
    writer.children(0, [1, 2]);
    final host = SwiftHost.attach(FakeLibrary(writer.batch(minor: 6)));
    addTearDown(host.close);
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: SwiftView(host, background: null)));
    await tester.pump();
    final pixel = await tester.runAsync(() => pixels(host.scene));
    expect(pixel!(20, 20) >> 24, 255);
    expect(pixel(60, 20) >> 24, inInclusiveRange(38, 44));
    expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(1));
  });

  test('background extension reflects the clipped original into only its safe-area bands', () async {
    final writer = Writer();
    writer.node(1, 0x6c, [24, 22, 50, 34], () => writer.f32s([14, 12, 13, 0]));
    writer.node(2, 2, [0, 0, 50, 17], () => writer.u32(red));
    writer.node(3, 2, [0, 17, 50, 17], () => writer.u32(blue));
    writer.node(4, 2, [52, 0, 10, 15], () => writer.u32(0xff00ff00));
    writer..children(0, [1])..children(1, [2, 3, 4]);
    final scene = Scene()..apply(writer.batch(minor: 6));
    final pixel = await pixels(scene);
    expect(pixel(40, 27), red);
    expect(pixel(40, 52), blue);
    final top = pixel(45, 13), bottom = pixel(45, 64), left = pixel(15, 30);
    expect(top >> 16 & 255, greaterThan((top & 255) + 30));
    expect(bottom & 255, greaterThan((bottom >> 16 & 255) + 30));
    expect(left >> 24, greaterThan(100));
    expect(pixel(8, 30), clear);
    expect(pixel(45, 7), clear);
    expect(pixel(80, 28), clear);
    scene.dispose();
  });

  test('scroll edge styles follow content position and stop at the viewport', () async {
    final writer = Writer();
    writer.node(1, 10, [10, 20, 60, 50], () => writer.scroll([60, 150], flags: 0x32));
    writer.node(2, 2, [0, 0, 60, 150], () => writer.u32(blue));
    writer..children(0, [1])..children(1, [2])
      ..op(0xa8, 1)..u32(0xffffffff)
      ..u8(1)..f32(16)..u8(0)..f32(0)..u8(2)..f32(16)..u8(0)..f32(0);
    final scene = Scene()..apply(writer.batch(minor: 6));
    final initial = await pixels(scene);
    expect(initial(30, 22), blue);
    expect(initial(30, 68) >> 16 & 255, greaterThan(100));
    scene.nodes[1]!.scrollOffset = const ui.Offset(0, 100);
    final end = await pixels(scene);
    expect(end(30, 22) >> 16 & 255, greaterThan(190));
    expect(end(30, 40), blue);
    expect(end(30, 68), blue);
    expect(end(30, 71), clear);
    scene.dispose();
  });

  test('glass unions share one tint and a separate container keeps its surface', () async {
    for (final secondContainer in [1, 2]) {
      final writer = Writer();
      glass(writer, 1, [10, 10, 30, 25]);
      glass(writer, 2, [30, 10, 30, 25], container: secondContainer);
      writer.children(0, [1, 2]);
      final scene = Scene()..apply(writer.batch(minor: 6));
      final pixel = await pixels(scene);
      expect(pixel(20, 20) >> 24, inInclusiveRange(38, 44));
      expect(pixel(52, 20) >> 24, inInclusiveRange(38, 44));
      expect(pixel(34, 20) >> 24, secondContainer == 1 ? inInclusiveRange(38, 44) : greaterThan(65));
      expect(pixel(64, 20), clear);
      scene.dispose();
    }
  });

  test('container spacing joins nearby glass without covering the entire gap', () async {
    for (final spacing in [0.0, 18.0]) {
      final writer = Writer();
      glass(writer, 1, [10, 10, 20, 20], union: 0, spacing: spacing);
      glass(writer, 2, [37, 10, 20, 20], union: 0, spacing: spacing);
      writer.children(0, [1, 2]);
      final scene = Scene()..apply(writer.batch(minor: 6));
      final pixel = await pixels(scene);
      expect(pixel(33, 20) >> 24, spacing == 0 ? equals(0) : greaterThan(25));
      expect(pixel(33, 13), clear);
      scene.dispose();
    }
  });

  testWidgets('one live filter blurs the actual backdrop through a glass union', (tester) async {
    SwiftHostBinding.acceptTestBinding();
    tester.view..devicePixelRatio = 1..physicalSize = const Size(100, 80);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final writer = Writer();
    writer.node(1, 2, [0, 0, 50, 80], () => writer.u32(0xff000000));
    writer.node(2, 2, [50, 0, 50, 80], () => writer.u32(0xffffffff));
    glass(writer, 3, [25, 20, 30, 30], variant: 0);
    glass(writer, 4, [45, 20, 30, 30], variant: 0);
    writer.children(0, [1, 2, 3, 4]);
    final host = SwiftHost.attach(FakeLibrary(writer.batch(minor: 6)));
    addTearDown(host.close);
    const boundaryKey = ValueKey('glass probe');
    await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr,
      child: RepaintBoundary(key: boundaryKey, child: SwiftView(host, background: null))));
    await tester.pump();
    final layer = tester.layers.whereType<BackdropFilterLayer>().single;
    expect(layer.parent, isA<ClipPathLayer>());
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(boundaryKey));
    final values = (await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
      int redAt(int x, int y) => bytes.getUint8(4 * (y * image.width + x));
      final result = [redAt(45, 30), redAt(55, 30), redAt(45, 10), redAt(55, 10)];
      image.dispose();
      return result;
    }))!;
    expect(values[0], greaterThan(120)); // A translucent fill alone over black gives approximately 106.
    expect(values[1], lessThan(240));
    expect(values[2], 0);
    expect(values[3], 255);
  });
}
