import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

const _pale = 0xfff2f2f7;

/// A rounded rectangle of radius 22. Its straight edges lie on whole
/// logical pixels so the samples do not depend on curve antialiasing.
void _outline(Writer w) {
  w
    ..i32(8)
    ..u8(0)..f32s([22, 0])
    ..u8(1)..f32s([50, 0])
    ..u8(3)..f32s([62.15, 0, 72, 9.85, 72, 22])
    ..u8(3)..f32s([72, 34.15, 62.15, 44, 50, 44])
    ..u8(1)..f32s([22, 44])
    ..u8(3)..f32s([9.85, 44, 0, 34.15, 0, 22])
    ..u8(3)..f32s([0, 9.85, 9.85, 0, 22, 0])
    ..u8(4);
}

Future<({int top, int fill, int bottom})> _sample({
  int scale = 1, int background = _pale, bool interactive = true, bool dark = false,
  int variant = 0, int tint = clear, int container = 0, bool button = false, bool held = false,
}) async {
  final w = Writer();
  w.node(1, 2, [0, 0, 80, 50], () => w.u32(background));
  if (button || held) w.node(2, 4, [0, 0, 80, 50], () => w.u8(1));
  w.node(3, 0x6d, [2, 2, 72, 44], () {
    _outline(w);
    w..f32s([72, 44])..u8(variant)..i32(container)..f32(0)..i32(1)..i32(0)
      ..u8((interactive ? 4 : 0) | (dark ? 8 : 0))..u32(tint);
  });
  if (button) {
    // A button's glass can sit below another layout group.
    w..node(4, 0, [0, 0, 80, 50], () {})..children(0, [1, 2])..children(2, [4])..children(4, [3]);
  } else {
    w.children(0, [1, 3, if (held) 2]);
  }
  final scene = Scene()..pixelRatio = scale.toDouble()..apply(w.batch(minor: 6));
  addTearDown(scene.dispose);
  if (held) scene.heldButton.value = scene.nodes[2];
  final at = await pixels(scene, scale: scale.toDouble());
  final x = 38 * scale, top = 2 * scale, bottom = 46 * scale - 1;
  expect(at(x, top - 1), background);
  expect(at(x, bottom + 1), background);
  expect(at(2 * scale, top), background);
  final fill = at(x, 24 * scale);
  expect(at(x, top + scale), fill);
  expect(at(x, bottom - scale), fill);
  return (top: at(x, top), fill: fill, bottom: at(x, bottom));
}

void main() {
  for (final scale in [1, 2]) {
    for (final background in [_pale, 0xffffffff]) {
      test('resting interactive glass has an inset rim on $background at $scale×', () async {
        final rim = await _sample(scale: scale, background: background);
        final plain = await _sample(scale: scale, background: background, interactive: false);
        int green(int color) => color >> 8 & 255;
        expect(rim.fill, plain.fill);
        expect(green(background) - green(rim.bottom), inInclusiveRange(6, 17));
        if (background == _pale) expect(green(rim.top) - green(background), inInclusiveRange(6, 12));
      });
    }
  }

  test('button, pressed, grouped, dark, tinted, clear and material surfaces retain their outlines', () async {
    final plain = await _sample(interactive: false);
    expect(await _sample(button: true), plain);
    expect(await _sample(container: 1), plain);
    final pressed = await _sample(held: true);
    expect(pressed, await _sample(held: true, button: true));
    expect(pressed.top & 255, greaterThan(plain.top & 255));
    expect(await _sample(dark: true), await _sample(dark: true, interactive: false));
    expect(await _sample(tint: blue), await _sample(tint: blue, interactive: false));
    expect(await _sample(variant: 1), await _sample(variant: 1, interactive: false));
    expect(await _sample(variant: 0x82, tint: red), await _sample(variant: 0x82, tint: red, interactive: false));
  });
}
