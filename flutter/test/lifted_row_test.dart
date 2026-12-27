import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

void main() {
  test('the moving row covers its neighbor and casts a shadow outside its own clip', () async {
    final writer = Writer();
    void gesture(int flags) {
      writer.u8(flags);
      writer.f32s([44, 360]);
    }

    writer
      ..node(1, 10, [0, 0, 100, 100], () => writer.scroll([100, 200]))
      ..node(2, 7, [10, 30, 80, 30], () => writer.rectangle(0, 0, 80, 30))
      ..node(3, 13, [0, 0, 80, 30], () => gesture(130))
      ..node(4, 2, [0, 0, 80, 30], () => writer.u32(blue))
      ..node(5, 2, [0, 0, 100, 100], () => writer.u32(red))
      ..children(3, [4])
      ..children(2, [3])
      ..children(1, [2, 5])
      ..children(0, [1]);
    final scene = Scene()..apply(writer.batch());
    final lifted = await pixels(scene);
    expect(lifted(50, 40), blue);
    expect(lifted(50, 62), lessThan(red));
    expect(lifted(50, 90), red);
    // A lifted capsule has no square shadow in its outer corners.
    scene.nodes[2]!.clip = ui.Path()..addOval(const ui.Rect.fromLTWH(0, 0, 80, 30));
    final rounded = await pixels(scene);
    expect(rounded(50, 62), lessThan(red));
    expect(rounded(10, 62), greaterThan(lifted(10, 62)));
    final end = Writer()
      ..op(2, 3)
      ..u8(13)
      ..u8(2)
      ..f32s([44, 360]);
    scene.apply(end.batch());
    final after = await pixels(scene);
    expect(after(50, 40), red);
    expect(after(50, 62), red);
  });
}
