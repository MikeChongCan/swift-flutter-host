import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'writer.dart';

const red = 0xFFFF0000, blue = 0xFF0000FF, clear = 0x00000000;

extension Drawing on Writer {
  void u16(int value) => bytes((ByteData(2)..setUint16(0, value, Endian.little)).buffer.asUint8List());
  void u32(int value) => bytes((ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List());
  void f32s(List<double> values) => values.forEach(f32);

  void rectangle(double left, double top, double right, double bottom) {
    i32(5);
    for (final (index, point) in [(left, top), (right, top), (right, bottom), (left, bottom)].indexed) {
      u8(index == 0 ? 0 : 1);
      f32s([point.$1, point.$2]);
    }
    u8(4);
  }

  void color(int? value) {
    u8(value == null ? 0 : 1);
    if (value != null) u32(value);
  }

  /// `numbers`: a point, and two more.
  void gradient(int kind, List<double> numbers, List<(double, int)> stops) {
    u8(2);
    u8(kind);
    f32s(numbers);
    i32(stops.length);
    for (final (at, color) in stops) {
      f32(at);
      u32(color);
    }
  }

  void line(double width, {List<double> dashes = const [], double phase = 0}) {
    f32(width);
    u8(0);
    u8(0);
    f32s([10, phase]);
    i32(dashes.length);
    f32s(dashes);
  }

  void node(int id, int kind, List<double> frame, void Function() content) {
    op(1, id);
    op(2, id);
    u8(kind);
    content();
    op(3, id);
    f32s(frame);
  }

  /// `flags`: vertical, with indicators, enabled, cuts its content.
  void scroll(List<double> extent, {int flags = 0x3E, int bounce = 0, int request = 0, List<double> offset = const [0, 0], List<double>? anchor}) {
    u8(flags);
    u8(bounce);
    f32s(extent);
    i32(request);
    f32s(offset);
    u8(anchor == null ? 0 : 1);
    f32s(anchor ?? [0, 0]);
  }

  void children(int id, List<int> ids) {
    op(4, id);
    i32(ids.length);
    ids.forEach(i32);
  }
}

/// The colour of one pixel of a scene of 100 x 100.
Future<int Function(int x, int y)> pixels(Scene scene, {double scale = 1, ui.Rect? bounds}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..scale(scale);
  if (bounds != null) canvas.clipRect(bounds);
  scene.paint(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(100, 100);
  picture.dispose();
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
  image.dispose();
  return (int x, int y) {
    final at = 4 * (y * 100 + x);
    return bytes.getUint8(at + 3) << 24 | bytes.getUint8(at) << 16 | bytes.getUint8(at + 1) << 8 | bytes.getUint8(at + 2);
  };
}

Matcher near(int color, [int distance = 4]) => predicate<int>(
  (value) => [0, 8, 16, 24].every((shift) => ((value >> shift & 255) - (color >> shift & 255)).abs() <= distance),
  'is near 0x${color.toRadixString(16)}',
);
