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
