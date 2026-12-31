import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swift_host/src/image.dart';
import 'package:swift_host/swift_host.dart';

import 'drawing.dart';
import 'writer.dart';

/// Files in memory.
class _Files extends CachingAssetBundle {
  _Files(this.files);
  final Map<String, Uint8List> files;

  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(files[key] ?? (throw StateError('no file $key')));
}

/// The left half in one colour, the right half in another.
Future<Uint8List> _png(int width, int height, int left, int right) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawRect(ui.Rect.fromLTWH(0, 0, width / 2, height.toDouble()), ui.Paint()..color = ui.Color(left))
    ..drawRect(ui.Rect.fromLTWH(width / 2, 0, width / 2, height.toDouble()), ui.Paint()..color = ui.Color(right));
  final image = await recorder.endRecording().toImage(width, height);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

const green = 0xFF00FF00;

class _ClippedCanvas extends TestRecordingCanvas {
  @override
  ui.Rect getLocalClipBounds() => const ui.Rect.fromLTWH(4000, 0, 30, 10);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a symbol', () {
    setUpAll(() async {
      final font = File('fonts/MaterialSymbolsOutlined.ttf').readAsBytesSync();
      await (FontLoader(WireSymbol.fontFamily)..addFont(Future.value(ByteData.sublistView(font)))).load();
    });

    Scene symbol(String glyph, {
      bool isFilled = false, bool isResizable = false, bool mirror = false,
      double size = 80, List<double> frame = const [10, 10, 80, 80], List<double>? metrics,
      int color = red, int? recipe, int flags = 0, double value = 1, int secondary = blue, String mark = '',
    }) {
      final writer = Writer();
      writer.node(1, 9, frame, () {
        writer
          ..string(glyph)
          ..u8(isFilled ? 1 : 0)
          ..u16(400 | (metrics == null ? 0 : 0x8000) | (recipe == null ? 0 : 0x4000))
          ..f32(size)
          ..u8(isResizable ? 1 : 0)
          ..u32(color);
        if (metrics != null) {
          writer
            ..f32s(metrics)
            ..u8(mirror ? 1 : 0);
        }
        if (recipe != null) {
          writer..u8(recipe)..u8(flags)..u8(0)..f32(value)..u32(color)..u32(secondary)..string(mark);
        }
      });
      writer.children(0, [1]);
      final scene = Scene()..apply(writer.batch());
      addTearDown(scene.dispose);
      return scene;
    }

