import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/image.dart';
import 'package:swift_host/src/text.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

const _scale = 3.0;

/// The rows and columns with ink of a text, and whether anything is seen far away from it.
Future<(ui.Rect, bool)> _ink(double opacity, {required int weight, bool symbol = false}) async {
  final w = Writer();
  if (symbol) {
    // Filled star at 17 pt on iOS 27.3, in thirds of a point.
    w.node(1, 9, [20, 20, 22, 62 / 3], () {
      w
        ..string('star')
        ..u8(1)
        ..u16(weight | 0x8000)
        ..f32(20.4)
        ..u8(0)
        ..u32(0xFF000000)
        ..f32s([22, 62 / 3, 52 / 3, 5 / 3, 4 / 3, 56 / 3, 18])
        ..u8(0);
    });
  } else {
    w.node(1, 1, [20, 20, 90, 20], () {
      w
        ..f32(17)
        ..u16(weight)
        ..u8(0)
        ..u8(0)
        ..u8(0)
        ..u32(0xFF000000)
        ..i32(0)
        ..u8(0)
        ..f32(0)
        ..f32(0)
        ..string('opacity 0.3');
    });
  }
  w
    ..op(6, 1)
    ..f32s([opacity, 1, 1, 0.5, 0.5, 0, 0, 0])
    ..children(0, [1]);
  final scene = Scene()
    ..pixelRatio = _scale
    ..apply(w.batch());
  expect(scene.nodes[1]!.kind, symbol ? NodeKind.symbol : NodeKind.text);
  final recorder = ui.PictureRecorder();
  scene.paint(ui.Canvas(recorder)..scale(_scale));
  const width = 480, height = 180;
  final picture = recorder.endRecording(), image = await picture.toImage(width, height);
  final pixels = (await image.toByteData())!;
  picture.dispose();
  image.dispose();
  var ink = ui.Rect.zero, isClean = true;
  final text = ui.Rect.fromLTRB(20 * _scale, 20 * _scale, (symbol ? 42 : 110) * _scale, 40 * _scale).inflate(6);
  scene.dispose();
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final alpha = pixels.getUint8((y * width + x) * 4 + 3);
      final pixel = ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1);
      if (alpha > 0 && !text.overlaps(pixel)) isClean = false;
      // The same share of the ink at every opacity.
      if (alpha > 100 * opacity) ink = ink.isEmpty ? pixel : ink.expandToInclude(pixel);
    }
  }
  return (ink, isClean);
}

/// CI runs this file with Impeller too: that is what cut the text off.
void main() {
  testWidgets('a faded text keeps all of its glyphs, and nothing else is seen', (tester) async {
    await tester.runAsync(() async {
      final font = File('fonts/HostUISans.ttf').readAsBytesSync();
      await (FontLoader(WireFont.systemSansFamily)..addFont(Future.value(ByteData.sublistView(font)))).load();
      for (final weight in [400, 700]) {
        final (full, _) = await _ink(1, weight: weight);
        expect(full.height, greaterThan(40));
        for (final opacity in [0.3, 0.75]) {
          final (faded, isClean) = await _ink(opacity, weight: weight);
          expect(faded, full, reason: 'weight $weight, opacity $opacity');
          expect(isClean, isTrue);
        }
      }
    });
  });

  testWidgets('a fitted symbol keeps its ink at reduced opacity', (tester) async {
    await tester.runAsync(() async {
      final font = File('fonts/MaterialSymbolsOutlined.ttf').readAsBytesSync();
      await (FontLoader(WireSymbol.fontFamily)..addFont(Future.value(ByteData.sublistView(font)))).load();
      final (full, _) = await _ink(1, weight: 400, symbol: true);
      expect(full.height, greaterThan(48));
      for (final opacity in [0.3, 0.75]) {
        final (faded, isClean) = await _ink(opacity, weight: 400, symbol: true);
        expect(faded, full);
        expect(isClean, isTrue);
      }
    });
  });
}
