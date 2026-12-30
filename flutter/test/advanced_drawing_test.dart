import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'drawing_test.dart' as canvas;
import 'writer.dart';

typedef Point = (double, double);

void mesh(Writer writer, List<Point> points, List<int> colors, {
  int width = 2,
  bool smooth = false,
  int background = clear,
  List<(Point, Point, Point, Point)>? controls,
}) {
  writer..u8(3)..i32(width)..i32(points.length ~/ width)..u8(smooth ? 1 : 0)..u32(background);
  for (final (index, point) in points.indexed) {
    final (left, top, right, bottom) = controls?[index] ?? (point, point, point, point);
    for (final p in [point, left, top, right, bottom]) {
      writer.f32s([p.$1, p.$2]);
    }
    writer.u32(colors[index]);
  }
}

void shader(Writer writer, String asset, List<List<double>> uniforms) {
  writer..string(asset)..f32(1)..u8(0)..i32(uniforms.length);
  for (final values in uniforms) {
    writer..u8(values.length)..f32s(values);
  }
}

void main() {
  test('a text gradient changes the ink without filling the text frame', () async {
    final writer = Writer();
    void text(Writer writer) => writer
      ..f32(16)..u16(400)..u8(0)..u8(0)..u8(2)
      ..u32(0xff000000)..i32(1)..u8(0)..f32s([0, 0])..string('MMMM');
    writer.node(1, 1, [0, 10, 49, 24], () => text(writer));
    writer.node(2, 0x6b, [50, 10, 49, 24], () {
      text(writer);
      writer.gradient(0, [0, 0, 1, 0], [(0.0, red), (1.0, blue)]);
    });
    writer.children(0, [1, 2]);
    final scene = Scene()..apply(writer.batch(minor: 6));
    final pixel = await pixels(scene);
    var redInk = 0, blueInk = 0;
    for (var y = 5; y < 40; y++) {
      for (var x = 0; x < 49; x++) {
        final plain = pixel(x, y), painted = pixel(x + 50, y);
        expect((plain >> 24) - (painted >> 24), inInclusiveRange(-2, 2));
        if ((painted >> 24) < 128) continue;
        final r = painted >> 16 & 255, b = painted & 255;
        if (r - b > 45) redInk++;
        if (b - r > 45) blueInk++;
      }
    }
    expect(redInk, greaterThan(10));
    expect(blueInk, greaterThan(10));
    scene.dispose();
  });

  test('empty gradients are transparent and Canvas repeats or mirrors the gradient interval', () async {
    final scene = canvas.drawing(4, (writer) {
      const stops = [(0.0, red), (1.0, blue)];
      writer
        ..u8(1)..rectangle(0, 0, 50, 10)..gradient(0, [0, 0, 16, 0], [])..u8(0)
        ..u8(1)..rectangle(0, 10, 50, 20)..gradient(8, [0, 0, 16, 0], stops)..u8(0)
        ..u8(1)..rectangle(0, 20, 50, 27)..gradient(16, [0, 0, 16, 0], stops)..u8(0)
        ..u8(1)..rectangle(0, 27, 50, 40)..gradient(9, [10.5, 30.5, 4, 12], stops)..u8(0);
    });
    final pixel = await pixels(scene);
    expect(pixel(10, 5), clear);
    expect(pixel(20, 15), near(pixel(4, 15)));
    expect(pixel(20, 22), near(pixel(11, 22)));
    expect(pixel(20, 22), isNot(near(pixel(4, 22), 25)));
    expect(pixel(16, 30), near(0xffbf0040, 6));
    expect(pixel(24, 30), near(pixel(16, 30), 6));
    scene.dispose();
  });

  test('shadowOnly omits the source and inverted shadowAbove stays inside it', () async {
    final scene = canvas.drawing(4, (writer) {
      canvas.state(writer, filter: () => writer..u8(5)..u32(blue)..f32s([0, 25, 0])..u8(1)..u8(0));
      canvas.fill(writer, red, [10, 10, 30, 30]);
      canvas.state(writer, matrix: [1, 0, 0, 1, 4, 0], filter: () =>
        writer..u8(5)..u32(0xff000000)..f32s([0, 6, 0])..u8(6)..u8(16));
      canvas.fill(writer, red, [10, 40, 30, 60]);
    });
    final pixel = await pixels(scene);
    expect(pixel(20, 20), clear);
    expect(pixel(45, 20), blue);
    expect(pixel(12, 50), clear);
    expect(pixel(16, 50), near(0xff000000));
    expect(pixel(24, 50), near(red));
    expect(pixel(36, 50), clear);
    scene.dispose();
  });

  test('an inner shape shadow moves with the shape and does not extend its silhouette', () async {
    final writer = Writer();
    writer.node(1, 0x6a, [15, 10, 40, 40], () => writer
      ..u32(0xff000000)..f32s([2, 6, 0])
      ..rectangle(0, 0, 40, 40)..f32s([40, 40])..color(red)..color(null)..line(0));
    writer.children(0, [1]);
    final scene = Scene()..apply(writer.batch(minor: 6));
    final pixel = await pixels(scene);
    expect(pixel(13, 30), clear);
    expect(pixel(17, 30) >> 16 & 255, lessThan(65));
    expect(pixel(35, 30), near(red));
    expect(pixel(56, 30), clear);
    scene.dispose();
  });

  test('mesh paints cubic bounds and preserves alpha inside the mesh', () async {
    const points = [(.2, .25), (.8, .25), (.2, .8), (.8, .8)];
    const controls = [
      ((.2, .25), (.2, .25), (.4, 0.0), (.2, .42)),
      ((.6, 0.0), (.8, .25), (.8, .25), (.8, .42)),
      ((.2, .8), (.2, .62), (.4, .8), (.2, .8)),
      ((.6, .8), (.8, .62), (.8, .8), (.8, .8)),
    ];
    final scene = canvas.drawing(1, (writer) {
      writer..u8(1)..rectangle(0, 0, 80, 80);
      mesh(writer, points, List.filled(4, 0x80ff0000), background: 0xff00ff00, controls: controls);
      writer.u8(0);
    });
    final pixel = await pixels(scene);
    expect(pixel(40, 4), 0xff00ff00);
    expect(pixel(40, 13), near(0x80ff0000));
    expect(pixel(8, 40), 0xff00ff00);
    expect(pixel(40, 40), near(0x80ff0000));
    expect(pixel(85, 40), clear);
    scene.dispose();
  });

  test('smooth mesh derives color tangents from neighboring vertices', () async {
    const points = [(0.0, 0.0), (.5, 0.0), (1.0, 0.0), (0.0, 1.0), (.5, 1.0), (1.0, 1.0)];
    const black = 0xff000000, white = 0xffffffff;
    const colors = [black, white, black, black, white, black];
    final controls = [for (final (x, y) in points) ((x - 1 / 6, y), (x, y - 1 / 3), (x + 1 / 6, y), (x, y + 1 / 3))];
    for (final smooth in [false, true]) {
      final writer = Writer();
      writer.node(1, 5, [0, 0, 81, 81], () {
        writer..rectangle(0, 0, 81, 81)..f32s([81, 81]);
        mesh(writer, points, colors, width: 3, smooth: smooth, controls: controls);
        writer..color(null)..line(0);
      });
      writer.children(0, [1]);
      final scene = Scene()..apply(writer.batch(minor: 6));
      final pixel = await pixels(scene);
      expect(pixel(20, 40), near(smooth ? 0xffa1a1a1 : 0xff818181));
      expect(pixel(40, 40), near(white));
      expect(pixel(60, 40), near(smooth ? 0xffa1a1a1 : 0xff818181));
      scene.dispose();
    }
  });

  test('shader paint binds a translated path’s bounding rect and premultiplied color', () async {
    final scene = canvas.drawing(1, (writer) {
      writer..u8(1)..rectangle(10, 20, 60, 50)..u8(4);
      shader(writer, 'shaders/test_shape.frag', [[], [0, .5, 0, .5]]);
      writer.u8(0);
    });
    expect(scene.shaderRequests, 1);
    await scene.pendingShaders;
    final pixel = await pixels(scene);
    expect(scene.shaderRequests, 1);
    expect(pixel(20, 30), near(0x8000ff00));
    expect(pixel(42, 30), clear);
    expect(pixel(9, 30), clear);
    expect(scene.reports, isEmpty);
    scene.dispose();
  });

  test('shader effects use the layer pixels or explicitly report unavailable Impeller', () async {
    final writer = Writer();
    writer.node(1, 0x69, [20, 10, 40, 60], () {
      writer..i32(1)..u8(0)..f32s([0, 0]);
      shader(writer, 'shaders/test_filter.frag', [[.5]]);
    });
    writer.node(2, 2, [2, 5, 25, 10], () => writer.u32(red));
    writer.node(3, 2, [2, 40, 25, 10], () => writer.u32(blue));
    writer..children(0, [1])..children(1, [2, 3]);
    final scene = Scene()..apply(writer.batch(minor: 6));
    await scene.pendingShaders;
    final pixel = await pixels(scene);
    if (ui.ImageFilter.isShaderFilterSupported) {
      expect(pixel(30, 20), near(0x800000ff));
      expect(pixel(30, 55), near(0x80ff0000));
      expect(scene.reports, isEmpty);
    } else {
      expect(pixel(30, 20), red);
      expect(pixel(30, 55), blue);
      expect(scene.reports, contains('colorEffect: Flutter fragment filters require Impeller'));
    }
    expect(pixel(30, 32), clear);
    scene.dispose();
  });

  test('missing shader assets are reported', () async {
    final scene = canvas.drawing(1, (writer) {
      writer..u8(1)..rectangle(0, 0, 40, 50)..u8(4);
      shader(writer, 'shaders/absent_probe.frag', []);
      writer.u8(0);
    });
    await scene.pendingShaders;
    expect(scene.reports, contains('Shader: no compiled Flutter fragment program at shaders/absent_probe.frag'));
    scene.dispose();
  });

  test('an unbound sampler in a paint shader is rejected before painting', () async {
    final scene = canvas.drawing(1, (writer) {
      writer..u8(1)..rectangle(0, 0, 40, 50)..u8(4);
      shader(writer, 'shaders/test_filter.frag', [[1, 1], [1]]);
      writer.u8(0);
    });
    await scene.pendingShaders;
    expect((await pixels(scene))(20, 20), clear);
    expect(scene.reports, contains('Shader: check uniforms and samplers in shaders/test_filter.frag'));
    scene.dispose();
  });

  test('plusDarker preserves source and destination outside the overlap in Canvas', () async {
    const back = 0x80cc9966, front = 0x8099ccff;
    final scene = canvas.drawing(3, (writer) {
      canvas.fill(writer, back, [0, 0, 40, 25]);
      canvas.state(writer, blend: 20);
      canvas.fill(writer, front, [10, 10, 60, 35]);
    });
    await scene.pendingShaders;
    final pixel = await pixels(scene);
    expect(pixel(5, 5), near(back));
    expect(pixel(20, 20), near(0xc0999999));
    expect(pixel(55, 30), near(front));
    expect(pixel(40, 60), clear);
    expect(scene.reports, isEmpty);
    scene.dispose();
  });

  test('plusDarker matches linear burn through a translated view and clip', () async {
    final writer = Writer();
    writer.node(1, 2, [0, 0, 80, 80], () => writer.u32(0xffcc9966));
    writer.node(2, 7, [15, 5, 60, 50], () => writer.rectangle(0, 0, 20, 40));
    writer.node(3, 0x68, [8, 5, 60, 50], () => writer.u8(20));
    writer.node(4, 2, [0, 0, 40, 30], () => writer.u32(0xff99ccff));
    writer..children(0, [1, 2])..children(2, [3])..children(3, [4]);
    final scene = Scene()..apply(writer.batch(minor: 6));
    await scene.pendingShaders;
    final pixel = await pixels(scene);
    expect(pixel(26, 15), near(0xff666666));
    expect(pixel(18, 15), near(0xffcc9966));
    expect(pixel(50, 15), near(0xffcc9966));
    expect(scene.reports, isEmpty);
    scene.dispose();
  });
}
