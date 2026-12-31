import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'color_matrix_test.dart' show colorMatrix;
import 'drawing.dart';
import 'drawing_test.dart' as canvas;
import 'writer.dart';

const _page = ui.Rect.fromLTWH(0, 0, 600, 8000);

class _RecordingCanvas extends TestRecordingCanvas {
  _RecordingCanvas(this.clip, this.ratio);

  final ui.Rect clip;
  final double ratio;

  @override
  ui.Rect getLocalClipBounds() => clip;

  @override
  Float64List getTransform() => Float64List.fromList([ratio, 0, 0, 0, 0, ratio, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
}

Scene _drawing(int count, void Function(Writer) content) {
  final writer = Writer();
  writer.node(1, 0x78, [0, 0, _page.width, _page.height], () {
    writer.i32(count);
    content(writer);
  });
  writer.children(0, [1]);
  final scene = Scene()..apply(writer.batch(minor: 2));
  addTearDown(scene.dispose);
  return scene;
}

List<ui.Rect> _layerBounds(Scene scene, {ui.Rect clip = _page, double scale = 1}) {
  final recording = _RecordingCanvas(clip, scale);
  scene.paint(recording);
  expect(recording.getSaveCount(), 0);
  final layers = <ui.Rect>[];
  final calls = recording.invocations.map((entry) => entry.invocation).toList();
  for (final (index, call) in calls.indexed) {
    if (call.memberName != #saveLayer) continue;
    final area = call.positionalArguments.first as ui.Rect?;
    expect(area, isNotNull);
    expect(area!.isFinite, isTrue);
    final previous = calls[index - 1];
    if (previous.memberName == #saveLayer) {
      expect(previous.positionalArguments.first, area);
    } else {
      expect(previous.memberName, #clipRect);
      expect(previous.positionalArguments.first, area);
      expect(previous.namedArguments[#doAntiAlias], isFalse);
    }
    layers.add(area);
  }
  return layers;
}

void main() {
  test('a nested layer uses its children’s transformed and clipped ink on a tall Canvas', () async {
    final scene = _drawing(4, (writer) {
      const translation = <double>[1, 0, 0, 1, 20, 10];
      canvas.state(writer, opacity: .5, matrix: translation);
      writer..u8(6)..i32(2);
      canvas.state(writer, matrix: translation, clip: () => writer
        ..rectangle(30, 0, 40, 60)..u8(0)..u8(0)..u8(0));
      canvas.fill(writer, red, [0, 0, 40, 20]);
      canvas.state(writer);
      canvas.fill(writer, blue, [5, 5, 15, 15]);
    });

    expect(_layerBounds(scene), [const ui.Rect.fromLTRB(29, 9, 41, 31)]);
    expect(_layerBounds(scene, scale: .25), [const ui.Rect.fromLTRB(26, 6, 44, 34)]);
    final pixel = await pixels(scene);
    expect(pixel(34, 15), near(0x80ff0000));
    expect(pixel(42, 15), clear);
    expect(pixel(9, 9), blue);
  });

  test('a projected blur keeps its halo and leaves later commands in canvas coordinates', () async {
    final scene = _drawing(4, (writer) {
      writer
        ..u8(0)..f32s([1, 0, 0, 1, 0, 5])..f32(.5)..u8(1)..i32(0)..i32(2)
        ..u8(0)..f32(2)..u8(0)
        ..u8(2)..f32s([1, 0, 0, 0, 1, 0, 30, 0, 1]);
      canvas.fill(writer, red, [12, 12, 20, 24]);
      canvas.state(writer);
      canvas.fill(writer, blue, [7, 7, 18, 14]);
    });

    expect(_layerBounds(scene), [const ui.Rect.fromLTRB(35, 10, 57, 36), const ui.Rect.fromLTRB(5, 10, 27, 36)]);
    final pixel = await pixels(scene);
    expect(pixel(45, 22) >> 24, greaterThan(100));
    expect(pixel(51, 22) >> 24, greaterThan(7));
    expect(pixel(56, 22), clear);
    expect(pixel(9, 9), blue);
  });

  test('a normal shadow can move an off-clip source into the Canvas', () async {
    final scene = _drawing(2, (writer) {
      canvas.state(writer, opacity: .5, filter: () => writer
        ..u8(5)..u32(blue)..f32s([2, -590, 0])..u8(1)..u8(0));
      canvas.fill(writer, red, [610, 10, 630, 30]);
    });

    final pixel = await pixels(scene);
    expect(pixel(30, 20), near(0x800000ff));
    expect(pixel(42, 20) >> 24, greaterThan(5));
    expect(pixel(49, 20), clear);
  });

  test('an inverted shadow retains blur samples outside an isolated source', () async {
    final scene = _drawing(2, (writer) {
      canvas.state(writer, filter: () => writer
        ..u8(5)..u32(0xff000000)..f32s([3, 0, 0])..u8(6)..u8(16));
      canvas.fill(writer, red, [20, 15, 64, 62]);
    });

    final pixel = await pixels(scene);
    expect(pixel(17, 35), clear);
    expect(pixel(20, 35) >> 16 & 255, lessThan(180));
    expect(pixel(40, 35), red);
  });

  test('linear color matrices stay tight and alpha biases retain the active clip', () {
    const clip = ui.Rect.fromLTRB(12, 8, 60, 50);
    final scene = _drawing(4, (writer) {
      for (final bias in [0.0, .25]) {
        canvas.state(writer, filter: () => colorMatrix(writer, 1, [
          .5, 0, 0, 0, 0,
          0, 1, 0, 0, 0,
          0, 0, 1, 0, 0,
          0, 0, 0, 1, bias,
        ]));
        canvas.fill(writer, red, [20, 12, 30, 26]);
      }
    });

    expect(_layerBounds(scene, clip: clip), [
      for (var i = 0; i < 3; i++) const ui.Rect.fromLTRB(19, 11, 31, 27),
      for (var i = 0; i < 3; i++) clip,
    ]);
  });
}
