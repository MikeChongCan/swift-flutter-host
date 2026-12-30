import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import 'drawing.dart';
import 'drawing_test.dart' as canvas;
import 'writer.dart';

void colorMatrix(Writer writer, int flags, List<double> values) => writer..u8(6)..u8(flags)..f32s(values);

void main() {
  test('the rows and normalized biases transform a clipped source before context opacity', () async {
    final scene = canvas.drawing(2, (writer) {
      canvas.state(writer, opacity: .5, matrix: [1, 0, 0, 1, 8, 0], clip: () => writer
        ..rectangle(16, 0, 40, 60)..u8(0)..u8(0)..u8(1), filter: () => colorMatrix(writer, 0, [
        0, 1, 0, 0, .125,
        .5, 0, 0, 0, 0,
        0, 0, -1, 0, 1,
        0, 0, 0, .5, .125,
      ]));
      canvas.fill(writer, 0xff4080bf, [0, 5, 45, 35]);
    });
    addTearDown(scene.dispose);
    final at = await pixels(scene);
    expect(at(26, 15), near(0x50a02040, 6));
    expect(at(10, 15), clear);
    expect(at(51, 15), clear);
    expect(scene.reports, isEmpty);
  });

  test('linearColor multiplies halfway through the sRGB transfer function', () async {
    const halve = <double>[
      .5, 0, 0, 0, 0,
      0, .5, 0, 0, 0,
      0, 0, .5, 0, 0,
      0, 0, 0, 1, 0,
    ];
    final scene = canvas.drawing(4, (writer) {
      for (final flag in [0, 1]) {
        canvas.state(writer, filter: () => colorMatrix(writer, flag, halve));
        canvas.fill(writer, 0xff808080, [10.0 + flag * 30, 10, 35.0 + flag * 30, 35]);
      }
    });
    addTearDown(scene.dispose);
    final at = await pixels(scene);
    expect(at(20, 20), near(0xff404040));
    expect(at(50, 20), near(0xff5c5c5c));
    expect(scene.reports, isEmpty);
  });

  test('premultiplied matrices operate on stored alpha-weighted components', () async {
    const bias = <double>[
      0, 0, 0, 0, .25,
      0, 1, 0, 0, 0,
      0, 0, 1, 0, 0,
      0, 0, 0, 1, 0,
    ];
    final scene = canvas.drawing(4, (writer) {
      for (final flag in [0, 2]) {
        canvas.state(writer, filter: () => colorMatrix(writer, flag, bias));
        canvas.fill(writer, 0x80ff0000, [10.0 + flag * 15, 10, 35.0 + flag * 15, 35]);
      }
    });
    addTearDown(scene.dispose);
    await scene.pendingShaders;
    final at = await pixels(scene);
    expect(at(20, 20), near(0x80400000));
    if (ui.ImageFilter.isShaderFilterSupported) {
      expect(at(50, 20), near(0x80800000));
      expect(scene.reports, isEmpty);
    } else {
      expect(at(50, 20), 0x80ff0000);
      expect(scene.reports, ['GraphicsContext.colorMatrix: premultiplied matrices require Impeller']);
    }
    expect(at(70, 20), clear);
  });
}
