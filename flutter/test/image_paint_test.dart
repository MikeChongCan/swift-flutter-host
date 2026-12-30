import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show CachingAssetBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

const green = 0xff00ff00, yellow = 0xffffff00, cyan = 0xff00ffff;

Future<Uint8List> tileSheet(int unit) async {
  final recorder = ui.PictureRecorder(), colors = [green, blue, yellow, cyan];
  final canvas = ui.Canvas(recorder);
  final cell = unit.toDouble(), side = 4 * unit;
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, 4 * cell, 4 * cell), ui.Paint()..color = const ui.Color(red));
  for (final (i, color) in colors.indexed) {
    canvas.drawRect(ui.Rect.fromLTWH((1 + i % 2) * cell, (1 + i ~/ 2) * cell, cell, cell), ui.Paint()..color = ui.Color(color));
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(side, side);
  picture.dispose();
  final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  image.dispose();
  return png;
}

class _Files extends CachingAssetBundle {
  _Files(this.files);

  final Map<String, Uint8List> files;
  final loads = <String>[];

  @override
  Future<ByteData> load(String key) async {
    loads.add(key);
    return ByteData.sublistView(files[key]!);
  }
}

void pattern(Writer writer, {String? asset, double scale = 2, double opacity = 1}) {
  writer..u8(5)..u8(asset == null ? 1 : 0);
  if (asset == null) {
    writer..i32(1)..f32(2);
  } else {
    writer.string(asset);
  }
  writer.f32s([.25, .25, .5, .5, scale, opacity]);
}

void text(Writer writer) => writer
  ..f32(24)..u16(400)..u8(0)..u8(0)..u8(2)
  ..u32(0xff000000)..i32(1)..u8(0)..f32s([0, 0])..string('MMMM');

Future<void> whenImageLoads(Scene scene, void Function() change) async {
  final ready = Completer<void>();
  void loaded() { if (!ready.isCompleted) ready.complete(); }
  scene.loadedImages.addListener(loaded);
  try {
    change();
    await ready.future.timeout(const Duration(seconds: 10));
  } finally {
    scene.loadedImages.removeListener(loaded);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a cropped encoded tile paints filled and stroked paths, Canvas and text', () async {
    final data = await tileSheet(8);
    final writer = Writer()..op(0x70, 1)..i32(data.length)..bytes(data);
    writer.node(1, 5, [10, 10, 56, 30], () {
      writer..rectangle(3, 2, 53, 26)..f32s([56, 30]);
      pattern(writer);
      writer..color(null)..line(0);
    });
    writer.node(2, 5, [10, 42, 50, 25], () {
      writer..rectangle(4, 4, 46, 22)..f32s([50, 25])..color(null);
      pattern(writer, opacity: .5);
      writer.line(4);
    });
    writer.node(3, 0x78, [67, 5, 33, 35], () {
      writer..i32(1)..u8(1)..rectangle(6, 3, 31, 30);
      pattern(writer);
      writer.u8(0);
    });
    writer.node(4, 0x6b, [0, 68, 99, 32], () {
      text(writer);
      pattern(writer);
    });
    writer.children(0, [1, 2, 3, 4]);
    final scene = Scene();
    addTearDown(scene.dispose);
    await whenImageLoads(scene, () => scene.apply(writer.batch(minor: 13)));
    expect(scene.loadedImages.value, 1);
    final at = await pixels(scene);
    expect(at(16, 15), near(green));
    expect(at(24, 15), near(blue));
    expect(at(32, 15), near(green));
    expect(at(16, 23), near(yellow));
    expect(at(16, 31), near(green));
    expect(at(10, 15), clear);
    expect(at(17, 46), near(0x8000ff00));
    expect(at(25, 46), near(0x800000ff));
    expect(at(29, 56), clear);
    expect(at(76, 11), near(green));
    expect(at(84, 11), near(blue));
    expect(at(74, 23), near(yellow));
    final ink = [for (var y = 68; y < 100; y++) for (var x = 0; x < 100; x++) if (at(x, y) >>> 24 > 200) at(x, y)];
    expect(ink.where((color) => (color >> 8 & 255) > 200 && (color & 255) < 50).length, greaterThan(10));
    expect(ink.where((color) => (color & 255) > 200 && (color >> 8 & 255) < 50).length, greaterThan(10));
    expect(at(95, 98), clear);
    expect(scene.reports, isEmpty);
  });

  test('catalog variants keep the same tile period across display scales', () async {
    final files = _Files({'grid.png': await tileSheet(4), 'grid@2x.png': await tileSheet(8)});
    final scene = Scene(images: ImageCatalog({
      'grid': const CatalogImage(size: ui.Size(16, 16), isTemplate: false, files: [(1, 'grid.png'), (2, 'grid@2x.png')]),
    }, bundle: files));
    addTearDown(scene.dispose);
    final writer = Writer();
    writer.node(1, 5, [10, 10, 32, 36], () {
      writer..rectangle(0, 0, 32, 36)..f32s([32, 36]);
      pattern(writer, asset: 'grid');
      writer..color(null)..line(0);
    });
    writer.children(0, [1]);
    await whenImageLoads(scene, () => scene.apply(writer.batch(minor: 13)));
    final first = await pixels(scene);
    expect(first(13, 13), near(green));
    expect(first(21, 13), near(blue));
    expect(first(29, 13), near(green));
    await whenImageLoads(scene, () => scene.pixelRatio = 2);
    final second = await pixels(scene);
    expect(second(13, 13), first(13, 13));
    expect(second(21, 13), first(21, 13));
    expect(second(29, 13), first(29, 13));
    expect(files.loads, ['grid.png', 'grid@2x.png']);
  });

  test('unavailable catalog paint leaves the text transparent and reports', () async {
    final writer = Writer();
    writer.node(1, 0x6b, [0, 0, 99, 32], () {
      text(writer);
      pattern(writer, asset: 'unavailable-grid');
    });
    writer.children(0, [1]);
    final scene = Scene()..apply(writer.batch(minor: 13));
    addTearDown(scene.dispose);
    final at = await pixels(scene);
    expect([for (var y = 0; y < 32; y++) for (var x = 0; x < 100; x++) at(x, y)].every((color) => color == clear), isTrue);
    expect(scene.reports, ['ImagePaint: catalog image unavailable-grid is unavailable']);
  });
}