    /// What is painted of the scene of 100 x 100.
    ui.Rect painted(int Function(int, int) at) {
      ui.Rect? result;
      for (var y = 0; y < 100; y++) {
        for (var x = 0; x < 100; x++) {
          if (at(x, y) >>> 24 < 128) continue;
          final pixel = ui.Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1);
          result = result?.expandToInclude(pixel) ?? pixel;
        }
      }
      return result ?? ui.Rect.zero;
    }

    test('is one glyph as large as its size, in the middle of its node', () async {
      final scene = symbol('star'), area = painted(await pixels(scene));
      expect(scene.nodes[1]!.symbol!.paragraph.longestLine, moreOrLessEquals(80, epsilon: 0.5));
      expect(area.center.dx, moreOrLessEquals(50, epsilon: 2));
      expect(area.width, inInclusiveRange(50, 80));
      expect(area.height, inInclusiveRange(50, 80));
    });

    test('is filled only if Swift says so', () async {
      expect((await pixels(symbol('star')))(50, 52), clear);
      expect((await pixels(symbol('star', isFilled: true)))(50, 52), red);
    });

    void transition(Scene scene, int id, int motion, double visibility, {int grouping = 0}) {
      final writer = Writer()..op(0xb2, id)..u8(motion);
      if (motion != 0) writer..u8(grouping)..f32(visibility);
      scene.apply(writer.batch(minor: 14));
    }

    test('a group transition affects symbols alone and clears after an appearance', () async {
      final scene = symbol('star', isFilled: true);
      final writer = Writer();
      writer.node(2, 0, [0, 0, 100, 100], () {});
      writer.node(3, 2, [0, 0, 10, 10], () => writer.u32(blue));
      writer.node(4, 9, [76, 76, 24, 24], () {
        writer..string('star')..u8(1)..u16(400 | 0x2000)..f32(24)..u8(0)..u32(green);
      });
      writer..children(2, [1, 3, 4])..children(0, [2]);
      scene.apply(writer.batch(minor: 12));
      final before = await pixels(scene);
      expect(before(50, 50), red);
      transition(scene, 2, 1, 0);
      final hidden = await pixels(scene);
      expect(hidden(50, 50), clear);
      expect(hidden(5, 5), blue);
      expect(hidden(88, 88), green);
      transition(scene, 2, 1, .5);
      final small = await pixels(scene);
      expect(small(50, 50) >>> 24, inInclusiveRange(125, 130));
      expect(small(5, 5), blue);
      transition(scene, 2, 2, .5);
      final large = await pixels(scene);
      int coverage(int Function(int, int) at) =>
          [for (var y = 0; y < 100; y++) for (var x = 0; x < 100; x++) if ((at(x, y) >> 16 & 255) > 200) 1].length;
      expect(coverage(large), greaterThan(coverage(small) * 2));
      transition(scene, 2, 0, 1);
      final restored = await pixels(scene);
      expect(coverage(restored), coverage(before));
      expect(restored(50, 50), red);
    });

    test('draw transitions animate the strokes of a plus separately', () async {
      final scene = symbol('add', recipe: 6, mark: 'add', metrics: [80, 80, 78, 2, 2, 76, 76]);
      transition(scene, 1, 3, .5, grouping: 2);
      final horizontal = await pixels(scene);
      expect(horizontal(23, 50), red);
      expect(horizontal(50, 23), clear);
      transition(scene, 1, 3, .75, grouping: 2);
      final partial = await pixels(scene);
      expect(partial(50, 23), red);
      expect(partial(50, 77), clear);
      transition(scene, 1, 0, 1);
      expect((await pixels(scene))(50, 77), red);
    });

    test('independent layers delay the center mark until the enclosure is drawn', () async {
      final scene = symbol('check_circle', recipe: 1, flags: 4, mark: 'check', metrics: [80, 80, 78, 2, 2, 76, 76]);
      transition(scene, 1, 1, .5, grouping: 2);
      final rim = await pixels(scene);
      expect(rim(50, 50), blue);
      int marks(int Function(int, int) at) =>
          [for (var y = 35; y < 66; y++) for (var x = 29; x < 71; x++) if (at(x, y) == red) 1].length;
      expect(marks(rim), 0);
      transition(scene, 1, 0, 1);
      expect(marks(await pixels(scene)), greaterThan(65));
    });

    test('a layered symbol paints an independent glyph and enclosure', () async {
      final scene = symbol('check_circle', recipe: 1, flags: 4, mark: 'check', metrics: [80, 80, 78, 2, 2, 76, 76]);
      final pixel = await pixels(scene);
      expect(pixel(50, 27), blue);
      final markPixels = [for (var y = 35; y < 66; y++) for (var x = 29; x < 71; x++) if (pixel(x, y) == red) (x, y)];
      expect(markPixels.length, greaterThan(65));
      expect(pixel(13, 13), clear);
    });

    test('gradient colors follow glyph coverage and preserve its original alpha', () async {
      const tint = 0x99ff0000;
      final scene = symbol('star', recipe: 0, flags: 1, color: tint, isFilled: true);
      final pixel = await pixels(scene);
      final top = pixel(50, 30), bottom = pixel(50, 57);
      expect(top >>> 24, inInclusiveRange(150, 155));
      expect(bottom >>> 24, inInclusiveRange(150, 155));
      expect(top >> 8 & 255, greaterThan((bottom >> 8 & 255) + 10));
      expect(pixel(13, 13), clear);
    });

    test('battery draw reveals physical capacity while color uses discrete dimmed parts', () async {
      const metrics = [80.0, 80.0, 78.0, 2.0, 18.0, 76.0, 44.0];
      final draw = await pixels(symbol('battery_full', recipe: 4, flags: 2, value: 0.35, metrics: metrics));
      final color = await pixels(symbol('battery_full', recipe: 4, value: 0.35, metrics: metrics));
      expect(draw(27, 50), blue);
      expect(color(27, 50), blue);
      expect(draw(59, 50), clear);
      expect(color(59, 50) >>> 24, inInclusiveRange(56, 61));
      expect(draw(50, 32), red);
      expect(color(50, 32), red);
    });

    // UIImage, iOS 27.3 at 3x, 17 pt regular. Target the ink, including its asymmetric insets.
    test('a measured chevron follows the ink centre and mirrors about its box', () async {
      Future<ui.Rect> area(bool mirror) async {
        final scene = symbol('chevron_right', size: 20.4, mirror: mirror,
          frame: [10, 5, 38 / 3, 52 / 3], metrics: [38 / 3, 52 / 3, 44 / 3, mirror ? 1.0 : 10 / 3, 4 / 3, 25 / 3, 44 / 3])
          ..pixelRatio = 3;
        final glyph = scene.nodes[1]!.symbol!;
        expect(glyph.box.width, closeTo(38 / 3, 0.001));
        expect(glyph.baseline, closeTo(44 / 3, 0.001));
        final at = await pixels(scene, scale: 3), result = painted(at);
        final tip = [for (var x = 0; x < 100; x++) if (at(x, 41) >>> 24 >= 128) x];
        expect(tip, isNotEmpty);
        expect(mirror ? tip.last : tip.first, mirror ? lessThan(result.center.dx) : greaterThan(result.center.dx));
        return result;
      }

      final right = await area(false), left = await area(true);
      expect(right.center.dx, closeTo(52.5, 1));
      expect(left.center.dx, closeTo(45.5, 1));
      expect(right.center.dy, closeTo(41, 2));
      expect(right.width, closeTo(25, 2));
      expect(right.height, inInclusiveRange(37, 45));
    });

    test('fitting a plus keeps its stroke, and a resizable one takes the shape of its node', () async {
      const metrics = [18.0, 50 / 3, 43 / 3, 2.0, 4 / 3, 41 / 3, 14.0];
      Future<double> stroke(List<double>? data) async {
        final scene = symbol('add', size: 20.4, frame: [6, 6, 18, 50 / 3], metrics: data)..pixelRatio = 3;
        final at = await pixels(scene, scale: 3);
        return [for (var y = 0; y < 100; y++) at(35, y) >>> 24].reduce((a, b) => a + b) / 255;
      }

      final original = await stroke(null);
      expect(original, closeTo(5.1, 1));
      expect(await stroke(metrics), closeTo(original, 0.7));
      // For a resizable symbol Swift sends the ink as the box.
      const ink = [41 / 3, 14.0, 14.0, 0.0, 0.0, 41 / 3, 14.0];
      final resized = symbol('add', size: 20.4, isResizable: true, frame: [0, 30, 100, 40], metrics: ink);
      final area = painted(await pixels(resized));
      final paragraph = resized.nodes[1]!.symbol!.paragraph;
      await pixels(resized);
      expect(resized.nodes[1]!.symbol!.paragraph, same(paragraph));
      expect(area.height, closeTo(39, 2));
      expect(area.width, closeTo(99, 2));
      expect(area.center.dx, closeTo(50, 1));
    });

    test('that is resizable takes the shape of its node', () async {
      final area = painted(await pixels(symbol('crop_square', isResizable: true, size: 20, frame: [0, 30, 100, 40])));
      expect(area.width, inInclusiveRange(60, 100));
      expect(area.height, inInclusiveRange(24, 40));
      expect(area.center.dy, moreOrLessEquals(50, epsilon: 2));
    });
  });

  group('encoded pictures', () {
    late Scene scene;
    late Uint8List data;

    setUp(() async {
      scene = Scene();
      addTearDown(scene.dispose);
      data = await _png(20, 10, red, blue);
    });

    void send(Writer writer) {
      writer
        ..op(0x70, 1)
        ..i32(data.length)
        ..bytes(data);
    }

    void reference(Writer writer, int id, {int? tint}) {
      writer
        ..op(1, id)
        ..op(0x72, id)
        ..u8(8)
        ..i32(1)
        ..f32(2)
        ..color(tint)
        ..op(3, id)
        ..f32s([0, id == 1 ? 0 : 20, 30, 10]);
    }

    test('one decode serves two views and survives a tint change', () async {
      final writer = Writer();
      send(writer);
      reference(writer, 1);
      reference(writer, 2, tint: green);
      writer.children(0, [1, 2]);
      await _loaded(scene, () => scene.apply(writer.batch()));
      final decoded = scene.encodedImage(1);
      expect(decoded, isNotNull);
      expect(scene.loadedImages.value, 1);
      expect(scene.liveResources().images, {decoded});
      final at = await pixels(scene);
      expect(at(2, 5), red);
      expect(at(27, 5), blue);
      expect(at(2, 25), green);
      scene.apply((Writer()
            ..op(0x72, 2)
            ..u8(8)
            ..i32(1)
            ..f32(2)
            ..color(blue)
            ..op(5, 1))
          .batch());
      expect(scene.encodedImage(1), same(decoded));
      expect((await pixels(scene))(2, 25), blue);
      scene.apply((Writer()
            ..op(5, 2)
            ..op(0x71, 1))
          .batch());
      expect(scene.encodedImage(1), isNull);
      expect(scene.liveResources().images, isEmpty);
    });

    test('a scale of two makes a 20 pixel pattern repeat every 10 points', () async {
      final writer = Writer();
      send(writer);
      reference(writer, 1);
      writer
        ..op(0x73, 1)
        ..u8(1)
        ..f32s([0, 0, 0, 0])
        ..children(0, [1]);
      await _loaded(scene, () => scene.apply(writer.batch()));
      final at = await pixels(scene);
      for (final x in [0, 10, 20]) {
        expect(at(x + 2, 5), red);
        expect(at(x + 7, 5), blue);
      }
    });

    test('capped tiles only enumerate the visible part of a wide destination', () async {
      final writer = Writer();
      send(writer);
      reference(writer, 1);
      writer
        ..op(0x73, 1)
        ..u8(1)
        ..f32s([2, 1, 2, 1])
        ..children(0, [1]);
      await _loaded(scene, () => scene.apply(writer.batch()));
      final picture = scene.nodes[1]!.image!;
      final canvas = _ClippedCanvas();
      picture.paint(canvas, const ui.Size(10000, 10), scene.encodedImage(1)!, scale: 2);
      expect(canvas.invocations.length, inInclusiveRange(1, 40));
      final invalid = _ClippedCanvas();
      picture.paint(invalid, const ui.Size(double.infinity, 10), scene.encodedImage(1)!);
      expect(invalid.invocations, isEmpty);

      // Both sizes have more visible cells than the per-tile path can afford.
      // The shader must keep the same repeat phase at Float's upper limit.
      for (final extent in [100.0, 3.4e38]) {
        scene.apply((Writer()
              ..op(3, 1)
              ..f32s([0, 0, extent, extent]))
            .batch());
        final at = await pixels(scene);
        for (final y in [0, 5, 80]) {
          expect(at(3, y), red, reason: 'extent $extent, y $y');
          expect(at(6, y), blue, reason: 'extent $extent, y $y');
          expect(at(93, y), red, reason: 'extent $extent, y $y');
          expect(at(96, y), blue, reason: 'extent $extent, y $y');
        }
      }
    });

    test('a partial tile starts at the first pixel of the middle, between fixed caps', () async {
      final writer = Writer();
      send(writer);
      reference(writer, 1);
      writer
        ..op(0x73, 1)
        ..u8(1)
        ..f32s([2, 1, 2, 1])
        ..children(0, [1]);
      await _loaded(scene, () => scene.apply(writer.batch()));
      final at = await pixels(scene);
      for (final x in [2, 8, 14, 20, 26]) {
        expect(at(x + 1, 5), red);
      }
      for (final x in [6, 12, 18, 24, 29]) {
        expect(at(x, 5), blue);
      }
      scene.apply((Writer()
            ..op(3, 1)
            ..f32s([0, 0, 2, 1]))
          .batch());
      final small = await pixels(scene);
      expect(small(0, 0), red);
      expect(small(1, 0), blue);
    });

    test('a decoder error reaches the host, unless the resource was already released', () async {
      final failed = Completer<String>();
      scene.onImageError = (name, _) => failed.complete(name);
      data = Uint8List.fromList([1, 2, 3]);
      final writer = Writer();
      send(writer);
      scene.apply(writer.batch());
      expect(await failed.future.timeout(const Duration(seconds: 10)), 'data');
      scene.onImageError = (_, _) => fail('the resource is gone');
      final late = Writer()..op(0x71, 1);
      send(late);
      late.op(0x71, 1);
      scene.apply(late.batch());
      await Future<void>.delayed(Duration.zero);
      expect(scene.loadedImages.value, 0);
    });
  });

  group('a picture', () {
    late _Files files;
    setUp(() async {
      files = _Files({
        'pictures/index.json': utf8.encode(jsonEncode({
          'version': 1,
          'images': {
            'flag': {'width': 20, 'height': 10, 'template': false, 'files': {'3': 'flag@3x.png', '1': 'flag@1x.png'}},
          },
        })),
        'pictures/flag@1x.png': await _png(20, 10, red, blue),
        'pictures/flag@3x.png': await _png(60, 30, green, clear),
      });
    });

    void write(Writer writer, String name, {int? tint}) {
      writer
        ..string(name)
        ..u8(tint == null ? 0 : 1);
      if (tint != null) writer.u32(tint);
    }

    /// A scene that shows the picture, when its file is there.
    Future<Scene> shown({double pixelRatio = 1, int? tint}) async {
      final scene = Scene(images: await ImageCatalog.load(folder: 'pictures', bundle: files))..pixelRatio = pixelRatio;
      addTearDown(scene.dispose);
      final writer = Writer();
      writer
        ..node(1, 8, [0, 0, 100, 50], () => write(writer, 'flag', tint: tint))
        ..children(0, [1]);
      await _loaded(scene, () => scene.apply(writer.batch()));
      return scene;
    }

    test('fills its node', () async {
      final at = await pixels(await shown());
      expect(at(10, 25), red);
      expect(at(90, 25), blue);
      expect(at(50, 60), clear);
    });

    test('a resizable picture starts on a whole pixel at a half-pixel origin', () async {
      final scene = await shown(pixelRatio: 3);
      final writer = Writer()
        ..op(3, 1)
        ..f32s([5.5, 5.5, 20, 10]);
      scene.apply(writer.batch());
      final at = await pixels(scene, scale: 3);
      expect(at(16, 22), clear);
      expect(at(17, 22), green);
      expect(at(22, 16), clear);
      expect(at(22, 17), green);
    });

    test('comes from the file for the screen, also when that changes', () async {
      final scene = await shown(pixelRatio: 2);
      expect((await pixels(scene))(10, 25), green);
      await _loaded(scene, () => scene.pixelRatio = 1);
      expect((await pixels(scene))(10, 25), red);
      await _loaded(scene, () => scene.pixelRatio = 4);
      expect((await pixels(scene))(10, 25), green, reason: 'the largest there is');
    });

    test('takes a colour, keeps its opacity, and is not loaded again for another colour', () async {
      final scene = await shown(pixelRatio: 3, tint: blue), file = scene.nodes[1]!.shownImage;
      var at = await pixels(scene);
      expect(at(10, 25), blue);
      expect(at(90, 25), clear);
      final writer = Writer()
        ..op(2, 1)
        ..u8(8);
      write(writer, 'flag', tint: red);
      scene.apply(writer.batch());
      expect(scene.nodes[1]!.shownImage, same(file));
      at = await pixels(scene);
      expect(at(10, 25), red);
    });

    test('goes away with the kind of its node', () async {
      final scene = await shown();
      scene.apply((Writer()
            ..op(2, 1)
            ..u8(0))
          .batch());
      expect(scene.nodes[1]!.shownImage, isNull);
      expect((await pixels(scene))(10, 25), clear);
    });

    test('list of another version is refused', () async {
      files.files['pictures/index.json'] = utf8.encode('{"version":2,"images":{}}');
      await expectLater(ImageCatalog.load(folder: 'pictures', bundle: files), throwsFormatException);
    });
  });
}

/// Until the picture that `change` asks for has been loaded.
Future<void> _loaded(Scene scene, void Function() change) async {
  final done = Completer<void>();
  void listener() {
    if (!done.isCompleted) done.complete();
  }

  scene.loadedImages.addListener(listener);
  change();
  await done.future.timeout(const Duration(seconds: 10));
  scene.loadedImages.removeListener(listener);
}
