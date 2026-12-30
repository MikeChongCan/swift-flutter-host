import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

void fill(Writer writer, int color, List<double> rect) {
  writer
    ..u8(1)
    ..rectangle(rect[0], rect[1], rect[2], rect[3])
    ..color(color)
    ..u8(0);
}

void state(Writer writer, {double opacity = 1, List<double> matrix = const [1, 0, 0, 1, 0, 0], int blend = 0,
    void Function()? clip, void Function()? filter}) {
  writer
    ..u8(0)
    ..f32s(matrix)
    ..f32(opacity)
    ..u8(blend)
    ..i32(clip == null ? 0 : 1);
  clip?.call();
  writer.i32(filter == null ? 0 : 1);
  filter?.call();
}

Scene drawing(int count, void Function(Writer) body) {
  final writer = Writer();
  writer.node(1, 0x78, [0, 0, 80, 80], () {
    writer.i32(count);
    body(writer);
  });
  writer.children(0, [1]);
  return Scene()..apply(writer.batch(minor: 2));
}

void main() {
  test('a style gradient follows the translated path, while a point gradient stays in user space', () async {
    final scene = drawing(4, (writer) {
      const stops = [(0.0, red), (1.0, blue)];
      state(writer, matrix: [1, 0, 0, 1, 5, 10]);
      writer
        ..u8(1)..rectangle(10, 10, 30, 50)..gradient(4, [.5, 0, .5, 1], stops)..u8(0)
        ..u8(1)..rectangle(40, 10, 60, 50)..gradient(0, [.5, 0, .5, 1], stops)..u8(0)
        ..u8(2)..rectangle(10, 10, 30, 50)..gradient(4, [.5, 0, .5, 1], stops)..line(6);
    });
    final pixel = await pixels(scene);
    expect(pixel(25, 30), near(0xffbc0043));
    expect(pixel(25, 50), near(0xff3d00c2));
    expect(pixel(55, 30), near(blue, 1)); // Impeller dithers gradient endpoints.
    expect(pixel(15, 30), near(0xffbc0043));
    scene.dispose();
  });

  test('style gradients use the path center and scale an ellipse along both axes', () async {
    final scene = drawing(3, (writer) {
      const stops = [(0.0, red), (1.0, blue)];
      writer
        ..u8(1)..rectangle(10, 10, 30, 30)..gradient(5, [.5, .5, 0, 10], stops)..u8(0)
        ..u8(1)..rectangle(40, 10, 60, 30)..gradient(6, [.5, .5, 0, 6.283185], stops)..u8(0)
        ..u8(1)..rectangle(10, 40, 70, 60)..gradient(7, [.5, .5, 0, 1], stops)..u8(0);
    });
    final pixel = await pixels(scene);
    expect(pixel(20, 20), near(red, 20));
    expect(pixel(29, 20), near(blue, 15));
    expect(pixel(40, 20), near(0xff800080, 5));
    expect(pixel(55, 50), near(0xff7b0084));
    expect(pixel(40, 55), near(0xff73008c));
    scene.dispose();
  });

  test('filtered fills blend against the backdrop and fade the shadow with the shape', () async {
    final scene = drawing(5, (writer) {
      fill(writer, 0xffffff00, [0, 0, 80, 80]);
      state(writer, blend: 1, filter: () {
        writer..u8(0)..f32(2)..u8(0);
      });
      fill(writer, 0xff00ffff, [10, 10, 40, 30]);
      state(writer, opacity: .5, filter: () {
        writer..u8(1)..u32(0xff000000)..f32s([0, 10, 0]);
      });
      fill(writer, red, [10, 40, 40, 60]);
    });
    final pixel = await pixels(scene);
    expect(pixel(25, 20), near(0xff00ff00));
    expect(pixel(15, 50), near(0xffff8000));
    expect(pixel(25, 50), near(0xffff8000));
    expect(pixel(45, 50), near(0xff808000));
    scene.dispose();
  });

  test('a filtered stroke erases the backdrop with destinationOut', () async {
    final scene = drawing(3, (writer) {
      fill(writer, red, [0, 0, 80, 80]);
      state(writer, blend: 18, filter: () {
        writer..u8(0)..f32(1)..u8(0);
      });
      writer..u8(2)..rectangle(20, 20, 60, 60)..color(blue)..line(12);
    });
    final pixel = await pixels(scene);
    expect(pixel(20, 40), clear);
    expect(pixel(40, 40), red);
    scene.dispose();
  });

  test('a clip stays fixed and restoring an earlier context removes its transform and clip', () async {
    final scene = drawing(4, (writer) {
      state(writer, matrix: [2, 0, 0, 1, 20, 0], clip: () {
        writer
          ..rectangle(10, 0, 50, 20)
          ..u8(0)
          ..u8(0)
          ..u8(1);
      });
      fill(writer, red, [0, 0, 30, 20]);
      state(writer);
      fill(writer, blue, [0, 20, 100, 40]);
    });
    final pixel = await pixels(scene);
    expect(pixel(15, 10), clear);
    expect(pixel(40, 10), red);
    expect(pixel(55, 10), clear);
    expect(pixel(10, 30), blue);
    expect(pixel(85, 30), clear);
    scene.dispose();
  });

  test('opacity belongs to each fill, but a child layer fades as one', () async {
    final scene = drawing(5, (writer) {
      fill(writer, 0xffffffff, [0, 0, 80, 80]);
      state(writer, opacity: .5);
      fill(writer, 0xff000000, [0, 0, 40, 20]);
      fill(writer, 0xff000000, [20, 0, 60, 20]);
      writer
        ..u8(6)
        ..i32(2);
      fill(writer, 0xff000000, [0, 30, 40, 50]);
      fill(writer, 0xff000000, [20, 30, 60, 50]);
    });
    final pixel = await pixels(scene);
    expect(pixel(10, 10), near(0xff808080));
    expect(pixel(30, 10), near(0xff404040));
    expect(pixel(30, 40), near(0xff808080));
    scene.dispose();
  });

  test('stroke width and dashes scale with the context', () async {
    final scene = drawing(2, (writer) {
      state(writer, matrix: [2, 0, 0, 2, 0, 0]);
      writer
        ..u8(2)
        ..i32(2)
        ..u8(0)
        ..f32s([0, 10])
        ..u8(1)
        ..f32s([40, 10])
        ..color(red)
        ..line(4, dashes: [4, 4]);
    });
    final pixel = await pixels(scene);
    expect(pixel(4, 17), red);
    expect(pixel(12, 20), clear);
    expect(pixel(20, 20), red);
    expect(pixel(4, 25), clear);
    scene.dispose();
  });

  test('shadow casts outside the primitive and a subsequent context can blend', () async {
    final scene = drawing(5, (writer) {
      fill(writer, 0xffffffff, [0, 0, 80, 80]);
      state(writer, filter: () {
        writer
          ..u8(1)
          ..u32(0xff000000)
          ..f32s([0, 10, 0]);
      });
      fill(writer, red, [0, 0, 20, 20]);
      state(writer, blend: 1);
      fill(writer, blue, [0, 10, 20, 30]);
    });
    final pixel = await pixels(scene);
    expect(pixel(10, 5), red);
    expect(pixel(24, 5), 0xff000000);
    expect(pixel(10, 15), 0xff000000);
    expect(pixel(10, 25), blue);
    scene.dispose();
  });
}
