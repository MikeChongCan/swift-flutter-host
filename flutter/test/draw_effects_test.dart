import 'dart:ui';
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
}
