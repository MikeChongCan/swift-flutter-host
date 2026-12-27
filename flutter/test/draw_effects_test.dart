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
